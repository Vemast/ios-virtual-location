use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::time::Duration;

use idevice::dvt::location_simulation::LocationSimulationClient;
use idevice::dvt::message::AuxValue;
use idevice::dvt::remote_server::RemoteServerClient;
use idevice::provider::{IdeviceProvider, UsbmuxdProvider};
use idevice::remote_pairing::{
    RemotePairingClient, RemotePairingLockdownService, RpPairingFile, RpPairingSocket,
    connect_tls_psk_tunnel_native,
};
use idevice::rsd::RsdHandshake;
use idevice::services::core_device_proxy::CoreDeviceProxy;
use idevice::services::lockdown::LockdownClient;
use idevice::services::mobile_image_mounter::ImageMounter;
use idevice::tcp::adapter::Adapter;
use idevice::tcp::handle::AdapterHandle;
use idevice::usbmuxd::{Connection, UsbmuxdAddr, UsbmuxdConnection};
use idevice::{Idevice, IdeviceService, ReadWrite};
use tokio::net::TcpStream;
use tokio::time::timeout;

const DTSERVICEHUB_SERVICE: &str = "com.apple.instruments.dtservicehub";
const RSD_IMAGE_MOUNTER_SERVICE: &str = "com.apple.mobile.mobile_image_mounter.shim.remote";
const DDI_BASE_URL: &str =
    "https://github.com/doronz88/DeveloperDiskImage/raw/main/PersonalizedImages/Xcode_iOS_DDI_Personalized";

#[tokio::main]
async fn main() {
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();

    let args: Vec<String> = std::env::args().collect();
    if args.len() < 2 {
        print_usage();
        std::process::exit(1);
    }

    let res = match args[1].as_str() {
        "pair" => {
            let out = args
                .get(2)
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("PinLock.rppairing"));
            cmd_pair(&out).await
        }
        "test-location" => {
            if args.len() < 4 {
                print_usage();
                std::process::exit(1);
            }
            let lat: f64 = args[2].parse().expect("invalid latitude");
            let lng: f64 = args[3].parse().expect("invalid longitude");
            let hold_secs: u64 = args.get(4).and_then(|s| s.parse().ok()).unwrap_or(15);
            cmd_test_location(lat, lng, hold_secs).await
        }
        "test-rp" => {
            if args.len() < 7 {
                print_usage();
                std::process::exit(1);
            }
            let rp_path = PathBuf::from(&args[2]);
            let ip = args[3].clone();
            let port: u16 = args[4].parse().expect("invalid port");
            let lat: f64 = args[5].parse().expect("invalid latitude");
            let lng: f64 = args[6].parse().expect("invalid longitude");
            let hold_secs: u64 = args.get(7).and_then(|s| s.parse().ok()).unwrap_or(10);
            cmd_test_rp(&rp_path, &ip, port, lat, lng, hold_secs).await
        }
        _ => {
            print_usage();
            std::process::exit(1);
        }
    };

    if let Err(e) = res {
        eprintln!("ERROR: {e}");
        std::process::exit(1);
    }
}

fn print_usage() {
    eprintln!("PinLock USB Companion CLI");
    eprintln!("Usage:");
    eprintln!("  pinlock-cli pair [output_path.rppairing]");
    eprintln!("  pinlock-cli test-location <lat> <lng> [hold_secs=15]");
    eprintln!("  pinlock-cli test-rp <file.rppairing> <ip> <port> <lat> <lng> [hold_secs=10]");
}

async fn connect_usb() -> Result<UsbmuxdProvider, String> {
    let addr = UsbmuxdAddr::from_env_var().map_err(|e| format!("usbmuxd addr error: {e}"))?;
    let mut mux = addr
        .connect(0)
        .await
        .map_err(|e| format!("Failed connecting to usbmuxd (ensure iTunes/Apple Mobile Device Service is running): {e:?}"))?;

    let devices = mux
        .get_devices()
        .await
        .map_err(|e| format!("Failed listing USB devices: {e:?}"))?;

    if devices.is_empty() {
        return Err("No iOS device detected over USB. Unlock the iPhone, trust this PC, and close 3uTools.".to_string());
    }

    let dev = devices
        .iter()
        .find(|d| matches!(d.connection_type, Connection::Usb))
        .unwrap_or(&devices[0]);

    println!(
        "Found device UDID={} (id={}, type={:?})",
        dev.udid, dev.device_id, dev.connection_type
    );
    Ok(dev.to_provider(addr, "PinLockCLI"))
}

async fn cmd_pair(out_path: &Path) -> Result<(), String> {
    let provider = connect_usb().await?;
    println!("Connecting to RemotePairing service over USB...");
    println!("If your iPhone prompts to Allow/Trust or asks for your passcode, confirm it now.");

    let service = RemotePairingLockdownService::connect(&provider)
        .await
        .map_err(|e| format!("RemotePairingLockdownService connect failed: {e:?}"))?;

    let mut client = service
        .into_client("PinLock")
        .map_err(|e| format!("Failed creating RemotePairingClient: {e:?}"))?;

    let mut rp_file = RpPairingFile::generate("PinLock");
    client
        .connect(&mut rp_file, || async { "000000".to_string() })
        .await
        .map_err(|e| format!("Remote Pairing failed: {e:?}"))?;

    if let Some(parent) = out_path.parent() {
        if !parent.as_os_str().is_empty() {
            let _ = tokio::fs::create_dir_all(parent).await;
        }
    }
    rp_file
        .write_to_file(out_path)
        .await
        .map_err(|e| format!("Failed writing pairing file: {e:?}"))?;

    println!("SUCCESS: Saved Remote Pairing file to {}", out_path.display());
    println!("Copy this file to the iPhone's Files app and import it in PinLock -> Setup.");
    Ok(())
}

async fn cmd_test_rp(
    rp_path: &Path,
    ip: &str,
    port: u16,
    lat: f64,
    lng: f64,
    hold_secs: u64,
) -> Result<(), String> {
    let mut rp_file = RpPairingFile::read_from_file(rp_path)
        .await
        .map_err(|e| format!("read rppairing: {e:?}"))?;

    let addr = format!("{ip}:{port}");
    println!("Connecting to remotepairingd at {addr}...");
    let stream = timeout(Duration::from_secs(6), TcpStream::connect(&addr))
        .await
        .map_err(|_| format!("Timed out connecting {addr}"))?
        .map_err(|e| format!("Connect {addr}: {e}"))?;

    let mut rp_client = RemotePairingClient::new(RpPairingSocket::new(stream), "PinLock");
    rp_client
        .attempt_pair_verify()
        .await
        .map_err(|e| format!("attempt_pair_verify: {e:?}"))?;
    println!("attempt_pair_verify OK");

    rp_client
        .validate_pairing(&mut rp_file)
        .await
        .map_err(|e| format!("validate_pairing: {e:?}"))?;
    println!("validate_pairing OK");

    let tunnel_port = rp_client
        .create_tcp_listener()
        .await
        .map_err(|e| format!("create_tcp_listener: {e:?}"))?;
    println!("CDTunnel TCP listener port: {tunnel_port}");

    let tun_addr = format!("{ip}:{tunnel_port}");
    let tunnel_stream = TcpStream::connect(&tun_addr)
        .await
        .map_err(|e| format!("Connect CDTunnel {tun_addr}: {e}"))?;
    let cd_tunnel = connect_tls_psk_tunnel_native(tunnel_stream, rp_client.encryption_key())
        .await
        .map_err(|e| format!("connect_tls_psk_tunnel_native: {e:?}"))?;
    let rsd_port = cd_tunnel.info.server_rsd_port;
    let our_ip: IpAddr = cd_tunnel.info.client_address.parse().map_err(|e| format!("{e}"))?;
    let their_ip: IpAddr = cd_tunnel.info.server_address.parse().map_err(|e| format!("{e}"))?;
    let mtu = cd_tunnel.info.mtu as usize;
    println!("TLS-PSK CDTunnel OK (RSD port {rsd_port}, MTU {mtu})");

    let mut adapter = Adapter::new(Box::new(cd_tunnel.into_inner()), our_ip, their_ip);
    adapter.set_mss(mtu.saturating_sub(60));
    let mut handle = adapter.to_async_handle();
    let rsd_stream = handle
        .connect(rsd_port)
        .await
        .map_err(|e| format!("RSD connect: {e:?}"))?;
    let handshake = RsdHandshake::new(rsd_stream)
        .await
        .map_err(|e| format!("RSD handshake: {e:?}"))?;
    println!("RSD handshake OK ({} services)", handshake.services.len());

    let dt_port = handshake
        .services
        .get(DTSERVICEHUB_SERVICE)
        .map(|s| s.port)
        .ok_or_else(|| format!("{DTSERVICEHUB_SERVICE} missing (mount DDI first)"))?;
    let dt_stream = handle
        .connect(dt_port)
        .await
        .map_err(|e| format!("dtservicehub connect: {e:?}"))?;
    let mut remote = RemoteServerClient::new(dt_stream);

    let mut caps = plist::Dictionary::new();
    caps.insert("com.apple.private.DTXBlockCompression".into(), plist::Value::Integer(0i64.into()));
    caps.insert("com.apple.private.DTXConnection".into(), plist::Value::Integer(1i64.into()));
    let _ = remote
        .call_method(
            0,
            Some("_notifyOfPublishedCapabilities:"),
            Some(vec![AuxValue::archived_value(plist::Value::Dictionary(caps))]),
            false,
        )
        .await;
    let _ = timeout(Duration::from_secs(2), remote.read_message(0)).await;

    let mut loc_sim = LocationSimulationClient::new(&mut remote)
        .await
        .map_err(|e| format!("LocationSimulationClient: {e:?}"))?;
    loc_sim
        .set(lat, lng)
        .await
        .map_err(|e| format!("LocationSimulation set: {e:?}"))?;
    println!("SUCCESS (Remote Pairing): Simulated GPS location set to ({lat:.6}, {lng:.6})!");

    if hold_secs > 0 {
        println!("Holding location for {hold_secs}s...");
        tokio::time::sleep(Duration::from_secs(hold_secs)).await;
        loc_sim.clear().await.map_err(|e| format!("clear: {e:?}"))?;
        println!("Cleared simulated location.");
    }
    Ok(())
}

async fn cmd_test_location(lat: f64, lng: f64, hold_secs: u64) -> Result<(), String> {
    let provider = connect_usb().await?;

    let ecid = query_ecid_usb(&provider).await?;
    println!("Device ECID: {ecid}");

    let (mut handle, mut handshake) = open_usb_rsd(&provider).await?;
    println!("RSD handshake succeeded ({} services)", handshake.services.len());

    if !handshake.services.contains_key(DTSERVICEHUB_SERVICE) {
        println!("{DTSERVICEHUB_SERVICE} not present yet; mounting Personalized DDI...");
        let cache_dir = PathBuf::from(".ddi_cache");
        ensure_ddi_cached(&cache_dir).await?;
        let image = tokio::fs::read(cache_dir.join("Image.dmg"))
            .await
            .map_err(|e| format!("read Image.dmg: {e}"))?;
        let trust_cache = tokio::fs::read(cache_dir.join("Image.dmg.trustcache"))
            .await
            .map_err(|e| format!("read trustcache: {e}"))?;
        let manifest = tokio::fs::read(cache_dir.join("BuildManifest.plist"))
            .await
            .map_err(|e| format!("read BuildManifest.plist: {e}"))?;

        let rsd_mounted = match handshake.services.get(RSD_IMAGE_MOUNTER_SERVICE).map(|s| s.port) {
            Some(port) => {
                let stream = handle
                    .connect(port)
                    .await
                    .map_err(|e| format!("RSD mounter connect: {e:?}"))?;
                let mut idev = Idevice::new(Box::new(stream), "PinLockCLI");
                idev.rsd_checkin()
                    .await
                    .map_err(|e| format!("RSD mounter checkin: {e:?}"))?;
                let mut mounter = ImageMounter::new(idev);
                if mounter.lookup_image("Personalized").await.is_ok() {
                    Ok(())
                } else {
                    mounter
                        .mount_personalized_rsd(
                            &mut handle,
                            &mut handshake,
                            image.clone(),
                            trust_cache.clone(),
                            &manifest,
                            None,
                            ecid,
                        )
                        .await
                        .map_err(|e| format!("RSD mount_personalized: {e:?}"))
                }
            }
            None => Err("RSD ImageMounter service not present".to_string()),
        };

        if let Err(rsd_err) = rsd_mounted {
            println!("RSD DDI mount note ({rsd_err}); trying Lockdown ImageMounter...");
            let mut mounter = ImageMounter::connect(&provider)
                .await
                .map_err(|e| format!("Lockdown ImageMounter connect: {e:?}"))?;
            if mounter.lookup_image("Personalized").await.is_err() {
                mounter
                    .mount_personalized(&provider, image, trust_cache, &manifest, None, ecid)
                    .await
                    .map_err(|e| format!("Lockdown mount_personalized: {e:?}"))?;
            }
        }

        drop(handle);
        let reopened = open_usb_rsd(&provider).await?;
        handle = reopened.0;
        handshake = reopened.1;
    }

    let dt_port = handshake
        .services
        .get(DTSERVICEHUB_SERVICE)
        .map(|s| s.port)
        .ok_or_else(|| format!("{DTSERVICEHUB_SERVICE} missing after DDI mount"))?;

    let dt_stream = handle
        .connect(dt_port)
        .await
        .map_err(|e| format!("dtservicehub connect failed: {e:?}"))?;
    let mut remote = RemoteServerClient::new(dt_stream);

    let mut caps = plist::Dictionary::new();
    caps.insert(
        "com.apple.private.DTXBlockCompression".into(),
        plist::Value::Integer(0i64.into()),
    );
    caps.insert(
        "com.apple.private.DTXConnection".into(),
        plist::Value::Integer(1i64.into()),
    );
    let _ = remote
        .call_method(
            0,
            Some("_notifyOfPublishedCapabilities:"),
            Some(vec![AuxValue::archived_value(plist::Value::Dictionary(caps))]),
            false,
        )
        .await;
    let _ = timeout(Duration::from_secs(2), remote.read_message(0)).await;

    let mut loc_sim = LocationSimulationClient::new(&mut remote)
        .await
        .map_err(|e| format!("LocationSimulationClient failed: {e:?}"))?;

    loc_sim
        .set(lat, lng)
        .await
        .map_err(|e| format!("LocationSimulation set failed: {e:?}"))?;

    println!("SUCCESS: Simulated GPS location set to ({lat:.6}, {lng:.6})!");

    if hold_secs > 0 {
        println!("Holding location for {hold_secs}s (check Apple Maps / Google Maps on the iPhone)...");
        tokio::select! {
            _ = tokio::time::sleep(Duration::from_secs(hold_secs)) => {}
            _ = tokio::signal::ctrl_c() => {}
        }
        loc_sim
            .clear()
            .await
            .map_err(|e| format!("LocationSimulation clear failed: {e:?}"))?;
        println!("Cleared simulated location back to real GPS.");
    }

    Ok(())
}

async fn query_ecid_usb(provider: &UsbmuxdProvider) -> Result<u64, String> {
    let mut lockdown = LockdownClient::connect(provider)
        .await
        .map_err(|e| format!("Lockdown connect failed: {e:?}"))?;
    if let Ok(ver) = lockdown.get_value(Some("ProductVersion"), None).await {
        if let Some(s) = ver.as_string() {
            println!("Device iOS Version: {s}");
        }
    }
    let pairing = provider
        .get_pairing_file()
        .await
        .map_err(|e| format!("get_pairing_file failed: {e:?}"))?;
    lockdown
        .start_session(&pairing)
        .await
        .map_err(|e| format!("Lockdown start_session failed: {e:?}"))?;
    let ecid_val = lockdown
        .get_value(Some("UniqueChipID"), None)
        .await
        .map_err(|e| format!("UniqueChipID lookup failed: {e:?}"))?;
    ecid_val
        .as_unsigned_integer()
        .ok_or_else(|| "UniqueChipID not unsigned".to_string())
}

async fn open_usb_rsd(provider: &UsbmuxdProvider) -> Result<(AdapterHandle, RsdHandshake), String> {
    let proxy = CoreDeviceProxy::connect(provider)
        .await
        .map_err(|e| format!("CoreDeviceProxy connect failed: {e:?}"))?;
    let rsd_port = proxy.tunnel_info().server_rsd_port;
    let adapter = proxy
        .create_software_tunnel()
        .map_err(|e| format!("create_software_tunnel failed: {e:?}"))?;
    let mut handle = adapter.to_async_handle();
    let rsd_stream = handle
        .connect(rsd_port)
        .await
        .map_err(|e| format!("RSD connect failed: {e:?}"))?;
    let handshake = RsdHandshake::new(rsd_stream)
        .await
        .map_err(|e| format!("RSD handshake failed: {e:?}"))?;
    Ok((handle, handshake))
}

async fn ensure_ddi_cached(dir: &Path) -> Result<(), String> {
    tokio::fs::create_dir_all(dir)
        .await
        .map_err(|e| format!("create cache dir: {e}"))?;
    let files = [
        ("Image.dmg", 1_000_000usize),
        ("Image.dmg.trustcache", 64usize),
        ("BuildManifest.plist", 1_024usize),
    ];
    let client = reqwest::Client::builder()
        .user_agent("PinLockCLI/1.0")
        .build()
        .map_err(|e| format!("reqwest client: {e}"))?;

    for (name, min_len) in files {
        let dest = dir.join(name);
        if tokio::fs::metadata(&dest)
            .await
            .map(|m| m.len() as usize >= min_len)
            .unwrap_or(false)
        {
            continue;
        }
        println!("Downloading {name}...");
        let resp = client
            .get(format!("{DDI_BASE_URL}/{name}"))
            .send()
            .await
            .map_err(|e| format!("download {name}: {e}"))?;
        if !resp.status().is_success() {
            return Err(format!("HTTP {} for {name}", resp.status()));
        }
        let bytes = resp.bytes().await.map_err(|e| format!("read {name}: {e}"))?;
        if bytes.len() < min_len {
            return Err(format!("{name} too small ({} bytes)", bytes.len()));
        }
        tokio::fs::write(&dest, &bytes)
            .await
            .map_err(|e| format!("write {name}: {e}"))?;
    }
    Ok(())
}
