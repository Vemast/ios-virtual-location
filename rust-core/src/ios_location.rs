use std::net::{IpAddr, Ipv4Addr};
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
use crate::fsutil::write_private_file;
use crate::logger::log_info;
use crate::wg_loopback::{DEFAULT_WG_PORT, WgKeyBundle, WgReflectorHandle};

const LEGACY_PAIRING_FILENAME: &str = "pairing.mobiledevicepairing";
const RP_PAIRING_FILENAME: &str = "rp_pairing.plist";
const CONFIG_FILENAME: &str = "pinlock_config.json";
const LOCKDOWN_PORT: u16 = 62078;
const DEFAULT_RP_PORT: u16 = 49152;
const ON_DEVICE_PAIR_TIMEOUT_SECS: u64 = 12;
const DTSERVICEHUB_SERVICE: &str = "com.apple.instruments.dtservicehub";
/// Real pairing plists are a few KB; reject anything larger before parsing it.
pub const MAX_PAIRING_FILE_BYTES: usize = 1024 * 1024;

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
            use_internal_wg: false,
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
    /// The VPN client's own tunnel address (e.g. `10.7.0.2`), derived from `device_ip`.
    /// The app uses it to check that traffic to `device_ip` is routed through the PinLock tunnel.
    pub client_ip: String,
    pub use_internal_wg: bool,
    pub rp_port: u16,
    pub ddi_status: String,
    pub ddi_message: String,
    pub reconnect_attempt: u32,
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
    ddi_status: String,
    ddi_message: String,
    reconnect_attempt: u32,
}

enum EngineCmd {
    Lock { lat: f64, lng: f64 },
    Reset,
    Heartbeat,
}

enum TunnelGuard {
    Legacy(AdapterHandle),
    RemotePairing {
        _rp_client: Box<RemotePairingClient<RpPairingSocket<TcpStream>>>,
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

    let ddi_ready = has_cached_ddi(data_dir);
    let shared = Arc::new(Mutex::new(SharedState {
        state: "idle".to_string(),
        message: "Ready".to_string(),
        locked_lat: None,
        locked_lng: None,
        wg_running: false,
        wg_port: DEFAULT_WG_PORT,
        config: config.clone(),
        ddi_status: if ddi_ready {
            "ready".to_string()
        } else {
            "not_downloaded".to_string()
        },
        ddi_message: if ddi_ready {
            "Cached on device (~70 MB)".to_string()
        } else {
            "Not downloaded yet (~70 MB)".to_string()
        },
        reconnect_attempt: 0,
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
            let _ = start_wg_inner(
                keys_clone.clone(),
                wg_clone.clone(),
                shared_clone.clone(),
                &config.device_ip,
            )
            .await;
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
        if bytes.len() > MAX_PAIRING_FILE_BYTES {
            return Err(format!("pairing file too large ({} bytes)", bytes.len()));
        }

        if RpPairingFile::from_bytes(bytes).is_ok() {
            write_private_file(&self.rp_pairing_path(), bytes)
                .map_err(|e| format!("failed saving Remote Pairing file: {e}"))?;
            log_info("Saved and validated Remote Pairing (.rppairing) file");
            return Ok(());
        }

        if PairingFile::from_bytes(bytes).is_ok() {
            write_private_file(&self.legacy_pairing_path(), bytes)
                .map_err(|e| format!("failed saving legacy Lockdown pairing file: {e}"))?;
            log_info("Saved legacy Lockdown pairing file (iOS 26.4+/27 requires Remote Pairing)");
            return Ok(());
        }

        Err("file is neither a Remote Pairing (.rppairing) nor Lockdown pairing plist".to_string())
    }

    pub fn get_wg_config(&self) -> String {
        let (port, device_ip) = self
            .shared
            .lock()
            .map(|s| (s.wg_port, s.config.device_ip.clone()))
            .unwrap_or_else(|_| (DEFAULT_WG_PORT, "10.7.0.1".to_string()));
        self.wg_keys.render_client_conf_for(port, &device_ip)
    }

    pub fn get_clash_mi_config(&self) -> String {
        let device_ip = self
            .shared
            .lock()
            .map(|s| s.config.device_ip.clone())
            .unwrap_or_else(|_| "10.7.0.1".to_string());
        crate::wg_loopback::render_clash_mi_loopback_yaml(&device_ip)
    }

    pub fn set_config(&self, device_ip: &str, use_internal_wg: bool) -> Result<(), String> {
        let trimmed = validate_tunnel_ipv4(device_ip)?;

        let mut updated = current_config(&self.shared);
        let ip_changed = updated.device_ip != trimmed;
        updated.device_ip = trimmed.clone();
        updated.use_internal_wg = use_internal_wg;
        save_config(&self.data_dir, &updated)?;

        if let Ok(mut guard) = self.shared.lock() {
            guard.config = updated;
        }

        let keys = self.wg_keys.clone();
        let wg_handle = self.wg_handle.clone();
        let shared = self.shared.clone();
        let new_ip = trimmed.clone();
        self.rt.spawn(async move {
            if use_internal_wg {
                if ip_changed {
                    stop_wg_inner(wg_handle.clone(), shared.clone()).await;
                }
                if let Err(e) = start_wg_inner(keys, wg_handle, shared, &new_ip).await {
                    log_info(format!("WireGuard start error: {e}"));
                }
            } else {
                stop_wg_inner(wg_handle, shared).await;
            }
        });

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
        if let Ok(guard) = self.shared.lock() {
            if guard.state == "pairing" {
                return Ok(());
            }
            if guard.state != "idle" && guard.state != "error" {
                return Err("Reset your active location lock before running on-device pairing.".to_string());
            }
        }

        let data_dir = self.data_dir.clone();
        let wg_keys = self.wg_keys.clone();
        let wg_handle = self.wg_handle.clone();
        let shared = self.shared.clone();

        update_status(
            &shared,
            "pairing",
            "Starting on-device Remote Pairing...",
            None,
            None,
        );

        self.rt.spawn(async move {
            let cfg = current_config(&shared);
            if cfg.use_internal_wg {
                let _ =
                    start_wg_inner(wg_keys, wg_handle, shared.clone(), &cfg.device_ip).await;
            }
            update_status(
                &shared,
                "pairing",
                format!(
                    "Pairing on {}:{} (waiting up to {ON_DEVICE_PAIR_TIMEOUT_SECS}s)...",
                    cfg.device_ip, cfg.rp_port
                ),
                None,
                None,
            );

            match pair_remote_on_device(data_dir.clone(), cfg).await {
                Ok(()) => {
                    update_status(&shared, "idle", "Remote Pairing saved and ready!", None, None);
                }
                Err(e) => {
                    log_info(format!("On-device Remote Pairing failed: {e}"));
                    let target_state = if data_dir.join(RP_PAIRING_FILENAME).exists() {
                        "idle"
                    } else {
                        "error"
                    };
                    update_status(
                        &shared,
                        target_state,
                        format!("On-device pairing failed: {e}"),
                        None,
                        None,
                    );
                }
            }
        });
        Ok(())
    }

    pub fn start_wg(&self) -> Result<(), String> {
        let keys = self.wg_keys.clone();
        let wg_handle = self.wg_handle.clone();
        let shared = self.shared.clone();
        let device_ip = current_config(&shared).device_ip;
        self.rt.spawn(async move {
            if let Err(e) = start_wg_inner(keys, wg_handle, shared, &device_ip).await {
                log_info(format!("WireGuard start error: {e}"));
            }
        });
        Ok(())
    }

    pub fn stop_wg(&self) -> Result<(), String> {
        let wg_handle = self.wg_handle.clone();
        let shared = self.shared.clone();
        self.rt.spawn(async move {
            stop_wg_inner(wg_handle, shared).await;
        });
        Ok(())
    }

    pub fn lock_location(&self, lat: f64, lng: f64) -> Result<(), String> {
        let (clean_lat, clean_lng) = validate_coordinates(lat, lng)?;
        if !self.has_pairing_file() {
            return Err("pairing file not imported yet".to_string());
        }
        self.cmd_tx
            .send(EngineCmd::Lock {
                lat: clean_lat,
                lng: clean_lng,
            })
            .map_err(|_| "engine supervisor stopped".to_string())
    }

    pub fn reset_location(&self) -> Result<(), String> {
        update_status(
            &self.shared,
            "resetting",
            "Clearing simulated location...",
            None,
            None,
        );
        self.cmd_tx
            .send(EngineCmd::Reset)
            .map_err(|_| "engine supervisor stopped".to_string())
    }

    pub fn reset_location_with_anchor(&self, _anchor: Option<(f64, f64)>) -> Result<(), String> {
        self.reset_location()
    }

    pub fn nudge_reconnect(&self) -> Result<(), String> {
        let wg_handle = self.wg_handle.clone();
        self.rt.spawn(async move {
            nudge_wg_handle(&wg_handle).await;
        });
        self.cmd_tx
            .send(EngineCmd::Heartbeat)
            .map_err(|_| "engine supervisor stopped".to_string())
    }

    pub fn download_ddi(&self) -> Result<(), String> {
        let dir = self.data_dir.clone();
        let shared = self.shared.clone();

        if has_cached_ddi(&dir) {
            set_ddi_status(&shared, "ready", "Cached on device (~70 MB)");
            return Ok(());
        }

        if let Ok(guard) = shared.lock() {
            if guard.ddi_status == "downloading" {
                return Ok(());
            }
        }

        set_ddi_status(
            &shared,
            "downloading",
            "Downloading Developer Disk Image (~70 MB)...",
        );
        self.rt.spawn(async move {
            match download_ddi_if_needed(dir).await {
                Ok(()) => {
                    set_ddi_status(&shared, "ready", "Cached on device (~70 MB)");
                }
                Err(e) => {
                    log_info(format!("DDI download error: {e}"));
                    set_ddi_status(&shared, "error", format!("Download failed: {e}"));
                }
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
                ddi_status: "not_downloaded".into(),
                ddi_message: "Not downloaded yet".into(),
                reconnect_attempt: 0,
            });

        let has_ddi = self.has_cached_ddi();
        let (ddi_status, ddi_message) = if has_ddi && snap.ddi_status != "ready" {
            ("ready".to_string(), "Cached on device (~70 MB)".to_string())
        } else {
            (snap.ddi_status, snap.ddi_message)
        };

        let out = EngineStatus {
            state: snap.state,
            message: snap.message,
            locked_lat: snap.locked_lat,
            locked_lng: snap.locked_lng,
            wg_running: snap.wg_running,
            wg_port: snap.wg_port,
            has_pairing_file: self.has_pairing_file(),
            pairing_mode: self.pairing_mode().to_string(),
            has_cached_ddi: has_ddi,
            client_ip: tunnel_client_ip(&snap.config.device_ip),
            device_ip: snap.config.device_ip,
            use_internal_wg: snap.config.use_internal_wg,
            rp_port: snap.config.rp_port,
            ddi_status,
            ddi_message,
            reconnect_attempt: snap.reconnect_attempt,
        };
        serde_json::to_string(&out).unwrap_or_else(|_| "{}".to_string())
    }
}

async fn pair_remote_on_device(data_dir: PathBuf, cfg: PersistedConfig) -> Result<(), String> {
    pair_remote_with_timeout(
        data_dir,
        cfg,
        Duration::from_secs(ON_DEVICE_PAIR_TIMEOUT_SECS),
    )
    .await
}

async fn pair_remote_with_timeout(
    data_dir: PathBuf,
    cfg: PersistedConfig,
    pair_timeout: Duration,
) -> Result<(), String> {
    let addr = format!("{}:{}", cfg.device_ip, cfg.rp_port);
    log_info(format!("Connecting to remotepairingd at {addr}..."));
    let stream = timeout(Duration::from_secs(6), TcpStream::connect(&addr))
        .await
        .map_err(|_| format!("Timed out connecting to {addr} (ensure Clash Mi or WireGuard is ON)"))?
        .map_err(|e| format!("Cannot connect to {addr}: {e}"))?;
    let _ = stream.set_nodelay(true);

    let mut client = RemotePairingClient::new(RpPairingSocket::new(stream), "PinLock");
    let mut rp_file = RpPairingFile::generate("PinLock");

    match timeout(
        pair_timeout,
        client.pair(&mut rp_file, || async { "000000".to_string() }),
    )
    .await
    {
        Ok(Ok(())) => {}
        Ok(Err(e)) => {
            return Err(format!(
                "iOS rejected on-device pairing ({e:?}). On iOS 26/27, use 1-click USB PinLock-Setup on your computer instead."
            ));
        }
        Err(_) => {
            return Err(format!(
                "Timed out after {}s with no iOS prompt — iOS 26/27 usually blocks self-pairing over loopback. Use 1-click USB PinLock-Setup on your computer instead.",
                ON_DEVICE_PAIR_TIMEOUT_SECS
            ));
        }
    }

    write_private_file(&data_dir.join(RP_PAIRING_FILENAME), &rp_file.to_bytes())
        .map_err(|e| format!("failed saving rp_pairing.plist: {e}"))?;

    log_info("On-device Remote Pairing completed and saved!");
    Ok(())
}

async fn nudge_wg_handle(wg_handle: &Arc<AsyncMutex<Option<WgReflectorHandle>>>) {
    let guard = wg_handle.lock().await;
    if let Some(handle) = guard.as_ref() {
        handle.nudge();
    }
}

async fn start_wg_inner(
    keys: WgKeyBundle,
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    shared: Arc<Mutex<SharedState>>,
    device_ip: &str,
) -> Result<(), String> {
    let mut guard = wg_handle.lock().await;
    if let Some(existing) = guard.as_ref() {
        let desired_ip = crate::wg_loopback::derive_tunnel_pair(device_ip).1;
        if existing.device_ip == desired_ip {
            existing.nudge();
            return Ok(());
        }
        if let Some(old) = guard.take() {
            old.stop().await;
        }
    }
    let handle = match WgReflectorHandle::start_for(keys.clone(), DEFAULT_WG_PORT, device_ip).await {
        Ok(h) => h,
        Err(e) => {
            log_info(format!("Primary port {DEFAULT_WG_PORT} busy ({e}), trying fallback"));
            WgReflectorHandle::start_for(keys, 0, device_ip).await?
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

fn update_status_with_attempt(
    shared: &Arc<Mutex<SharedState>>,
    state: &str,
    message: impl Into<String>,
    lat: Option<f64>,
    lng: Option<f64>,
    reconnect_attempt: u32,
) {
    if let Ok(mut s) = shared.lock() {
        s.state = state.to_string();
        s.message = message.into();
        s.locked_lat = lat;
        s.locked_lng = lng;
        s.reconnect_attempt = reconnect_attempt;
    }
}

fn update_status(
    shared: &Arc<Mutex<SharedState>>,
    state: &str,
    message: impl Into<String>,
    lat: Option<f64>,
    lng: Option<f64>,
) {
    update_status_with_attempt(shared, state, message, lat, lng, 0);
}

fn set_ddi_status(
    shared: &Arc<Mutex<SharedState>>,
    ddi_status: &str,
    ddi_message: impl Into<String>,
) {
    if let Ok(mut s) = shared.lock() {
        s.ddi_status = ddi_status.to_string();
        s.ddi_message = ddi_message.into();
    }
}

pub fn reconnect_backoff_secs(attempt: u32) -> u64 {
    match attempt {
        0 | 1 => 1,
        2 => 2,
        _ => 3,
    }
}

pub fn validate_coordinates(lat: f64, lng: f64) -> Result<(f64, f64), String> {
    if !lat.is_finite()
        || !lng.is_finite()
        || !(-90.0..=90.0).contains(&lat)
        || !(-180.0..=180.0).contains(&lng)
    {
        return Err("invalid GPS coordinates".to_string());
    }
    let clean_lat = if lat == 0.0 { 0.0 } else { lat };
    let clean_lng = if lng == 0.0 { 0.0 } else { lng };
    Ok((clean_lat, clean_lng))
}

pub fn validate_tunnel_ipv4(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    let ip: Ipv4Addr = trimmed
        .parse()
        .map_err(|_| format!("invalid IPv4 address '{trimmed}' (use e.g. 10.7.0.1 or 198.19.0.1)"))?;
    if ip.is_unspecified()
        || ip.is_loopback()
        || ip.is_broadcast()
        || ip.is_multicast()
        || ip.is_documentation()
    {
        return Err(format!(
            "reserved IPv4 address '{trimmed}' cannot be used as tunnel device IP"
        ));
    }
    let octets = ip.octets();
    if octets[3] == 0 || octets[3] == 255 {
        return Err(format!(
            "network/broadcast address '{trimmed}' cannot be used as tunnel device IP"
        ));
    }
    Ok(ip.to_string())
}

pub fn haversine_km(lat1: f64, lng1: f64, lat2: f64, lng2: f64) -> f64 {
    const EARTH_RADIUS_KM: f64 = 6371.0;
    let d_lat = (lat2 - lat1).to_radians();
    let d_lng = (lng2 - lng1).to_radians();
    let a = (d_lat / 2.0).sin().powi(2)
        + lat1.to_radians().cos() * lat2.to_radians().cos() * (d_lng / 2.0).sin().powi(2);
    let c = 2.0 * a.sqrt().min(1.0).asin();
    EARTH_RADIUS_KM * c
}

fn current_config(shared: &Arc<Mutex<SharedState>>) -> PersistedConfig {
    shared
        .lock()
        .map(|s| s.config.clone())
        .unwrap_or_default()
}

async fn perform_one_shot_reset(
    data_dir: PathBuf,
    cfg: PersistedConfig,
    wg_keys: WgKeyBundle,
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    shared: Arc<Mutex<SharedState>>,
) {
    update_status(&shared, "resetting", "Clearing simulated location...", None, None);
    let res = timeout(
        Duration::from_secs(15),
        one_shot_clear(data_dir, cfg, wg_keys, wg_handle, shared.clone()),
    )
    .await;

    match res {
        Ok(Ok(())) => {
            update_status(&shared, "idle", "Location reset to real GPS", None, None);
        }
        Ok(Err(e)) => {
            log_info(format!("One-shot clear failed: {e}"));
            let msg = if e.to_lowercase().contains("refused") || e.contains("os error 61") {
                "Stopped PinLock — on cellular-only, flip Airplane Mode ON for 3s and tap Force Reset GPS in Settings, then turn Airplane Mode OFF"
            } else {
                "Stopped PinLock — if GPS looks stuck, turn Clash Mi (or WireGuard) ON and tap Force Reset GPS in Settings"
            };
            update_status(&shared, "idle", msg, None, None);
        }
        Err(_) => {
            log_info("One-shot clear timed out after 15s");
            update_status(
                &shared,
                "idle",
                "Stopped PinLock — if GPS looks stuck, turn Clash Mi (or WireGuard) ON and tap Force Reset GPS in Settings",
                None,
                None,
            );
        }
    }
}

async fn supervisor_loop(
    data_dir: PathBuf,
    wg_keys: WgKeyBundle,
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    shared: Arc<Mutex<SharedState>>,
    mut cmd_rx: mpsc::UnboundedReceiver<EngineCmd>,
) {
    let mut target: Option<(f64, f64)> = None;
    let mut consecutive_failures: u32 = 0;

    loop {
        if target.is_none() {
            consecutive_failures = 0;
            match cmd_rx.recv().await {
                Some(EngineCmd::Lock { lat, lng }) => {
                    target = Some((lat, lng));
                }
                Some(EngineCmd::Reset) => {
                    let cfg = current_config(&shared);
                    perform_one_shot_reset(
                        data_dir.clone(),
                        cfg,
                        wg_keys.clone(),
                        wg_handle.clone(),
                        shared.clone(),
                    )
                    .await;
                }
                Some(EngineCmd::Heartbeat) => {
                    // Nothing locked; ignore keepalive nudge while idle.
                }
                None => break,
            }
            continue;
        }

        while let Ok(cmd) = cmd_rx.try_recv() {
            match cmd {
                EngineCmd::Lock { lat, lng } => target = Some((lat, lng)),
                EngineCmd::Reset => {
                    target = None;
                }
                EngineCmd::Heartbeat => {}
            }
        }

        let Some((lat, lng)) = target else {
            consecutive_failures = 0;
            let cfg = current_config(&shared);
            perform_one_shot_reset(
                data_dir.clone(),
                cfg,
                wg_keys.clone(),
                wg_handle.clone(),
                shared.clone(),
            )
            .await;
            continue;
        };

        let cfg = current_config(&shared);
        if cfg.use_internal_wg {
            let state_name = if consecutive_failures > 0 {
                "reconnecting"
            } else {
                "starting_vpn"
            };
            update_status_with_attempt(
                &shared,
                state_name,
                if consecutive_failures > 0 {
                    format!("Reconnecting tunnel (attempt {consecutive_failures})...")
                } else {
                    "Starting local WireGuard listener...".to_string()
                },
                Some(lat),
                Some(lng),
                consecutive_failures,
            );
            if let Err(e) =
                start_wg_inner(wg_keys.clone(), wg_handle.clone(), shared.clone(), &cfg.device_ip)
                    .await
            {
                log_info(format!("WireGuard error: {e}"));
                consecutive_failures = consecutive_failures.saturating_add(1);
                let delay = reconnect_backoff_secs(consecutive_failures);
                if consecutive_failures <= 3 {
                    update_status_with_attempt(
                        &shared,
                        "reconnecting",
                        format!("Reconnecting tunnel (attempt {consecutive_failures})..."),
                        Some(lat),
                        Some(lng),
                        consecutive_failures,
                    );
                } else {
                    update_status_with_attempt(
                        &shared,
                        "error",
                        format!("WireGuard error: {e}"),
                        Some(lat),
                        Some(lng),
                        consecutive_failures,
                    );
                }
                target = wait_or_cancel(Duration::from_secs(delay), &mut cmd_rx, target).await;
                if target.is_none() {
                    consecutive_failures = 0;
                    perform_one_shot_reset(
                        data_dir.clone(),
                        cfg,
                        wg_keys.clone(),
                        wg_handle.clone(),
                        shared.clone(),
                    )
                    .await;
                }
                continue;
            }
            nudge_wg_handle(&wg_handle).await;
        }

        match run_location_session(
            data_dir.clone(),
            cfg.clone(),
            shared.clone(),
            (lat, lng),
            consecutive_failures,
            &mut cmd_rx,
        )
        .await
        {
            SessionOutcome::ResetRequested { cleared } => {
                target = None;
                consecutive_failures = 0;
                if cleared {
                    update_status(&shared, "idle", "Location reset to real GPS", None, None);
                } else {
                    perform_one_shot_reset(
                        data_dir.clone(),
                        cfg,
                        wg_keys.clone(),
                        wg_handle.clone(),
                        shared.clone(),
                    )
                    .await;
                }
            }
            SessionOutcome::ChannelClosed => break,
            SessionOutcome::Disconnected {
                err,
                latest_target,
                was_locked,
            } => {
                target = latest_target;
                log_info(format!("Session disconnected: {err}"));
                if target.is_some() {
                    consecutive_failures = if was_locked {
                        1
                    } else {
                        consecutive_failures.saturating_add(1)
                    };
                    let delay = reconnect_backoff_secs(consecutive_failures);

                    if consecutive_failures <= 3 {
                        update_status_with_attempt(
                            &shared,
                            "reconnecting",
                            format!("Reconnecting tunnel (attempt {consecutive_failures})..."),
                            target.map(|t| t.0),
                            target.map(|t| t.1),
                            consecutive_failures,
                        );
                    } else {
                        let hint = if err.to_lowercase().contains("refused")
                            || err.contains("os error 61")
                        {
                            format!(
                                "{err} — on cellular-only, flip Airplane Mode ON for 3s, tap Retry/Reset, then turn Airplane Mode OFF (with Clash Mi ON)"
                            )
                        } else if err.contains("Timed out") || err.contains(&cfg.device_ip) {
                            if cfg.use_internal_wg {
                                format!("{err} — ensure WireGuard is ON and connected to standard Wi-Fi (or switch to Clash Mi)")
                            } else {
                                format!("{err} — ensure Clash Mi (or your loopback VPN) is ON")
                            }
                        } else {
                            err
                        };
                        update_status_with_attempt(
                            &shared,
                            "error",
                            hint,
                            target.map(|t| t.0),
                            target.map(|t| t.1),
                            consecutive_failures,
                        );
                    }
                    target = wait_or_cancel(Duration::from_secs(delay), &mut cmd_rx, target).await;
                    if target.is_none() {
                        consecutive_failures = 0;
                        perform_one_shot_reset(
                            data_dir.clone(),
                            cfg,
                            wg_keys.clone(),
                            wg_handle.clone(),
                            shared.clone(),
                        )
                        .await;
                    }
                }
            }
        }
    }
}

enum SessionOutcome {
    ResetRequested { cleared: bool },
    Disconnected {
        err: String,
        latest_target: Option<(f64, f64)>,
        was_locked: bool,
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
            _ = &mut sleep => {
                return target;
            }
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(EngineCmd::Lock { lat, lng }) => {
                        target = Some((lat, lng));
                    }
                    Some(EngineCmd::Heartbeat) => {
                        // Cut backoff short on network change or foreground return.
                        return target;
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
        .map_err(|_| format!("Timed out connecting to {rp_addr} (check Clash Mi / WireGuard + rp_port)"))?
        .map_err(|e| format!("Cannot connect to {rp_addr}: {e}"))?;
    let _ = rp_stream.set_nodelay(true);

    let mut rp_client = RemotePairingClient::new(RpPairingSocket::new(rp_stream), "PinLock");

    timeout(Duration::from_secs(8), rp_client.attempt_pair_verify())
        .await
        .map_err(|_| "Timed out during attemptPairVerify".to_string())?
        .map_err(|e| format!("attemptPairVerify failed: {e:?}"))?;

    timeout(Duration::from_secs(8), rp_client.validate_pairing(&mut rp_file))
        .await
        .map_err(|_| "Timed out validating Remote Pairing".to_string())?
        .map_err(|e| format!("Remote Pairing validate failed (re-pair via PinLock-Setup): {e:?}"))?;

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
    let _ = tunnel_stream.set_nodelay(true);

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
            _rp_client: Box::new(rp_client),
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
    attempt: u32,
) -> Result<(TunnelGuard, RemoteServerClient<Box<dyn ReadWrite + 'static>>), String> {
    let use_rp = data_dir.join(RP_PAIRING_FILENAME).exists();
    let connecting_state = if attempt > 0 { "reconnecting" } else { "connecting" };

    if use_rp {
        update_status_with_attempt(
            &shared,
            connecting_state,
            if attempt > 0 {
                format!("Reconnecting tunnel (attempt {attempt})...")
            } else {
                format!("Opening Remote Pairing tunnel ({}:{})...", cfg.device_ip, cfg.rp_port)
            },
            Some(lat),
            Some(lng),
            attempt,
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
            if has_cached_ddi(&data_dir) {
                set_ddi_status(&shared, "ready", "Cached on device (~70 MB)");
            }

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
    attempt: u32,
    cmd_rx: &mut mpsc::UnboundedReceiver<EngineCmd>,
) -> SessionOutcome {
    let (mut cur_lat, mut cur_lng) = initial_target;

    let connect_fut = connect_location_client(
        data_dir,
        cfg,
        shared.clone(),
        cur_lat,
        cur_lng,
        attempt,
    );
    tokio::pin!(connect_fut);

    let (_tunnel_guard, mut remote) = loop {
        tokio::select! {
            res = &mut connect_fut => {
                match res {
                    Ok(r) => break r,
                    Err(err) => {
                        return SessionOutcome::Disconnected {
                            err,
                            latest_target: Some((cur_lat, cur_lng)),
                            was_locked: false,
                        };
                    }
                }
            }
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(EngineCmd::Lock { lat, lng }) => {
                        cur_lat = lat;
                        cur_lng = lng;
                    }
                    Some(EngineCmd::Reset) => {
                        return SessionOutcome::ResetRequested { cleared: false };
                    }
                    Some(EngineCmd::Heartbeat) => {}
                    None => {
                        return SessionOutcome::ChannelClosed;
                    }
                }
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
                was_locked: false,
            }
        }
        Err(_) => {
            return SessionOutcome::Disconnected {
                err: "Timed out opening LocationSimulation channel".into(),
                latest_target: Some((cur_lat, cur_lng)),
                was_locked: false,
            }
        }
    };

    match timeout(Duration::from_secs(8), loc_sim.set(cur_lat, cur_lng)).await {
        Ok(Ok(())) => {
            log_info(format!("Location locked at (~{cur_lat:.3}, ~{cur_lng:.3})"));
            update_status_with_attempt(
                &shared,
                "locked",
                format!("Locked at {cur_lat:.5}, {cur_lng:.5}"),
                Some(cur_lat),
                Some(cur_lng),
                0,
            );
        }
        Ok(Err(e)) => {
            return SessionOutcome::Disconnected {
                err: format!("Failed setting location: {e:?}"),
                latest_target: Some((cur_lat, cur_lng)),
                was_locked: false,
            }
        }
        Err(_) => {
            return SessionOutcome::Disconnected {
                err: "Timed out setting location".into(),
                latest_target: Some((cur_lat, cur_lng)),
                was_locked: false,
            }
        }
    }

    let mut keepalive = interval(Duration::from_secs(10));
    keepalive.tick().await;

    loop {
        tokio::select! {
            _ = keepalive.tick() => {
                match timeout(Duration::from_secs(5), loc_sim.set(cur_lat, cur_lng)).await {
                    Ok(Ok(())) => {}
                    Ok(Err(e)) => return SessionOutcome::Disconnected {
                        err: format!("Keepalive failed: {e:?}"),
                        latest_target: Some((cur_lat, cur_lng)),
                        was_locked: true,
                    },
                    Err(_) => return SessionOutcome::Disconnected {
                        err: "Keepalive timed out".into(),
                        latest_target: Some((cur_lat, cur_lng)),
                        was_locked: true,
                    },
                }
            }
            cmd = cmd_rx.recv() => {
                match cmd {
                    Some(EngineCmd::Heartbeat) => {
                        match timeout(Duration::from_secs(4), loc_sim.set(cur_lat, cur_lng)).await {
                            Ok(Ok(())) => {
                                update_status_with_attempt(
                                    &shared,
                                    "locked",
                                    format!("Locked at {cur_lat:.5}, {cur_lng:.5}"),
                                    Some(cur_lat),
                                    Some(cur_lng),
                                    0,
                                );
                            }
                            Ok(Err(e)) => return SessionOutcome::Disconnected {
                                err: format!("Tunnel health check failed: {e:?}"),
                                latest_target: Some((cur_lat, cur_lng)),
                                was_locked: true,
                            },
                            Err(_) => return SessionOutcome::Disconnected {
                                err: "Tunnel health check timed out".into(),
                                latest_target: Some((cur_lat, cur_lng)),
                                was_locked: true,
                            },
                        }
                    }
                    Some(EngineCmd::Lock { lat, lng }) => {
                        cur_lat = lat;
                        cur_lng = lng;
                        match timeout(Duration::from_secs(6), loc_sim.set(lat, lng)).await {
                            Ok(Ok(())) => {
                                log_info(format!("Moved locked location to (~{lat:.3}, ~{lng:.3})"));
                                update_status_with_attempt(
                                    &shared,
                                    "locked",
                                    format!("Locked at {lat:.5}, {lng:.5}"),
                                    Some(lat),
                                    Some(lng),
                                    0,
                                );
                            }
                            Ok(Err(e)) => return SessionOutcome::Disconnected {
                                err: format!("Move location failed: {e:?}"),
                                latest_target: Some((lat, lng)),
                                was_locked: true,
                            },
                            Err(_) => return SessionOutcome::Disconnected {
                                err: "Timed out updating location".into(),
                                latest_target: Some((lat, lng)),
                                was_locked: true,
                            },
                        }
                    }
                    Some(EngineCmd::Reset) => {
                        update_status(&shared, "resetting", "Clearing simulated location...", None, None);
                        let cleared = match clear_location_cleanly(&mut loc_sim).await {
                            Ok(()) => true,
                            Err(e) => {
                                log_info(format!("Active clear failed ({e}); will retry via one-shot reset"));
                                false
                            }
                        };
                        drop(remote);
                        return SessionOutcome::ResetRequested { cleared };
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

async fn clear_location_cleanly<R: ReadWrite>(
    loc_sim: &mut LocationSimulationClient<'_, R>,
) -> Result<(), String> {
    log_info("Clearing simulated location...");

    timeout(Duration::from_secs(5), loc_sim.clear())
        .await
        .map_err(|_| "Timed out clearing simulated location".to_string())?
        .map_err(|e| format!("Failed clearing simulated location: {e:?}"))?;

    // Allow CoreLocation/dtservicehub to flush, then send an idempotent confirmation clear before closing.
    tokio::time::sleep(Duration::from_millis(300)).await;
    let _ = timeout(Duration::from_secs(3), loc_sim.clear()).await;
    tokio::time::sleep(Duration::from_millis(150)).await;
    Ok(())
}

async fn one_shot_clear(
    data_dir: PathBuf,
    cfg: PersistedConfig,
    wg_keys: WgKeyBundle,
    wg_handle: Arc<AsyncMutex<Option<WgReflectorHandle>>>,
    shared: Arc<Mutex<SharedState>>,
) -> Result<(), String> {
    if cfg.use_internal_wg {
        let _ = start_wg_inner(wg_keys, wg_handle.clone(), shared, &cfg.device_ip).await;
        nudge_wg_handle(&wg_handle).await;
    }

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
    clear_location_cleanly(&mut loc_sim).await?;
    drop(remote);
    drop(guard);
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
    write_private_file(&path, json.as_bytes()).map_err(|e| format!("failed writing config: {e}"))
}

/// The VPN client's tunnel address for `device_ip`, matching the generated Clash Mi and WireGuard configs.
fn tunnel_client_ip(device_ip: &str) -> String {
    std::net::Ipv4Addr::from(crate::wg_loopback::derive_tunnel_pair(device_ip).0).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tunnel_client_ip_matches_generated_vpn_configs() {
        for (device_ip, expected) in [
            ("10.7.0.1", "10.7.0.2"),
            ("198.19.0.1", "198.19.0.2"),
            ("10.20.30.40", "10.20.30.41"),
            ("not an ip", "10.7.0.2"),
        ] {
            let client = tunnel_client_ip(device_ip);
            assert_eq!(client, expected, "device_ip {device_ip}");
            let yaml = crate::wg_loopback::render_clash_mi_loopback_yaml(device_ip);
            assert!(yaml.contains(&format!("    - {client}/30\n")), "Clash Mi YAML for {device_ip}");
        }
    }

    #[test]
    fn reconnect_backoff_progression() {
        assert_eq!(reconnect_backoff_secs(0), 1);
        assert_eq!(reconnect_backoff_secs(1), 1);
        assert_eq!(reconnect_backoff_secs(2), 2);
        assert_eq!(reconnect_backoff_secs(3), 3);
        assert_eq!(reconnect_backoff_secs(10), 3);
    }

    #[test]
    fn validate_coordinates_worldwide_and_bounds() {
        assert_eq!(validate_coordinates(0.0, 0.0), Ok((0.0, 0.0)));
        let (nlat, nlng) = validate_coordinates(-0.0, -0.0).unwrap();
        assert!(!nlat.is_sign_negative() && !nlng.is_sign_negative());
        assert_eq!(validate_coordinates(90.0, 0.0), Ok((90.0, 0.0)));
        assert_eq!(validate_coordinates(-90.0, 180.0), Ok((-90.0, 180.0)));
        assert_eq!(validate_coordinates(0.0, -180.0), Ok((0.0, -180.0)));
        assert_eq!(validate_coordinates(-33.8688, 151.2093), Ok((-33.8688, 151.2093)));
        assert_eq!(validate_coordinates(-54.8019, -68.3030), Ok((-54.8019, -68.3030)));

        assert!(validate_coordinates(f64::NAN, 0.0).is_err());
        assert!(validate_coordinates(0.0, f64::INFINITY).is_err());
        assert!(validate_coordinates(90.0001, 0.0).is_err());
        assert!(validate_coordinates(-90.0001, 0.0).is_err());
        assert!(validate_coordinates(0.0, 180.0001).is_err());
        assert!(validate_coordinates(0.0, -180.0001).is_err());
    }

    #[test]
    fn haversine_worldwide_geodesics() {
        // Same point = 0 km
        assert!(haversine_km(-33.8688, 151.2093, -33.8688, 151.2093) < 0.001);

        // Antimeridian (+/-180 deg) crossing near equator (~2.22 km)
        let dateline_km = haversine_km(0.0, 179.99, 0.0, -179.99);
        assert!((2.0..=2.5).contains(&dateline_km), "dateline_km={dateline_km}");

        // Pole to pole (~20,015 km)
        let poles_km = haversine_km(90.0, 0.0, -90.0, 0.0);
        assert!((20_000.0..=20_030.0).contains(&poles_km), "poles_km={poles_km}");

        // Equator antipodes (~20,015 km)
        let antipodes_km = haversine_km(0.0, 0.0, 0.0, 180.0);
        assert!((20_000.0..=20_030.0).contains(&antipodes_km), "antipodes_km={antipodes_km}");

        // Cross-hemisphere distance (London to Sydney ~16,994 km)
        let cross_km = haversine_km(51.5072, -0.1276, -33.8688, 151.2093);
        assert!((16_900.0..=17_100.0).contains(&cross_km), "cross_km={cross_km}");
    }

    #[test]
    fn engine_status_json_contains_offline_and_reconnect_fields() {
        let status = EngineStatus {
            state: "reconnecting".to_string(),
            message: "Reconnecting tunnel (attempt 2)...".to_string(),
            locked_lat: Some(51.507351),
            locked_lng: Some(-0.127758),
            wg_running: true,
            wg_port: 51820,
            has_pairing_file: true,
            pairing_mode: "remote_pairing".to_string(),
            has_cached_ddi: true,
            device_ip: "10.7.0.1".to_string(),
            client_ip: tunnel_client_ip("10.7.0.1"),
            use_internal_wg: true,
            rp_port: 49152,
            ddi_status: "ready".to_string(),
            ddi_message: "Cached on device (~70 MB)".to_string(),
            reconnect_attempt: 2,
        };
        let encoded = serde_json::to_string(&status).expect("serialize EngineStatus");
        let parsed: serde_json::Value = serde_json::from_str(&encoded).expect("parse JSON");
        assert_eq!(parsed["client_ip"], "10.7.0.2");
        assert_eq!(parsed["ddi_status"], "ready");
        assert_eq!(parsed["ddi_message"], "Cached on device (~70 MB)");
        assert_eq!(parsed["reconnect_attempt"], 2);
    }

    #[test]
    fn default_config_prefers_clash_mi_loopback() {
        let cfg = PersistedConfig::default();
        assert!(!cfg.use_internal_wg);
        assert_eq!(cfg.device_ip, "10.7.0.1");
        assert_eq!(cfg.rp_port, DEFAULT_RP_PORT);
    }

    #[test]
    fn on_device_pairing_times_out_cleanly_without_overwriting_existing_file() {
        let rt = Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("build test runtime");
        let temp_dir = std::env::temp_dir().join(format!("pinlock-pair-test-{}", std::process::id()));
        std::fs::create_dir_all(&temp_dir).expect("create temp test dir");
        let existing_path = temp_dir.join(RP_PAIRING_FILENAME);
        std::fs::write(&existing_path, b"existing-pairing").expect("seed existing pairing");

        let err = rt.block_on(async {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind silent mock server");
            let port = listener.local_addr().expect("listener addr").port();
            let server_task = tokio::spawn(async move {
                let (_sock, _) = listener.accept().await.expect("accept connection");
                tokio::time::sleep(Duration::from_secs(2)).await;
            });

            let cfg = PersistedConfig {
                device_ip: "127.0.0.1".to_string(),
                use_internal_wg: false,
                rp_port: port,
            };
            let res = pair_remote_with_timeout(
                temp_dir.clone(),
                cfg,
                Duration::from_millis(150),
            )
            .await;
            server_task.abort();
            res
        });

        let msg = err.expect_err("silent peer should time out instead of hanging");
        assert!(msg.contains("Timed out"), "msg={msg}");
        assert!(msg.contains("PinLock-Setup"), "msg={msg}");
        assert_eq!(
            std::fs::read(&existing_path).expect("read existing pairing"),
            b"existing-pairing"
        );
        let _ = std::fs::remove_dir_all(&temp_dir);
    }

    #[test]
    fn validate_tunnel_ipv4_rejects_broken_or_reserved_ips() {
        assert_eq!(validate_tunnel_ipv4("10.7.0.1"), Ok("10.7.0.1".to_string()));
        assert_eq!(
            validate_tunnel_ipv4(" 198.19.0.1 "),
            Ok("198.19.0.1".to_string())
        );

        for bad in [
            "",
            "not-an-ip",
            "::1",
            "0.0.0.0",
            "127.0.0.1",
            "255.255.255.255",
            "224.0.0.1",
            "10.7.0.0",
            "10.7.0.255",
        ] {
            assert!(
                validate_tunnel_ipv4(bad).is_err(),
                "expected '{bad}' to be rejected"
            );
        }
    }
}
