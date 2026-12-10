use std::net::{IpAddr, SocketAddr};
use std::path::Path;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use boringtun::noise::{Tunn, TunnResult};
use boringtun::x25519::{PublicKey, StaticSecret};
use rand_core::OsRng;
use serde::{Deserialize, Serialize};
use tokio::net::UdpSocket;
use tokio::sync::watch;
use tokio::task::JoinHandle;
use tokio::time::{Duration, interval};

use crate::logger::log_info;

pub const DEFAULT_WG_PORT: u16 = 51_820;
const CLIENT_TUN_IP: [u8; 4] = [10, 7, 0, 2];
const DEVICE_TUN_IP: [u8; 4] = [10, 7, 0, 1];
const MAX_PACKET: usize = 65_536;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct WgKeyBundle {
    pub server_private_b64: String,
    pub server_public_b64: String,
    pub client_private_b64: String,
    pub client_public_b64: String,
}

impl WgKeyBundle {
    pub fn generate() -> Self {
        let server_priv = StaticSecret::random_from_rng(OsRng);
        let server_pub = PublicKey::from(&server_priv);
        let client_priv = StaticSecret::random_from_rng(OsRng);
        let client_pub = PublicKey::from(&client_priv);

        Self {
            server_private_b64: BASE64.encode(server_priv.to_bytes()),
            server_public_b64: BASE64.encode(server_pub.as_bytes()),
            client_private_b64: BASE64.encode(client_priv.to_bytes()),
            client_public_b64: BASE64.encode(client_pub.as_bytes()),
        }
    }

    pub fn load_or_generate(data_dir: &Path) -> Result<Self, String> {
        let path = data_dir.join("wg_keys.json");
        if path.exists() {
            if let Ok(raw) = std::fs::read_to_string(&path) {
                if let Ok(parsed) = serde_json::from_str::<Self>(&raw) {
                    if parsed.decode_server_private().is_ok()
                        && parsed.decode_client_public().is_ok()
                    {
                        return Ok(parsed);
                    }
                }
            }
        }

        let bundle = Self::generate();
        let json = serde_json::to_string_pretty(&bundle)
            .map_err(|e| format!("failed to serialize WireGuard keys: {e}"))?;
        std::fs::write(&path, json)
            .map_err(|e| format!("failed to persist WireGuard keys: {e}"))?;
        Ok(bundle)
    }

    pub fn decode_server_private(&self) -> Result<StaticSecret, String> {
        decode_secret(&self.server_private_b64)
    }

    pub fn decode_client_public(&self) -> Result<PublicKey, String> {
        decode_public(&self.client_public_b64)
    }

    #[cfg(test)]
    pub fn decode_client_private(&self) -> Result<StaticSecret, String> {
        decode_secret(&self.client_private_b64)
    }

    #[cfg(test)]
    pub fn decode_server_public(&self) -> Result<PublicKey, String> {
        decode_public(&self.server_public_b64)
    }

    pub fn render_client_conf(&self, port: u16) -> String {
        format!(
            "[Interface]\nPrivateKey = {}\nAddress = 10.7.0.2/30\n\n[Peer]\nPublicKey = {}\nAllowedIPs = 10.7.0.1/32\nEndpoint = 127.0.0.1:{}\nPersistentKeepalive = 25\n",
            self.client_private_b64, self.server_public_b64, port
        )
    }
}

fn decode_secret(b64: &str) -> Result<StaticSecret, String> {
    let bytes = BASE64
        .decode(b64.trim())
        .map_err(|e| format!("invalid base64 key: {e}"))?;
    let arr: [u8; 32] = bytes
        .try_into()
        .map_err(|_| "expected 32-byte x25519 private key".to_string())?;
    Ok(StaticSecret::from(arr))
}

fn decode_public(b64: &str) -> Result<PublicKey, String> {
    let bytes = BASE64
        .decode(b64.trim())
        .map_err(|e| format!("invalid base64 public key: {e}"))?;
    let arr: [u8; 32] = bytes
        .try_into()
        .map_err(|_| "expected 32-byte x25519 public key".to_string())?;
    Ok(PublicKey::from(arr))
}

/// Reflects an IPv4 packet between 10.7.0.2 (VPN client) and 10.7.0.1 (virtual peer)
/// back onto the same iOS device so the local WireGuard TUN loops packets directly
/// to iOS's own lockdownd / CoreDeviceProxy daemon.
///
/// Swapping source and destination IPv4 addresses preserves both the IPv4 header
/// checksum and TCP/UDP pseudo-header checksum because 16-bit 1's-complement
/// addition is commutative.
pub fn reflect_ipv4_packet(pkt: &mut [u8]) -> bool {
    if pkt.len() < 20 {
        return false;
    }
    let version = pkt[0] >> 4;
    let ihl = pkt[0] & 0x0F;
    if version != 4 || ihl < 5 || pkt.len() < (ihl as usize) * 4 {
        return false;
    }

    let src: [u8; 4] = pkt[12..16].try_into().unwrap();
    let dst: [u8; 4] = pkt[16..20].try_into().unwrap();

    let is_loop_pair = (src == CLIENT_TUN_IP && dst == DEVICE_TUN_IP)
        || (src == DEVICE_TUN_IP && dst == CLIENT_TUN_IP);
    if !is_loop_pair {
        return false;
    }

    pkt[12..16].copy_from_slice(&dst);
    pkt[16..20].copy_from_slice(&src);
    true
}

pub struct WgReflectorHandle {
    pub port: u16,
    shutdown_tx: watch::Sender<bool>,
    task: Option<JoinHandle<()>>,
}

impl WgReflectorHandle {
    pub async fn start(keys: WgKeyBundle, bind_port: u16) -> Result<Self, String> {
        let server_priv = keys.decode_server_private()?;
        let client_pub = keys.decode_client_public()?;
        let mut tunn = Tunn::new(server_priv, client_pub, None, Some(25), 0, None);

        let socket = UdpSocket::bind(("127.0.0.1", bind_port))
            .await
            .map_err(|e| format!("failed to bind WireGuard loopback UDP 127.0.0.1:{bind_port}: {e}"))?;
        let actual_port = socket
            .local_addr()
            .map_err(|e| format!("failed to read WireGuard socket address: {e}"))?
            .port();

        let (shutdown_tx, mut shutdown_rx) = watch::channel(false);
        log_info(format!("WireGuard loopback reflector listening on 127.0.0.1:{actual_port}"));

        let task = tokio::spawn(async move {
            let mut rx_buf = vec![0u8; MAX_PACKET];
            let mut dec_buf = vec![0u8; MAX_PACKET];
            let mut enc_buf = vec![0u8; MAX_PACKET];
            let mut last_peer: Option<SocketAddr> = None;
            let mut logged_handshake = false;
            let mut logged_reflect = false;
            let mut ticker = interval(Duration::from_millis(250));

            loop {
                tokio::select! {
                    _ = shutdown_rx.changed() => {
                        if *shutdown_rx.borrow() {
                            break;
                        }
                    }
                    _ = ticker.tick() => {
                        if let Some(peer) = last_peer {
                            if let TunnResult::WriteToNetwork(out) = tunn.update_timers(&mut enc_buf) {
                                let _ = socket.send_to(out, peer).await;
                            }
                        }
                    }
                    recv = socket.recv_from(&mut rx_buf) => {
                        let Ok((n, peer)) = recv else {
                            continue;
                        };
                        last_peer = Some(peer);
                        handle_udp_datagram(
                            &socket,
                            &mut tunn,
                            peer,
                            &rx_buf[..n],
                            &mut dec_buf,
                            &mut enc_buf,
                            &mut logged_handshake,
                            &mut logged_reflect,
                        ).await;
                    }
                }
            }
            log_info("WireGuard loopback reflector stopped");
        });

        Ok(Self {
            port: actual_port,
            shutdown_tx,
            task: Some(task),
        })
    }

    pub async fn stop(mut self) {
        let _ = self.shutdown_tx.send(true);
        if let Some(task) = self.task.take() {
            let _ = task.await;
        }
    }
}

impl Drop for WgReflectorHandle {
    fn drop(&mut self) {
        let _ = self.shutdown_tx.send(true);
        if let Some(task) = self.task.take() {
            task.abort();
        }
    }
}

async fn handle_udp_datagram(
    socket: &UdpSocket,
    tunn: &mut Tunn,
    peer: SocketAddr,
    datagram: &[u8],
    dec_buf: &mut [u8],
    enc_buf: &mut [u8],
    logged_handshake: &mut bool,
    logged_reflect: &mut bool,
) {
    let src_ip: Option<IpAddr> = Some(peer.ip());
    match tunn.decapsulate(src_ip, datagram, dec_buf) {
        TunnResult::WriteToNetwork(out) => {
            if !*logged_handshake {
                *logged_handshake = true;
                log_info(format!("WireGuard handshake active with peer {peer}"));
            }
            let _ = socket.send_to(out, peer).await;
            flush_queued(socket, tunn, peer, enc_buf).await;
        }
        TunnResult::WriteToTunnelV4(ip_pkt, _) => {
            if reflect_ipv4_packet(ip_pkt) {
                if !*logged_reflect {
                    *logged_reflect = true;
                    log_info("WireGuard loopback reflecting 10.7.0.2 <-> 10.7.0.1 traffic");
                }
                let copy = ip_pkt.to_vec();
                if let TunnResult::WriteToNetwork(out) = tunn.encapsulate(&copy, enc_buf) {
                    let _ = socket.send_to(out, peer).await;
                }
            }
        }
        TunnResult::Done | TunnResult::WriteToTunnelV6(_, _) | TunnResult::Err(_) => {}
    }
}

async fn flush_queued(socket: &UdpSocket, tunn: &mut Tunn, peer: SocketAddr, enc_buf: &mut [u8]) {
    for _ in 0..32 {
        match tunn.decapsulate(None, &[], enc_buf) {
            TunnResult::WriteToNetwork(out) => {
                let _ = socket.send_to(out, peer).await;
            }
            _ => break,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ipv4_checksum(header: &[u8]) -> u16 {
        let mut sum: u32 = 0;
        for i in (0..header.len()).step_by(2) {
            if i == 10 {
                continue;
            }
            let word = u16::from_be_bytes([header[i], header[i + 1]]);
            sum += word as u32;
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16);
        }
        !(sum as u16)
    }

    fn make_ipv4_tcp_syn(src: [u8; 4], dst: [u8; 4]) -> Vec<u8> {
        let mut pkt = vec![0u8; 40];
        pkt[0] = 0x45; // IPv4, IHL=5 (20 bytes)
        pkt[2..4].copy_from_slice(&(40u16).to_be_bytes());
        pkt[8] = 64; // TTL
        pkt[9] = 6; // TCP
        pkt[12..16].copy_from_slice(&src);
        pkt[16..20].copy_from_slice(&dst);
        let csum = ipv4_checksum(&pkt[0..20]);
        pkt[10..12].copy_from_slice(&csum.to_be_bytes());

        // Minimal 20-byte TCP SYN header (ports 50000 -> 62078)
        pkt[20..22].copy_from_slice(&50000u16.to_be_bytes());
        pkt[22..24].copy_from_slice(&62078u16.to_be_bytes());
        pkt[32] = 0x50; // data offset = 5
        pkt[33] = 0x02; // SYN
        pkt
    }

    #[test]
    fn keypair_and_conf_generation() {
        let bundle = WgKeyBundle::generate();
        assert!(bundle.decode_server_private().is_ok());
        assert!(bundle.decode_client_public().is_ok());
        let conf = bundle.render_client_conf(51820);
        assert!(conf.contains("Address = 10.7.0.2/30"));
        assert!(conf.contains("AllowedIPs = 10.7.0.1/32"));
        assert!(conf.contains("Endpoint = 127.0.0.1:51820"));
        assert!(conf.contains(&bundle.client_private_b64));
        assert!(conf.contains(&bundle.server_public_b64));
    }

    #[test]
    fn ipv4_swap_and_checksum_invariance() {
        let mut pkt = make_ipv4_tcp_syn([10, 7, 0, 2], [10, 7, 0, 1]);
        let before_csum = u16::from_be_bytes([pkt[10], pkt[11]]);
        assert!(reflect_ipv4_packet(&mut pkt));
        assert_eq!(&pkt[12..16], &[10, 7, 0, 1]);
        assert_eq!(&pkt[16..20], &[10, 7, 0, 2]);
        assert_eq!(ipv4_checksum(&pkt[0..20]), before_csum);

        let mut foreign = make_ipv4_tcp_syn([192, 168, 1, 10], [8, 8, 8, 8]);
        assert!(!reflect_ipv4_packet(&mut foreign));
    }

    #[tokio::test]
    async fn end_to_end_boringtun_reflector_roundtrip() {
        let bundle = WgKeyBundle::generate();
        let reflector = WgReflectorHandle::start(bundle.clone(), 0)
            .await
            .expect("reflector failed to bind");
        let server_addr: SocketAddr = format!("127.0.0.1:{}", reflector.port).parse().unwrap();

        let mut client_tunn = Tunn::new(
            bundle.decode_client_private().unwrap(),
            bundle.decode_server_public().unwrap(),
            None,
            None,
            1,
            None,
        );
        let client_sock = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let mut enc_buf = vec![0u8; 2048];
        let mut dec_buf = vec![0u8; 2048];
        let mut rx_buf = vec![0u8; 2048];

        // 1. Handshake init -> response
        if let TunnResult::WriteToNetwork(init) =
            client_tunn.format_handshake_initiation(&mut enc_buf, false)
        {
            client_sock.send_to(init, server_addr).await.unwrap();
        } else {
            panic!("expected HandshakeInit");
        }

        let (n, _) = tokio::time::timeout(Duration::from_secs(2), client_sock.recv_from(&mut rx_buf))
            .await
            .expect("handshake response timed out")
            .unwrap();
        if let TunnResult::WriteToNetwork(keepalive) =
            client_tunn.decapsulate(None, &rx_buf[..n], &mut dec_buf)
        {
            client_sock.send_to(keepalive, server_addr).await.unwrap();
        } else {
            panic!("expected keepalive after HandshakeResponse");
        }

        // 2. Send IPv4 TCP SYN 10.7.0.2 -> 10.7.0.1 and expect reflected 10.7.0.1 -> 10.7.0.2
        let outbound = make_ipv4_tcp_syn([10, 7, 0, 2], [10, 7, 0, 1]);
        if let TunnResult::WriteToNetwork(wire) = client_tunn.encapsulate(&outbound, &mut enc_buf) {
            client_sock.send_to(wire, server_addr).await.unwrap();
        } else {
            panic!("expected WriteToNetwork");
        }

        let (n, _) = tokio::time::timeout(Duration::from_secs(2), client_sock.recv_from(&mut rx_buf))
            .await
            .expect("reflected packet timed out")
            .unwrap();
        match client_tunn.decapsulate(None, &rx_buf[..n], &mut dec_buf) {
            TunnResult::WriteToTunnelV4(reflected, src_ip) => {
                assert_eq!(src_ip, std::net::Ipv4Addr::new(10, 7, 0, 1));
                assert_eq!(&reflected[12..16], &[10, 7, 0, 1]);
                assert_eq!(&reflected[16..20], &[10, 7, 0, 2]);
                assert_eq!(&reflected[20..40], &outbound[20..40]);
            }
            other => panic!("unexpected decapsulate result: {other:?}"),
        }

        reflector.stop().await;
    }
}
