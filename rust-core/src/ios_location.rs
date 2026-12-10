use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};

use idevice::dvt::location_simulation::LocationSimulationClient;
use idevice::dvt::message::AuxValue;
use idevice::dvt::remote_server::RemoteServerClient;
use idevice::pairing_file::PairingFile;
use idevice::provider::TcpProvider;
use idevice::rsd::RsdHandshake;
use idevice::services::core_device_proxy::CoreDeviceProxy;
use idevice::tcp::handle::AdapterHandle;
use idevice::{IdeviceService, ReadWrite};
use serde::{Deserialize, Serialize};
use tokio::runtime::{Builder, Runtime};
use tokio::sync::{Mutex as AsyncMutex, mpsc};
use tokio::time::{Duration, interval, timeout};

use crate::ddi::{
    download_ddi_if_needed, ensure_personalized_ddi_mounted, ensure_personalized_ddi_mounted_rsd,
    has_cached_ddi, query_device_info,
};
use crate::logger::log_info;
use crate::wg_loopback::{DEFAULT_WG_PORT, WgKeyBundle, WgReflectorHandle};

const PAIRING_FILENAME: &str = "pairing.mobiledevicepairing";
const CONFIG_FILENAME: &str = "pinlock_config.json";
const LOCKDOWN_PORT: u16 = 62078;
const DTSERVICEHUB_SERVICE: &str = "com.apple.instruments.dtservicehub";

#[derive(Clone, Debug, Serialize, Deserialize)]
struct PersistedConfig {
    device_ip: String,
    use_internal_wg: bool,
}

impl Default for PersistedConfig {
    fn default() -> Self {
        Self {
            device_ip: "10.7.0.1".to_string(),
            use_internal_wg: true,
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
    pub has_cached_ddi: bool,
    pub device_ip: String,
    pub use_internal_wg: bool,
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
    pub fn pairing_path(&self) -> PathBuf {
        self.data_dir.join(PAIRING_FILENAME)
    }

    pub fn has_pairing_file(&self) -> bool {
        self.pairing_path().exists()
    }

    pub fn save_pairing_file(&self, bytes: &[u8]) -> Result<(), String> {
        PairingFile::from_bytes(bytes)
            .map_err(|e| format!("invalid .mobiledevicepairing file: {e:?}"))?;
        std::fs::write(self.pairing_path(), bytes)
            .map_err(|e| format!("failed saving pairing file: {e}"))?;
        log_info("Saved and validated .mobiledevicepairing file");
        Ok(())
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

        let new_cfg = PersistedConfig {
            device_ip: trimmed.to_string(),
            use_internal_wg,
        };
        save_config(&self.data_dir, &new_cfg)?;

        if let Ok(mut guard) = self.shared.lock() {
            guard.config = new_cfg;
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
            has_cached_ddi: self.has_cached_ddi(),
            device_ip: snap.config.device_ip,
            use_internal_wg: snap.config.use_internal_wg,
        };
        serde_json::to_string(&out).unwrap_or_else(|_| "{}".to_string())
    }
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

fn load_provider(data_dir: &Path, cfg: &PersistedConfig) -> Result<TcpProvider, String> {
    let pairing_path = data_dir.join(PAIRING_FILENAME);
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

async fn open_coredevice_rsd(
    data_dir: &Path,
    cfg: &PersistedConfig,
) -> Result<(AdapterHandle, RsdHandshake), String> {
    let provider = load_provider(data_dir, cfg)?;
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
    Ok((handle, handshake))
}

async fn connect_location_client(
    data_dir: PathBuf,
    cfg: PersistedConfig,
    shared: Arc<Mutex<SharedState>>,
    lat: f64,
    lng: f64,
) -> Result<(AdapterHandle, RemoteServerClient<Box<dyn ReadWrite + 'static>>), String> {
    update_status(
        &shared,
        "connecting",
        format!("Connecting to iOS at {}:{}...", cfg.device_ip, LOCKDOWN_PORT),
        Some(lat),
        Some(lng),
    );
    log_info(format!("Connecting to {}:{}", cfg.device_ip, LOCKDOWN_PORT));

    let probe_addr = format!("{}:{}", cfg.device_ip, LOCKDOWN_PORT);
    match timeout(Duration::from_secs(5), tokio::net::TcpStream::connect(&probe_addr)).await {
        Ok(Ok(stream)) => drop(stream),
        Ok(Err(e)) => return Err(format!("Cannot connect to {probe_addr}: {e}")),
        Err(_) => return Err(format!("Timed out reaching {probe_addr}")),
    }

    let ecid = query_device_info(load_provider(&data_dir, &cfg)?).await?;

    update_status(
        &shared,
        "connecting",
        "Opening CoreDevice / RemoteXPC tunnel...",
        Some(lat),
        Some(lng),
    );
    let (mut handle, mut handshake) = open_coredevice_rsd(&data_dir, &cfg).await?;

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
            &mut handle,
            &mut handshake,
            ecid,
            data_dir.clone(),
        )
        .await;

        if let Err(rsd_err) = rsd_res {
            log_info(format!("RSD DDI mount unavailable ({rsd_err}), trying Lockdown..."));
            ensure_personalized_ddi_mounted(
                load_provider(&data_dir, &cfg)?,
                ecid,
                data_dir.clone(),
            )
            .await?;
        }

        drop(handle);
        update_status(
            &shared,
            "connecting",
            "Reopening CoreDevice / RemoteXPC tunnel...",
            Some(lat),
            Some(lng),
        );
        let reopened = open_coredevice_rsd(&data_dir, &cfg).await?;
        handle = reopened.0;
        handshake = reopened.1;
    }

    let dt_port = handshake
        .services
        .get(DTSERVICEHUB_SERVICE)
        .map(|s| s.port)
        .ok_or_else(|| {
            format!("{DTSERVICEHUB_SERVICE} not found in RSD services even after DDI mount")
        })?;

    let dt_stream = timeout(Duration::from_secs(10), handle.connect(dt_port))
        .await
        .map_err(|_| "Timed out opening dtservicehub".to_string())?
        .map_err(|e| format!("dtservicehub connect failed: {e:?}"))?;
    let mut remote = RemoteServerClient::new(dt_stream);

    send_dtx_handshake(&mut remote).await;

    Ok((handle, remote))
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

    let (_adapter_handle, mut remote) = match connect_location_client(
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
    let (mut handle, handshake) = open_coredevice_rsd(&data_dir, &cfg).await?;
    let dt_port = handshake
        .services
        .get(DTSERVICEHUB_SERVICE)
        .map(|s| s.port)
        .ok_or_else(|| "dtservicehub not found".to_string())?;
    let dt_stream = timeout(Duration::from_secs(5), handle.connect(dt_port))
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
