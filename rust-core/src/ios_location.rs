use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};

use idevice::dvt::location_simulation::LocationSimulationClient;
use idevice::dvt::message::AuxValue;
use idevice::dvt::remote_server::RemoteServerClient;
use idevice::pairing_file::PairingFile;
use idevice::provider::TcpProvider;
use idevice::remote_pairing::{
    RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native,
};
use idevice::rsd::RsdHandshake;
use idevice::services::core_device_proxy::CoreDeviceProxy;
use idevice::tcp::adapter::Adapter;
use idevice::tcp::handle::AdapterHandle;
use idevice::{IdeviceService, ReadWrite};
use serde::{Deserialize, Serialize};
use tokio::net::TcpStream;
use tokio::runtime::{Builder, Runtime};
use tokio::sync::{Mutex as AsyncMutex, mpsc};
use tokio::time::{Duration, interval, timeout};

use crate::ddi::{
    download_ddi_if_needed, ensure_personalized_ddi_mounted, ensure_personalized_ddi_mounted_rsd,
    has_cached_ddi, query_device_info, query_ecid_rsd,
};
use crate::logger::log_info;
use crate::wg_loopback::{DEFAULT_WG_PORT, WgKeyBundle, WgReflectorHandle};

const LEGACY_PAIRING_FILENAME: &str = "pairing.mobiledevicepairing";
const RP_PAIRING_FILENAME: &str = "rp_pairing.plist";
const CONFIG_FILENAME: &str = "pinlock_config.json";
const LOCKDOWN_PORT: u16 = 62078;
const DEFAULT_RP_PORT: u16 = 49152;
const DTSERVICEHUB_SERVICE: &str = "com.apple.instruments.dtservicehub";

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
struct PersistedConfig {
    device_ip: String,
    use_internal_wg: bool,
    rp_port: u16,
}

impl Default for PersistedConfig {
    fn default() -> Self {
        Self {
            device_ip: "10.7.0.1".to_string(),
            use_internal_wg: true,
            rp_port: DEFAULT_RP_PORT,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct EngineStatus {
    pub state: String,
    pub message: String,
    pub locked_lat: Option<f64>,
    pub locked_lng: Option<f64>,
    pub wg_running: bool,
    pub wg_port: u16,
    pub has_pairing_file: bool,
    pub pairing_mode: String,
    pub has_cached_ddi: bool,
    pub device_ip: String,
    pub use_internal_wg: bool,
    pub rp_port: u16,
}

#[derive(Clone, Debug)]
struct SharedState {
    state: String,
    message: String,
    locked_lat: Option<f64>,
    locked_lng: Option<f64>,
    wg_running: bool,
    wg_port: u16,
    config: PersistedConfig,
}

enum EngineCmd {
    Lock { lat: f64, lng: f64 },
    Reset,
}

enum TunnelGuard {
    Legacy(AdapterHandle),
    RemotePairing {
        _rp_client: RemotePairingClient<RpPairingSocket<TcpStream>>,
        _adapter: AdapterHandle,
    },
}

impl TunnelGuard {
    fn adapter_mut(&mut self) -> &mut AdapterHandle {
        match self {
            Self::Legacy(h) => h,
            Self::RemotePairing { _adapter, .. } => _adapter,
        }
    }
}

pub struct PinLockEngine {
    rt: Runtime,
    data_dir: PathBuf,
    shared: Arc<Mutex<SharedState>>,
    wg_keys: WgKeyBundle,
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    cmd_tx: mpsc::UnboundedSender<EngineCmd>,
}

static ENGINE: OnceLock<PinLockEngine> = OnceLock::new();

pub fn init_engine(data_dir: &Path) -> Result<(), String> {
    if ENGINE.get().is_some() {
        return Ok(());
    }

    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();

    std::fs::create_dir_all(data_dir)
        .map_err(|e| format!("failed to create app data directory: {e}"))?;

    let wg_keys = WgKeyBundle::load_or_generate(data_dir)?;
    let config = load_config(data_dir);

    let rt = Builder::new_multi_thread()
        .worker_threads(3)
        .enable_all()
        .build()
        .map_err(|e| format!("failed to create Tokio runtime: {e}"))?;

    let shared = Arc::new(Mutex::new(SharedState {
        state: "idle".to_string(),
        message: "Ready".to_string(),
        locked_lat: None,
        locked_lng: None,
        wg_running: false,
        wg_port: DEFAULT_WG_PORT,
        config: config.clone(),
    }));

    let wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>> = Arc::new(AsyncMutex::new(None));
    let (cmd_tx, cmd_rx) = mpsc::unbounded_channel();

    let engine = PinLockEngine {
        rt,
        data_dir: data_dir.to_path_buf(),
        shared: shared.clone(),
        wg_keys: wg_keys.clone(),
        wg_handle: wg_handle.clone(),
        cmd_tx,
    };

    if ENGINE.set(engine).is_err() {
        return Ok(());
    }

    let eng = ENGINE.get().unwrap();
    let dir_clone = eng.data_dir.clone();
    let keys_clone = eng.wg_keys.clone();
    let shared_clone = eng.shared.clone();
    let wg_clone = eng.wg_handle.clone();

    eng.rt.spawn(async move {
        if config.use_internal_wg {
            let _ = start_wg_inner(keys_clone.clone(), wg_clone.clone(), shared_clone.clone()).await;
        }
        supervisor_loop(dir_clone, keys_clone, wg_clone, shared_clone, cmd_rx).await;
    });

    log_info("PinLock core engine initialized");
    Ok(())
}

pub fn engine() -> Result<&'static PinLockEngine, String> {
    ENGINE
        .get()
        .ok_or_else(|| "PinLock engine not initialized".to_string())
}

impl PinLockEngine {
    pub fn legacy_pairing_path(&self) -> PathBuf {
        self.data_dir.join(LEGACY_PAIRING_FILENAME)
    }

    pub fn rp_pairing_path(&self) -> PathBuf {
        self.data_dir.join(RP_PAIRING_FILENAME)
    }

    pub fn pairing_mode(&self) -> &'static str {
        if self.rp_pairing_path().exists() {
            "remote_pairing"
        } else if self.legacy_pairing_path().exists() {
            "legacy_lockdown"
        } else {
            "none"
        }
    }

    pub fn has_pairing_file(&self) -> bool {
        self.pairing_mode() != "none"
    }

    pub fn save_pairing_file(&self, bytes: &[u8]) -> Result<(), String> {
        if RpPairingFile::from_bytes(bytes).is_ok() {
            std::fs::write(self.rp_pairing_path(), bytes)
                .map_err(|e| format!("failed saving Remote Pairing file: {e}"))?;
            log_info("Saved and validated Remote Pairing (.rppairing) file");
            return Ok(());
        }

        if PairingFile::from_bytes(bytes).is_ok() {
            std::fs::write(self.legacy_pairing_path(), bytes)
                .map_err(|e| format!("failed saving legacy Lockdown pairing file: {e}"))?;
            log_info("Saved legacy Lockdown pairing file (iOS 26.4+/27 requires Remote Pairing)");
            return Ok(());
        }

        Err("file is neither a Remote Pairing (.rppairing) nor Lockdown pairing plist".to_string())
    }

    pub fn get_wg_config(&self) -> String {
        let port = self
            .shared
            .lock()
            .map(|s| s.wg_port)
            .unwrap_or(DEFAULT_WG_PORT);
        self.wg_keys.render_client_conf(port)
    }

    pub fn set_config(&self, device_ip: &str, use_internal_wg: bool) -> Result<(), String> {
        let trimmed = device_ip.trim();
        trimmed
            .parse::<IpAddr>()
            .map_err(|e| format!("invalid IP address '{trimmed}': {e}"))?;

        let mut updated = current_config(&self.shared);
        updated.device_ip = trimmed.to_string();
        updated.use_internal_wg = use_internal_wg;
        save_config(&self.data_dir, &updated)?;

        if let Ok(mut guard) = self.shared.lock() {
            guard.config = updated;
        }

        if use_internal_wg {
            self.start_wg()?;
        } else {
            self.stop_wg()?;
        }

        log_info(format!(
            "Updated config: ip={trimmed}, internal_wg={use_internal_wg}"
        ));
        Ok(())
    }

    pub fn set_rp_port(&self, port: u16) -> Result<(), String> {
        if port == 0 {
            return Err("invalid port 0".to_string());
        }
        let mut updated = current_config(&self.shared);
        if updated.rp_port == port {
            return Ok(());
        }
        updated.rp_port = port;
        save_config(&self.data_dir, &updated)?;
        if let Ok(mut guard) = self.shared.lock() {
            guard.config = updated;
        }
        log_info(format!("Remote Pairing port set to {port}"));
        Ok(())
    }

    pub fn pair_on_device(&self) -> Result<(), String> {
        let data_dir = self.data_dir.clone();
        let wg_keys = self.wg_keys.clone();
        let wg_handle = self.wg_handle.clone();
        let shared = self.shared.clone();

        self.rt.spawn(async move {
            let cfg = current_config(&shared);
            if cfg.use_internal_wg {
                let _ = start_wg_inner(wg_keys, wg_handle, shared.clone()).await;
            }
            update_status(
                &shared,
                "pairing",
                format!(
                    "Pairing on {}:{} (tap Allow if prompted)...",
                    cfg.device_ip, cfg.rp_port
                ),
                None,
                None,
            );

            match pair_remote_on_device(data_dir, cfg).await {
                Ok(()) => {
                    update_status(&shared, "idle", "Remote Pairing saved and ready!", None, None);
                }
                Err(e) => {
                    log_info(format!("On-device Remote Pairing failed: {e}"));
                    update_status(&shared, "error", format!("Pairing failed: {e}"), None, None);
                }
            }
        });
        Ok(())
    }

    pub fn start_wg(&self) -> Result<(), String> {
        let keys = self.wg_keys.clone();
        let wg_handle = self.wg_handle.clone();
        let shared = self.shared.clone();
        self.rt
            .block_on(async move { start_wg_inner(keys, wg_handle, shared).await })
    }

    pub fn stop_wg(&self) -> Result<(), String> {
        let wg_handle = self.wg_handle.clone();
        let shared = self.shared.clone();
        self.rt.block_on(async move {
            stop_wg_inner(wg_handle, shared).await;
        });
        Ok(())
    }

    pub fn lock_location(&self, lat: f64, lng: f64) -> Result<(), String> {
        if !lat.is_finite()
            || !lng.is_finite()
            || !(-90.0..=90.0).contains(&lat)
            || !(-180.0..=180.0).contains(&lng)
        {
            return Err("invalid GPS coordinates".to_string());
        }
        if !self.has_pairing_file() {
            return Err("pairing file not imported yet".to_string());
        }
        self.cmd_tx
            .send(EngineCmd::Lock { lat, lng })
            .map_err(|_| "engine supervisor stopped".to_string())
    }

    pub fn reset_location(&self) -> Result<(), String> {
        self.cmd_tx
            .send(EngineCmd::Reset)
            .map_err(|_| "engine supervisor stopped".to_string())
    }

    pub fn download_ddi(&self) -> Result<(), String> {
        let dir = self.data_dir.clone();
        self.rt.spawn(async move {
            if let Err(e) = download_ddi_if_needed(dir).await {
                log_info(format!("DDI download error: {e}"));
            }
        });
        Ok(())
    }

    pub fn has_cached_ddi(&self) -> bool {
        has_cached_ddi(&self.data_dir)
    }

    pub fn status_json(&self) -> String {
        let snap = self
            .shared
            .lock()
            .ok()
            .map(|s| s.clone())
            .unwrap_or_else(|| SharedState {
                state: "error".into(),
                message: "state lock error".into(),
                locked_lat: None,
                locked_lng: None,
                wg_running: false,
                wg_port: DEFAULT_WG_PORT,
                config: PersistedConfig::default(),
            });

        let out = EngineStatus {
            state: snap.state,
            message: snap.message,
            locked_lat: snap.locked_lat,
            locked_lng: snap.locked_lng,
            wg_running: snap.wg_running,
            wg_port: snap.wg_port,
            has_pairing_file: self.has_pairing_file(),
            pairing_mode: self.pairing_mode().to_string(),
            has_cached_ddi: self.has_cached_ddi(),
            device_ip: snap.config.device_ip,
            use_internal_wg: snap.config.use_internal_wg,
            rp_port: snap.config.rp_port,
        };
        serde_json::to_string(&out).unwrap_or_else(|_| "{}".to_string())
    }
}

async fn pair_remote_on_device(data_dir: PathBuf, cfg: PersistedConfig) -> Result<(), String> {
    let addr = format!("{}:{}", cfg.device_ip, cfg.rp_port);
    log_info(format!("Connecting to remotepairingd at {addr}..."));
    let stream = timeout(Duration::from_secs(6), TcpStream::connect(&addr))
        .await
        .map_err(|_| format!("Timed out connecting to {addr} (ensure WireGuard is ON)"))?
        .map_err(|e| format!("Cannot connect to {addr}: {e}"))?;

    let mut client = RemotePairingClient::new(RpPairingSocket::new(stream), "PinLock");
    let mut rp_file = RpPairingFile::generate("PinLock");

    client
        .pair(&mut rp_file, || async { "000000".to_string() })
        .await
        .map_err(|e| format!("{e:?}"))?;

    rp_file
        .write_to_file(data_dir.join(RP_PAIRING_FILENAME))
        .await
        .map_err(|e| format!("failed saving rp_pairing.plist: {e:?}"))?;

    log_info("On-device Remote Pairing completed and saved!");
    Ok(())
}

async fn start_wg_inner(
    keys: WgKeyBundle,
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    shared: Arc<Mutex<SharedState>>,
) -> Result<(), String> {
    let mut guard = wg_handle.lock().await;
    if guard.is_some() {
        return Ok(());
    }
    let handle = match WgReflectorHandle::start(keys.clone(), DEFAULT_WG_PORT).await {
        Ok(h) => h,
        Err(e) => {
            log_info(format!("Primary port {DEFAULT_WG_PORT} busy ({e}), trying fallback"));
            WgReflectorHandle::start(keys, 0).await?
        }
    };
    let port = handle.port;
    *guard = Some(handle);
    if let Ok(mut s) = shared.lock() {
        s.wg_running = true;
        s.wg_port = port;
    }
    Ok(())
}

async fn stop_wg_inner(
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    shared: Arc<Mutex<SharedState>>,
) {
    let existing = wg_handle.lock().await.take();
    if let Some(h) = existing {
        h.stop().await;
    }
    if let Ok(mut s) = shared.lock() {
        s.wg_running = false;
    }
}

fn update_status(
    shared: &Arc<Mutex<SharedState>>,
    state: &str,
    message: impl Into<String>,
    lat: Option<f64>,
    lng: Option<f64>,
) {
    if let Ok(mut s) = shared.lock() {
        s.state = state.to_string();
        s.message = message.into();
        s.locked_lat = lat;
        s.locked_lng = lng;
    }
}

fn current_config(shared: &Arc<Mutex<SharedState>>) -> PersistedConfig {
    shared
        .lock()
        .map(|s| s.config.clone())
        .unwrap_or_default()
}

async fn supervisor_loop(
    data_dir: PathBuf,
    wg_keys: WgKeyBundle,
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    shared: Arc<Mutex<SharedState>>,
    mut cmd_rx: mpsc::UnboundedReceiver<EngineCmd>,
) {
    let mut target: Option<(f64, f64)> = None;

    loop {
        if target.is_none() {
            match cmd_rx.recv().await {
                Some(EngineCmd::Lock { lat, lng }) => {
                    target = Some((lat, lng));
                }
                Some(EngineCmd::Reset) => {
                    let cfg = current_config(&shared);
                    let _ = one_shot_clear(data_dir.clone(), cfg).await;
                    update_status(&shared, "idle", "Location reset to real GPS", None, None);
                }
                None => break,
            }
            continue;
        }

        while let Ok(cmd) = cmd_rx.try_recv() {
            match cmd {
                EngineCmd::Lock { lat, lng } => target = Some((lat, lng)),
                EngineCmd::Reset => target = None,
            }
        }

        let Some((lat, lng)) = target else {
            update_status(&shared, "idle", "Location reset to real GPS", None, None);
            continue;
        };

        let cfg = current_config(&shared);
        if cfg.use_internal_wg {
            update_status(
                &shared,
                "starting_vpn",
                "Starting local WireGuard listener...",
                Some(lat),
                Some(lng),
            );
            if let Err(e) = start_wg_inner(wg_keys.clone(), wg_handle.clone(), shared.clone()).await {
                log_info(format!("WireGuard error: {e}"));
                update_status(
                    &shared,
                    "error",
                    format!("WireGuard error: {e}"),
                    Some(lat),
                    Some(lng),
                );
                target = wait_or_cancel(Duration::from_secs(3), &mut cmd_rx, target).await;
                continue;
            }
        }

        match run_location_session(
            data_dir.clone(),
            cfg,
            shared.clone(),
            (lat, lng),
            &mut cmd_rx,
        )
        .await
        {
            SessionOutcome::ResetRequested => {
                target = None;
                update_status(&shared, "idle", "Location reset to real GPS", None, None);
            }
            SessionOutcome::ChannelClosed => break,
            SessionOutcome::Disconnected { err, latest_target } => {
                target = latest_target;
                log_info(format!("Session disconnected: {err}"));
                if target.is_some() {
                    let hint = if err.contains("Timed out")
                        || err.contains("refused")
                        || err.contains("10.7.0.1")
                    {
                        format!("{err} — ensure WireGuard is ON")
                    } else {
                        err
                    };
                    update_status(
                        &shared,
                        "error",
                        hint,
                        target.map(|t| t.0),
                        target.map(|t| t.1),
                    );
                    target = wait_or_cancel(Duration::from_secs(3), &mut cmd_rx, target).await;
                }
            }
        }
    }
}

enum SessionOutcome {
    ResetRequested,
    Disconnected {
        err: String,
        latest_target: Option<(f64, f64)>,
    },
    ChannelClosed,
}

async fn wait_or_cancel(
    dur: Duration,
    cmd_rx: &mut mpsc::UnboundedReceiver<EngineCmd>,
    mut target: Option<(f64, f64)>,
) -> Option<(f64, f64)> {
    let sleep = tokio::time::sleep(dur);
    tokio::pin!(sleep);
    loop {
        tokio::select! {
            _ = &mut sleep => return target,
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(EngineCmd::Lock { lat, lng }) => {
                        target = Some((lat, lng));
                    }
                    Some(EngineCmd::Reset) | None => {
                        return None;
                    }
                }
            }
        }
    }
}

fn load_legacy_provider(data_dir: &Path, cfg: &PersistedConfig) -> Result<TcpProvider, String> {
    let pairing_path = data_dir.join(LEGACY_PAIRING_FILENAME);
    let bytes = std::fs::read(&pairing_path)
        .map_err(|e| format!("failed reading pairing file: {e}"))?;
    let pairing_file = PairingFile::from_bytes(&bytes)
        .map_err(|e| format!("invalid pairing file: {e:?}"))?;
    let addr: IpAddr = cfg
        .device_ip
        .parse()
        .map_err(|e| format!("invalid device IP: {e}"))?;

    Ok(TcpProvider {
        addr,
        scope_id: None,
        pairing_file,
        label: "PinLock".to_string(),
    })
}

async fn open_remote_pairing_rsd(
    data_dir: &Path,
    cfg: &PersistedConfig,
) -> Result<(TunnelGuard, RsdHandshake), String> {
    let rp_path = data_dir.join(RP_PAIRING_FILENAME);
    let mut rp_file = RpPairingFile::read_from_file(&rp_path)
        .await
        .map_err(|e| format!("failed loading rp_pairing.plist: {e:?}"))?;

    let rp_addr = format!("{}:{}", cfg.device_ip, cfg.rp_port);
    log_info(format!("Connecting to remotepairingd at {rp_addr}..."));
    let rp_stream = timeout(Duration::from_secs(6), TcpStream::connect(&rp_addr))
        .await
        .map_err(|_| format!("Timed out connecting to {rp_addr} (check WireGuard + rp_port)"))?
        .map_err(|e| format!("Cannot connect to {rp_addr}: {e}"))?;

    let mut rp_client = RemotePairingClient::new(RpPairingSocket::new(rp_stream), "PinLock");

    timeout(Duration::from_secs(8), rp_client.attempt_pair_verify())
        .await
        .map_err(|_| "Timed out during attemptPairVerify".to_string())?
        .map_err(|e| format!("attemptPairVerify failed: {e:?}"))?;

    timeout(Duration::from_secs(8), rp_client.validate_pairing(&mut rp_file))
        .await
        .map_err(|_| "Timed out validating Remote Pairing".to_string())?
        .map_err(|e| format!("Remote Pairing validate failed (re-pair via pinlock-cli): {e:?}"))?;

    let tunnel_port = timeout(Duration::from_secs(8), rp_client.create_tcp_listener())
        .await
        .map_err(|_| "Timed out creating Remote Pairing TCP listener".to_string())?
        .map_err(|e| format!("create_tcp_listener failed: {e:?}"))?;

    let tun_addr = format!("{}:{}", cfg.device_ip, tunnel_port);
    log_info(format!("Opening TLS-PSK CDTunnel on {tun_addr}..."));
    let tunnel_stream = timeout(Duration::from_secs(6), TcpStream::connect(&tun_addr))
        .await
        .map_err(|_| format!("Timed out connecting to CDTunnel port {tunnel_port}"))?
        .map_err(|e| format!("CDTunnel TCP connect failed: {e}"))?;

    let cd_tunnel = timeout(
        Duration::from_secs(10),
        connect_tls_psk_tunnel_native(tunnel_stream, rp_client.encryption_key()),
    )
    .await
    .map_err(|_| "Timed out during TLS-PSK CDTunnel handshake".to_string())?
    .map_err(|e| format!("TLS-PSK CDTunnel failed: {e:?}"))?;

    let rsd_port = cd_tunnel.info.server_rsd_port;
    let our_ip: IpAddr = cd_tunnel
        .info
        .client_address
        .parse()
        .map_err(|e| format!("bad tunnel client IP: {e}"))?;
    let their_ip: IpAddr = cd_tunnel
        .info
        .server_address
        .parse()
        .map_err(|e| format!("bad tunnel server IP: {e}"))?;
    let mtu = cd_tunnel.info.mtu as usize;

    log_info(format!("CDTunnel ready (RSD port {rsd_port}, MTU {mtu})"));

    let mut adapter = Adapter::new(Box::new(cd_tunnel.into_inner()), our_ip, their_ip);
    adapter.set_mss(mtu.saturating_sub(60));
    let mut handle = adapter.to_async_handle();

    let rsd_stream = timeout(Duration::from_secs(10), handle.connect(rsd_port))
        .await
        .map_err(|_| "Timed out connecting RSD port".to_string())?
        .map_err(|e| format!("RSD connect failed: {e:?}"))?;

    let handshake = timeout(Duration::from_secs(10), RsdHandshake::new(rsd_stream))
        .await
        .map_err(|_| "Timed out during RSD handshake".to_string())?
        .map_err(|e| format!("RSD handshake failed: {e:?}"))?;

    log_info(format!("RSD handshake complete ({} services)", handshake.services.len()));
    Ok((
        TunnelGuard::RemotePairing {
            _rp_client: rp_client,
            _adapter: handle,
        },
        handshake,
    ))
}

async fn open_coredevice_rsd(
    data_dir: &Path,
    cfg: &PersistedConfig,
) -> Result<(TunnelGuard, RsdHandshake), String> {
    let provider = load_legacy_provider(data_dir, cfg)?;
    let proxy = timeout(Duration::from_secs(10), CoreDeviceProxy::connect(&provider))
        .await
        .map_err(|_| "Timed out connecting CoreDeviceProxy".to_string())?
        .map_err(|e| format!("CoreDeviceProxy failed: {e:?}"))?;

    let rsd_port = proxy.tunnel_info().server_rsd_port;
    log_info(format!("CoreDeviceProxy connected (RSD port {rsd_port})"));

    let adapter = proxy
        .create_software_tunnel()
        .map_err(|e| format!("create_software_tunnel failed: {e:?}"))?;
    let mut handle = adapter.to_async_handle();

    let rsd_stream = timeout(Duration::from_secs(10), handle.connect(rsd_port))
        .await
        .map_err(|_| "Timed out connecting RSD port".to_string())?
        .map_err(|e| format!("RSD connect failed: {e:?}"))?;

    let handshake = timeout(Duration::from_secs(10), RsdHandshake::new(rsd_stream))
        .await
        .map_err(|_| "Timed out during RSD handshake".to_string())?
        .map_err(|e| format!("RSD handshake failed: {e:?}"))?;

    log_info(format!("RSD handshake complete ({} services)", handshake.services.len()));
    Ok((TunnelGuard::Legacy(handle), handshake))
}

async fn connect_location_client(
    data_dir: PathBuf,
    cfg: PersistedConfig,
    shared: Arc<Mutex<SharedState>>,
    lat: f64,
    lng: f64,
) -> Result<(TunnelGuard, RemoteServerClient<Box<dyn ReadWrite + 'static>>), String> {
    let use_rp = data_dir.join(RP_PAIRING_FILENAME).exists();

    if use_rp {
        update_status(
            &shared,
            "connecting",
            format!("Opening Remote Pairing tunnel ({}:{})...", cfg.device_ip, cfg.rp_port),
            Some(lat),
            Some(lng),
        );
        let (mut guard, mut handshake) = open_remote_pairing_rsd(&data_dir, &cfg).await?;

        if !handshake.services.contains_key(DTSERVICEHUB_SERVICE) {
            log_info(format!("{DTSERVICEHUB_SERVICE} not advertised yet; mounting Personalized DDI over RSD..."));
            update_status(
                &shared,
                "mounting_ddi",
                "Mounting Personalized Developer Disk Image...",
                Some(lat),
                Some(lng),
            );
            let ecid = query_ecid_rsd(guard.adapter_mut(), &handshake).await?;
            ensure_personalized_ddi_mounted_rsd(
                guard.adapter_mut(),
                &mut handshake,
                ecid,
                data_dir.clone(),
            )
            .await?;

            drop(guard);
            update_status(
                &shared,
                "connecting",
                "Reopening Remote Pairing tunnel...",
                Some(lat),
                Some(lng),
            );
            let reopened = open_remote_pairing_rsd(&data_dir, &cfg).await?;
            guard = reopened.0;
            handshake = reopened.1;
        }

        let dt_port = handshake
            .services
            .get(DTSERVICEHUB_SERVICE)
            .map(|s| s.port)
            .ok_or_else(|| {
                format!("{DTSERVICEHUB_SERVICE} not found in RSD services even after DDI mount")
            })?;

        let dt_stream = timeout(Duration::from_secs(10), guard.adapter_mut().connect(dt_port))
            .await
            .map_err(|_| "Timed out opening dtservicehub".to_string())?
            .map_err(|e| format!("dtservicehub connect failed: {e:?}"))?;
        let mut remote = RemoteServerClient::new(dt_stream);
        send_dtx_handshake(&mut remote).await;
        return Ok((guard, remote));
    }

    // Legacy Lockdown path (pre-iOS 26.4 only)
    update_status(
        &shared,
        "connecting",
        format!("Connecting to iOS at {}:{}...", cfg.device_ip, LOCKDOWN_PORT),
        Some(lat),
        Some(lng),
    );
    log_info(format!(
        "Using legacy Lockdown pairing at {}:{} (iOS 26.4+/27 requires Remote Pairing)",
        cfg.device_ip, LOCKDOWN_PORT
    ));

    let probe_addr = format!("{}:{}", cfg.device_ip, LOCKDOWN_PORT);
    match timeout(Duration::from_secs(5), TcpStream::connect(&probe_addr)).await {
        Ok(Ok(stream)) => drop(stream),
        Ok(Err(e)) => return Err(format!("Cannot connect to {probe_addr}: {e}")),
        Err(_) => return Err(format!("Timed out reaching {probe_addr}")),
    }

    let ecid = query_device_info(load_legacy_provider(&data_dir, &cfg)?)
        .await
        .map_err(|e| {
            if e.contains("BrokenPipe") {
                format!("{e} — iOS 26.4+/27 blocks Lockdown over VPN; import a Remote Pairing (.rppairing) file in Setup")
            } else {
                e
            }
        })?;

    update_status(
        &shared,
        "connecting",
        "Opening CoreDevice / RemoteXPC tunnel...",
        Some(lat),
        Some(lng),
    );
    let (mut guard, mut handshake) = open_coredevice_rsd(&data_dir, &cfg).await?;

    if !handshake.services.contains_key(DTSERVICEHUB_SERVICE) {
        log_info(format!("{DTSERVICEHUB_SERVICE} not advertised yet; mounting Personalized DDI..."));
        update_status(
            &shared,
            "mounting_ddi",
            "Mounting Personalized Developer Disk Image...",
            Some(lat),
            Some(lng),
        );

        let rsd_res = ensure_personalized_ddi_mounted_rsd(
            guard.adapter_mut(),
            &mut handshake,
            ecid,
            data_dir.clone(),
        )
        .await;

        if let Err(rsd_err) = rsd_res {
            log_info(format!("RSD DDI mount unavailable ({rsd_err}), trying Lockdown..."));
            ensure_personalized_ddi_mounted(
                load_legacy_provider(&data_dir, &cfg)?,
                ecid,
                data_dir.clone(),
            )
            .await?;
        }

        drop(guard);
        update_status(
            &shared,
            "connecting",
            "Reopening CoreDevice / RemoteXPC tunnel...",
            Some(lat),
            Some(lng),
        );
        let reopened = open_coredevice_rsd(&data_dir, &cfg).await?;
        guard = reopened.0;
        handshake = reopened.1;
    }

    let dt_port = handshake
        .services
        .get(DTSERVICEHUB_SERVICE)
        .map(|s| s.port)
        .ok_or_else(|| {
            format!("{DTSERVICEHUB_SERVICE} not found in RSD services even after DDI mount")
        })?;

    let dt_stream = timeout(Duration::from_secs(10), guard.adapter_mut().connect(dt_port))
        .await
        .map_err(|_| "Timed out opening dtservicehub".to_string())?
        .map_err(|e| format!("dtservicehub connect failed: {e:?}"))?;
    let mut remote = RemoteServerClient::new(dt_stream);
    send_dtx_handshake(&mut remote).await;

    Ok((guard, remote))
}

async fn send_dtx_handshake(remote: &mut RemoteServerClient<Box<dyn ReadWrite + 'static>>) {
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
}

async fn run_location_session(
    data_dir: PathBuf,
    cfg: PersistedConfig,
    shared: Arc<Mutex<SharedState>>,
    initial_target: (f64, f64),
    cmd_rx: &mut mpsc::UnboundedReceiver<EngineCmd>,
) -> SessionOutcome {
    let (mut cur_lat, mut cur_lng) = initial_target;

    let (_tunnel_guard, mut remote) = match connect_location_client(
        data_dir,
        cfg,
        shared.clone(),
        cur_lat,
        cur_lng,
    )
    .await
    {
        Ok(r) => r,
        Err(err) => {
            return SessionOutcome::Disconnected {
                err,
                latest_target: Some((cur_lat, cur_lng)),
            }
        }
    };

    let mut loc_sim = match timeout(
        Duration::from_secs(10),
        LocationSimulationClient::new(&mut remote),
    )
    .await
    {
        Ok(Ok(c)) => c,
        Ok(Err(e)) => {
            return SessionOutcome::Disconnected {
                err: format!("LocationSimulation open failed: {e:?}"),
                latest_target: Some((cur_lat, cur_lng)),
            }
        }
        Err(_) => {
            return SessionOutcome::Disconnected {
                err: "Timed out opening LocationSimulation channel".into(),
                latest_target: Some((cur_lat, cur_lng)),
            }
        }
    };

    match timeout(Duration::from_secs(8), loc_sim.set(cur_lat, cur_lng)).await {
        Ok(Ok(())) => {
            log_info(format!("Location locked at ({cur_lat:.6}, {cur_lng:.6})"));
            update_status(
                &shared,
                "locked",
                format!("Locked at {cur_lat:.5}, {cur_lng:.5}"),
                Some(cur_lat),
                Some(cur_lng),
            );
        }
        Ok(Err(e)) => {
            return SessionOutcome::Disconnected {
                err: format!("Failed setting location: {e:?}"),
                latest_target: Some((cur_lat, cur_lng)),
            }
        }
        Err(_) => {
            return SessionOutcome::Disconnected {
                err: "Timed out setting location".into(),
                latest_target: Some((cur_lat, cur_lng)),
            }
        }
    }

    let mut keepalive = interval(Duration::from_secs(45));
    keepalive.tick().await;

    loop {
        tokio::select! {
            _ = keepalive.tick() => {
                match timeout(Duration::from_secs(6), loc_sim.set(cur_lat, cur_lng)).await {
                    Ok(Ok(())) => {}
                    Ok(Err(e)) => return SessionOutcome::Disconnected {
                        err: format!("Keepalive failed: {e:?}"),
                        latest_target: Some((cur_lat, cur_lng)),
                    },
                    Err(_) => return SessionOutcome::Disconnected {
                        err: "Keepalive timed out".into(),
                        latest_target: Some((cur_lat, cur_lng)),
                    },
                }
            }
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(EngineCmd::Lock { lat, lng }) => {
                        cur_lat = lat;
                        cur_lng = lng;
                        match timeout(Duration::from_secs(6), loc_sim.set(lat, lng)).await {
                            Ok(Ok(())) => {
                                log_info(format!("Moved locked location to ({lat:.6}, {lng:.6})"));
                                update_status(
                                    &shared,
                                    "locked",
                                    format!("Locked at {lat:.5}, {lng:.5}"),
                                    Some(lat),
                                    Some(lng),
                                );
                            }
                            Ok(Err(e)) => return SessionOutcome::Disconnected {
                                err: format!("Move location failed: {e:?}"),
                                latest_target: Some((lat, lng)),
                            },
                            Err(_) => return SessionOutcome::Disconnected {
                                err: "Timed out updating location".into(),
                                latest_target: Some((lat, lng)),
                            },
                        }
                    }
                    Some(EngineCmd::Reset) => {
                        log_info("Clearing simulated location...");
                        let _ = timeout(Duration::from_secs(5), loc_sim.clear()).await;
                        return SessionOutcome::ResetRequested;
                    }
                    None => {
                        let _ = timeout(Duration::from_secs(2), loc_sim.clear()).await;
                        return SessionOutcome::ChannelClosed;
                    }
                }
            }
        }
    }
}

async fn one_shot_clear(data_dir: PathBuf, cfg: PersistedConfig) -> Result<(), String> {
    let (mut guard, handshake) = if data_dir.join(RP_PAIRING_FILENAME).exists() {
        open_remote_pairing_rsd(&data_dir, &cfg).await?
    } else {
        open_coredevice_rsd(&data_dir, &cfg).await?
    };

    let dt_port = handshake
        .services
        .get(DTSERVICEHUB_SERVICE)
        .map(|s| s.port)
        .ok_or_else(|| "dtservicehub not found".to_string())?;
    let dt_stream = timeout(Duration::from_secs(5), guard.adapter_mut().connect(dt_port))
        .await
        .map_err(|_| "timeout".to_string())?
        .map_err(|e| format!("{e:?}"))?;
    let mut remote = RemoteServerClient::new(dt_stream);
    send_dtx_handshake(&mut remote).await;
    let mut loc_sim = LocationSimulationClient::new(&mut remote)
        .await
        .map_err(|e| format!("{e:?}"))?;
    loc_sim.clear().await.map_err(|e| format!("{e:?}"))?;
    log_info("Cleared remote location simulation");
    Ok(())
}

fn load_config(data_dir: &Path) -> PersistedConfig {
    let path = data_dir.join(CONFIG_FILENAME);
    if let Ok(raw) = std::fs::read_to_string(path) {
        if let Ok(cfg) = serde_json::from_str::<PersistedConfig>(&raw) {
            return cfg;
        }
    }
    PersistedConfig::default()
}

fn save_config(data_dir: &Path, cfg: &PersistedConfig) -> Result<(), String> {
    let path = data_dir.join(CONFIG_FILENAME);
    let json = serde_json::to_string_pretty(cfg)
        .map_err(|e| format!("failed serializing config: {e}"))?;
    std::fs::write(path, json).map_err(|e| format!("failed writing config: {e}"))
}
