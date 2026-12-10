use std::collections::HashMap;
use std::io::{self, Write as _};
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
use idevice::services::afc::opcode::AfcFopenMode;
use idevice::services::amfi::AmfiClient;
use idevice::services::core_device_proxy::CoreDeviceProxy;
use idevice::services::house_arrest::HouseArrestClient;
use idevice::services::installation_proxy::InstallationProxyClient;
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
const PINLOCK_DOCS_DIR: &str = "/Documents/PinLockData";
const PINLOCK_RP_DEST: &str = "/Documents/PinLockData/rp_pairing.plist";

#[tokio::main]
async fn main() {
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();

    let args: Vec<String> = std::env::args().collect();
    let sub = args.get(1).map(|s| s.as_str());

    if matches!(sub, None | Some("setup") | Some("--no-pause")) {
        let should_pause = args.len() < 2
            || (sub == Some("setup") && !args.iter().any(|a| a == "--no-pause"));
        let res = cmd_setup().await;
        if let Err(ref e) = res {
            eprintln!("\n============================================================");
            eprintln!(" SETUP DID NOT COMPLETE");
            eprintln!("============================================================");
            eprintln!("{e}");
            eprintln!("============================================================\n");
        }
        if should_pause {
            wait_for_enter();
        }
        if res.is_err() {
            std::process::exit(1);
        }
        return;
    }

    let res = match sub {
        Some("pair") => {
            let out = args
                .get(2)
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("PinLock.rppairing"));
            cmd_pair(&out).await
        }
        Some("push") => {
            let Some(path) = args.get(2).map(PathBuf::from) else {
                print_usage();
                std::process::exit(1);
            };
            cmd_push(&path).await
        }
        Some("test-location") => {
            if args.len() < 4 {
                print_usage();
                std::process::exit(1);
            }
            let lat: f64 = args[2].parse().expect("invalid latitude");
            let lng: f64 = args[3].parse().expect("invalid longitude");
            let hold_secs: u64 = args.get(4).and_then(|s| s.parse().ok()).unwrap_or(15);
            cmd_test_location(lat, lng, hold_secs).await
        }
        Some("test-rp") => {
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

fn wait_for_enter() {
    print!("Press Enter to close...");
    let _ = io::stdout().flush();
    let mut buf = String::new();
    let _ = io::stdin().read_line(&mut buf);
}

fn print_usage() {
    eprintln!("PinLock Setup & USB Companion Tool");
    eprintln!("Usage:");
    eprintln!("  PinLock-Setup                              (1-click setup: pair + push to iPhone)");
    eprintln!("  PinLock-Setup setup [--no-pause]           (same as default)");
    eprintln!("  PinLock-Setup push <file.rppairing>        (push existing pairing file into PinLock)");
    eprintln!("  PinLock-Setup pair [output_path.rppairing] (generate .rppairing file only)");
    eprintln!("  PinLock-Setup test-location <lat> <lng> [hold_secs=15]");
    eprintln!("  PinLock-Setup test-rp <file.rppairing> <ip> <port> <lat> <lng> [hold_secs=10]");
}

fn default_pairing_backup_path() -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            return dir.join("PinLock.rppairing");
        }
    }
    PathBuf::from("PinLock.rppairing")
}

async fn connect_usb() -> Result<UsbmuxdProvider, String> {
    let addr = UsbmuxdAddr::from_env_var().map_err(|e| format!("usbmuxd address error: {e}"))?;
    let mut mux = addr
        .connect(0)
        .await
        .map_err(|e| {
            format!(
                "Could not talk to Apple's USB service (usbmuxd): {e:?}\n\
                 Fix on Windows: Install the free 'Apple Devices' (or iTunes) app from the Microsoft Store,\n\
                 open it once, plug in your iPhone, and tap 'Trust' on the iPhone.\n\
                 Also close 3uTools if it is open."
            )
        })?;

    let devices = mux
        .get_devices()
        .await
        .map_err(|e| format!("Failed listing USB devices: {e:?}"))?;

    let usb_dev = devices
        .iter()
        .find(|d| matches!(d.connection_type, Connection::Usb));

    let Some(dev) = usb_dev.or_else(|| devices.first()) else {
        return Err(
            "No iPhone detected over USB.\n\
             Checklist:\n\
               1. Plug your iPhone into the PC with a data-capable USB cable.\n\
               2. Unlock your iPhone and keep the screen awake.\n\
               3. If iOS asks 'Trust This Computer?', tap Trust and enter your passcode.\n\
               4. Close 3uTools if open, then run PinLock-Setup again."
                .to_string(),
        );
    };

    println!(
        "  Connected: UDID={} (connection={:?})",
        dev.udid, dev.connection_type
    );
    Ok(dev.to_provider(addr, "PinLockSetup"))
}

fn find_pinlock_bundle_id(apps: &HashMap<String, plist::Value>) -> Option<String> {
    if apps.contains_key("com.vemast.pinlock") {
        return Some("com.vemast.pinlock".to_string());
    }

    let mut pref_matches: Vec<String> = apps
        .keys()
        .filter(|id| id.to_ascii_lowercase().starts_with("com.vemast.pinlock"))
        .cloned()
        .collect();
    pref_matches.sort();
    if let Some(first) = pref_matches.into_iter().next() {
        return Some(first);
    }

    let mut fallback: Vec<String> = apps
        .iter()
        .filter(|(id, val)| {
            if id.to_ascii_lowercase().contains(".pinlock") {
                return true;
            }
            if let Some(dict) = val.as_dictionary() {
                for key in ["CFBundleDisplayName", "CFBundleName"] {
                    if let Some(name) = dict.get(key).and_then(|v| v.as_string()) {
                        if name.eq_ignore_ascii_case("PinLock") {
                            return true;
                        }
                    }
                }
            }
            false
        })
        .map(|(id, _)| id.clone())
        .collect();
    fallback.sort();
    fallback.into_iter().next()
}

async fn lookup_pinlock_bundle(provider: &UsbmuxdProvider) -> Result<Option<String>, String> {
    let mut inst = InstallationProxyClient::connect(provider)
        .await
        .map_err(|e| format!("Could not query installed apps on iPhone: {e:?}"))?;
    let apps = inst
        .get_apps(Some("User"), None)
        .await
        .map_err(|e| format!("Failed reading installed apps list: {e:?}"))?;
    Ok(find_pinlock_bundle_id(&apps))
}

async fn check_device_and_dev_mode(provider: &UsbmuxdProvider) -> Result<(), String> {
    let mut lockdown = LockdownClient::connect(provider).await.map_err(|e| {
        format!(
            "Could not connect to iPhone Lockdown service: {e:?}\n\
             Unlock your iPhone and tap 'Trust This Computer?' if prompted."
        )
    })?;

    let device_name = lockdown
        .get_value(Some("DeviceName"), None)
        .await
        .ok()
        .and_then(|v| v.as_string().map(ToOwned::to_owned))
        .unwrap_or_else(|| "iPhone".to_string());
    let ios_ver = lockdown
        .get_value(Some("ProductVersion"), None)
        .await
        .ok()
        .and_then(|v| v.as_string().map(ToOwned::to_owned))
        .unwrap_or_else(|| "unknown".to_string());
    println!("  Device: {device_name} (iOS {ios_ver})");

    match AmfiClient::connect(provider).await {
        Ok(mut amfi) => match amfi.get_developer_mode_status().await {
            Ok(true) => {
                println!("  Developer Mode: ON");
            }
            Ok(false) => {
                let _ = amfi.reveal_developer_mode_option_in_ui().await;
                return Err(
                    "Developer Mode is OFF on this iPhone.\n\
                     How to turn it on:\n\
                       1. On the iPhone, open Settings -> Privacy & Security -> Developer Mode.\n\
                       2. Toggle Developer Mode ON (iPhone will restart).\n\
                       3. After restarting, unlock the iPhone and tap 'Turn On' on the confirmation popup.\n\
                       4. Re-run PinLock-Setup."
                        .to_string(),
                );
            }
            Err(e) => {
                println!("  Developer Mode check skipped ({e:?}); continuing.");
            }
        },
        Err(e) => {
            println!("  Developer Mode check unavailable ({e:?}); continuing.");
        }
    }

    Ok(())
}

async fn push_pairing_bytes(
    provider: &UsbmuxdProvider,
    bundle_id: &str,
    bytes: &[u8],
) -> Result<(), String> {
    let house_arrest = HouseArrestClient::connect(provider)
        .await
        .map_err(|e| format!("Failed connecting to iOS HouseArrest service: {e:?}"))?;

    let mut afc = house_arrest
        .vend_documents(bundle_id)
        .await
        .map_err(|e| format!("Could not open PinLock Documents folder ({bundle_id}): {e:?}"))?;

    if let Err(e) = afc.mk_dir(PINLOCK_DOCS_DIR).await {
        // Ignore directory-already-exists; inspect /Documents if something else failed later.
        let _ = e;
    }

    let mut fd = afc
        .open(PINLOCK_RP_DEST, AfcFopenMode::WrOnly)
        .await
        .map_err(|e| {
            format!("Failed opening {PINLOCK_RP_DEST} inside {bundle_id}: {e:?}")
        })?;

    fd.write_entire(bytes)
        .await
        .map_err(|e| format!("Failed writing pairing file to iPhone: {e:?}"))?;

    fd.close()
        .await
        .map_err(|e| format!("Failed closing file on iPhone: {e:?}"))?;

    let info = afc
        .get_file_info(PINLOCK_RP_DEST)
        .await
        .map_err(|e| format!("Failed verifying written file on iPhone: {e:?}"))?;

    if info.size != bytes.len() {
        return Err(format!(
            "Verification size mismatch: wrote {} bytes but iPhone reports {} bytes",
            bytes.len(),
            info.size
        ));
    }

    println!("  Verified {} bytes inside {bundle_id}{PINLOCK_RP_DEST}", info.size);
    Ok(())
}

async fn cmd_setup() -> Result<(), String> {
    println!("============================================================");
    println!(" PinLock 1-Click Setup");
    println!("============================================================\n");

    println!("[1/5] Looking for your iPhone over USB...");
    let provider = connect_usb().await?;

    println!("[2/5] Checking iOS version & Developer Mode...");
    check_device_and_dev_mode(&provider).await?;

    println!("[3/5] Checking if PinLock is installed on this iPhone...");
    let bundle_id = lookup_pinlock_bundle(&provider).await?;
    match &bundle_id {
        Some(id) => println!("  Found PinLock app: {id}"),
        None => println!("  Note: PinLock app is not installed yet (will still generate backup file)."),
    }

    println!("[4/5] Creating iOS Remote Pairing file...");
    println!("  (If your iPhone asks to Allow/Trust or enter your passcode, confirm it now.)");
    let backup_path = default_pairing_backup_path();
    let bytes = generate_and_save_pairing(&provider, &backup_path).await?;
    println!("  Saved local backup: {}", backup_path.display());

    println!("[5/5] Sending pairing file directly into PinLock...");
    match bundle_id {
        Some(ref id) => {
            push_pairing_bytes(&provider, id, &bytes).await?;
            println!("\n============================================================");
            println!(" ALL DONE!");
            println!("============================================================");
            println!(" Your iPhone is now paired! Do NOT share {}.", backup_path.display());
            println!("\n Next steps on your iPhone:");
            println!("   1. Open PinLock (Settings should already show 'Device Pairing: Ready').");
            println!("   2. Tap 'Send Config to WireGuard' -> import it in WireGuard.");
            println!("   3. Switch PinLock ON inside WireGuard and tap Lock Location Here!");
            println!("============================================================\n");
        }
        None => {
            println!("\n============================================================");
            println!(" PAIRING FILE CREATED, BUT PINLOCK APP WAS NOT FOUND");
            println!("============================================================");
            println!(" Saved: {}", backup_path.display());
            println!("\n Fix:");
            println!("   1. Open iLoader on your PC -> click 'Import IPA' -> pick PinLock.ipa.");
            println!("   2. On iPhone: Settings -> General -> VPN & Device Management -> Trust it.");
            println!("   3. Either double-click PinLock-Setup again OR copy {} to iPhone Files.", backup_path.display());
            println!("============================================================\n");
        }
    }

    Ok(())
}

async fn cmd_push(rp_path: &Path) -> Result<(), String> {
    let bytes = tokio::fs::read(rp_path)
        .await
        .map_err(|e| format!("Failed reading {}: {e}", rp_path.display()))?;
    RpPairingFile::from_bytes(&bytes)
        .map_err(|e| format!("{} is not a valid Remote Pairing file: {e:?}", rp_path.display()))?;

    let provider = connect_usb().await?;
    check_device_and_dev_mode(&provider).await?;
    let bundle_id = lookup_pinlock_bundle(&provider).await?.ok_or_else(|| {
        "PinLock is not installed on this iPhone yet. Install PinLock.ipa via iLoader first."
            .to_string()
    })?;
    println!("Found PinLock bundle: {bundle_id}");
    push_pairing_bytes(&provider, &bundle_id, &bytes).await?;
    println!("SUCCESS: Pushed {} directly into {bundle_id}!", rp_path.display());
    Ok(())
}

async fn generate_and_save_pairing(
    provider: &UsbmuxdProvider,
    out_path: &Path,
) -> Result<Vec<u8>, String> {
    let service = RemotePairingLockdownService::connect(provider)
        .await
        .map_err(|e| {
            format!(
                "RemotePairingLockdownService connect failed: {e:?}\n\
                 Make sure the iPhone is unlocked, trusted, and on iOS 17+."
            )
        })?;

    let mut client = service
        .into_client("PinLock")
        .map_err(|e| format!("Failed creating RemotePairingClient: {e:?}"))?;

    let mut rp_file = RpPairingFile::generate("PinLock");
    client
        .connect(&mut rp_file, || async { "000000".to_string() })
        .await
        .map_err(|e| {
            format!(
                "Remote Pairing handshake failed: {e:?}\n\
                 Unlock the iPhone, accept any Allow/Passcode prompt, and try again."
            )
        })?;

    if let Some(parent) = out_path.parent() {
        if !parent.as_os_str().is_empty() {
            let _ = tokio::fs::create_dir_all(parent).await;
        }
    }
    rp_file
        .write_to_file(out_path)
        .await
        .map_err(|e| format!("Failed writing pairing file: {e:?}"))?;

    tokio::fs::read(out_path)
        .await
        .map_err(|e| format!("Failed reading back pairing file: {e}"))
}

async fn cmd_pair(out_path: &Path) -> Result<(), String> {
    let provider = connect_usb().await?;
    println!("Connecting to RemotePairing service over USB...");
    println!("If your iPhone prompts to Allow/Trust or asks for your passcode, confirm it now.");

    let _bytes = generate_and_save_pairing(&provider, out_path).await?;
    println!("SUCCESS: Saved Remote Pairing file to {}", out_path.display());
    println!("You can also auto-install it with: PinLock-Setup push {}", out_path.display());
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

#[cfg(test)]
mod tests {
    use super::*;

    fn app_entry(display_name: &str) -> plist::Value {
        let mut dict = plist::Dictionary::new();
        dict.insert(
            "CFBundleDisplayName".to_string(),
            plist::Value::String(display_name.to_string()),
        );
        plist::Value::Dictionary(dict)
    }

    #[test]
    fn find_bundle_prefers_exact_and_matches_team_suffix() {
        let mut apps = HashMap::new();
        apps.insert("com.example.other".to_string(), app_entry("Other"));
        apps.insert("com.vemast.pinlock.9XYZ123456".to_string(), app_entry("PinLock"));
        assert_eq!(
            find_pinlock_bundle_id(&apps),
            Some("com.vemast.pinlock.9XYZ123456".to_string())
        );

        apps.insert("com.vemast.pinlock".to_string(), app_entry("PinLock"));
        assert_eq!(
            find_pinlock_bundle_id(&apps),
            Some("com.vemast.pinlock".to_string())
        );
    }

    #[test]
    fn find_bundle_falls_back_to_display_name_and_none() {
        let mut apps = HashMap::new();
        apps.insert("com.other.vendor.app".to_string(), app_entry("PinLock"));
        assert_eq!(
            find_pinlock_bundle_id(&apps),
            Some("com.other.vendor.app".to_string())
        );

        apps.clear();
        apps.insert("com.example.unrelated".to_string(), app_entry("Maps"));
        assert_eq!(find_pinlock_bundle_id(&apps), None);
    }
}
