use std::path::{Path, PathBuf};

use idevice::provider::{IdeviceProvider, TcpProvider};
use idevice::rsd::RsdHandshake;
use idevice::services::lockdown::LockdownClient;
use idevice::services::mobile_image_mounter::ImageMounter;
use idevice::tcp::handle::AdapterHandle;
use idevice::{Idevice, IdeviceService};

use crate::logger::log_info;

const DDI_BASE_URL: &str =
    "https://github.com/doronz88/DeveloperDiskImage/raw/main/PersonalizedImages/Xcode_iOS_DDI_Personalized";
const RSD_IMAGE_MOUNTER_SERVICE: &str = "com.apple.mobile.mobile_image_mounter.shim.remote";

struct DdiArtifact {
    filename: &'static str,
    min_bytes: usize,
}

const DDI_ARTIFACTS: &[DdiArtifact] = &[
    DdiArtifact {
        filename: "Image.dmg",
        min_bytes: 1_000_000,
    },
    DdiArtifact {
        filename: "Image.dmg.trustcache",
        min_bytes: 64,
    },
    DdiArtifact {
        filename: "BuildManifest.plist",
        min_bytes: 1_024,
    },
];

pub fn ddi_dir(data_dir: &Path) -> PathBuf {
    data_dir.join("ddi")
}

pub fn has_cached_ddi(data_dir: &Path) -> bool {
    let dir = ddi_dir(data_dir);
    DDI_ARTIFACTS.iter().all(|art| {
        std::fs::metadata(dir.join(art.filename))
            .map(|m| m.len() as usize >= art.min_bytes)
            .unwrap_or(false)
    })
}

pub async fn download_ddi_if_needed(data_dir: PathBuf) -> Result<(), String> {
    if has_cached_ddi(&data_dir) {
        return Ok(());
    }

    let dir = ddi_dir(&data_dir);
    tokio::fs::create_dir_all(&dir)
        .await
        .map_err(|e| format!("failed to create DDI cache dir: {e}"))?;

    let client = reqwest::Client::builder()
        .user_agent("PinLock/1.0")
        .build()
        .map_err(|e| format!("failed to initialize HTTP client: {e}"))?;

    for art in DDI_ARTIFACTS {
        let dest = dir.join(art.filename);
        let already_ok = tokio::fs::metadata(&dest)
            .await
            .map(|m| m.len() as usize >= art.min_bytes)
            .unwrap_or(false);
        if already_ok {
            continue;
        }

        let url = format!("{DDI_BASE_URL}/{}", art.filename);
        log_info(format!("Downloading {}...", art.filename));

        let resp = client
            .get(&url)
            .send()
            .await
            .map_err(|e| format!("failed to download {}: {e}", art.filename))?;

        if !resp.status().is_success() {
            return Err(format!(
                "download failed for {} (HTTP {})",
                art.filename,
                resp.status()
            ));
        }

        let bytes = resp
            .bytes()
            .await
            .map_err(|e| format!("failed reading {} body: {e}", art.filename))?;

        if bytes.len() < art.min_bytes {
            return Err(format!(
                "downloaded {} is unexpectedly small ({} bytes)",
                art.filename,
                bytes.len()
            ));
        }

        let tmp = dir.join(format!("{}.tmp", art.filename));
        tokio::fs::write(&tmp, &bytes)
            .await
            .map_err(|e| format!("failed writing {}: {e}", art.filename))?;
        tokio::fs::rename(&tmp, &dest)
            .await
            .map_err(|e| format!("failed saving {}: {e}", art.filename))?;

        log_info(format!(
            "Cached {} ({:.1} MB)",
            art.filename,
            bytes.len() as f64 / (1024.0 * 1024.0)
        ));
    }

    Ok(())
}

pub async fn query_device_info(provider: TcpProvider) -> Result<u64, String> {
    let mut lockdown = LockdownClient::connect(&provider)
        .await
        .map_err(|e| format!("Lockdown TCP connect failed: {e:?}"))?;

    if let Ok(ver) = lockdown.get_value(Some("ProductVersion"), None).await {
        if let Some(s) = ver.as_string() {
            log_info(format!("Lockdown pre-session iOS version: {s}"));
        }
    }

    let pairing = provider
        .get_pairing_file()
        .await
        .map_err(|e| format!("failed reading pairing file: {e:?}"))?;

    lockdown
        .start_session(&pairing)
        .await
        .map_err(|e| format!("Lockdown TLS start_session failed: {e:?}"))?;
    log_info("Lockdown TLS session established");

    let ecid_val = lockdown
        .get_value(Some("UniqueChipID"), None)
        .await
        .map_err(|e| format!("failed reading UniqueChipID: {e:?}"))?;

    ecid_val
        .as_unsigned_integer()
        .ok_or_else(|| "UniqueChipID is not an unsigned integer".to_string())
}

pub async fn query_ecid_rsd(
    handle: &mut AdapterHandle,
    handshake: &RsdHandshake,
) -> Result<u64, String> {
    if let Some(val) = handshake
        .properties
        .get("UniqueChipID")
        .or_else(|| handshake.properties.get("ECID"))
        .and_then(|v| v.as_unsigned_integer())
    {
        return Ok(val);
    }

    let port = handshake
        .services
        .get("com.apple.mobile.lockdown.remote.trusted")
        .map(|s| s.port)
        .ok_or_else(|| "Trusted remote lockdown service not found in RSD".to_string())?;

    let stream = handle
        .connect(port)
        .await
        .map_err(|e| format!("RSD lockdown connect failed: {e:?}"))?;
    let mut idevice = Idevice::new(Box::new(stream), "PinLock");
    idevice
        .rsd_checkin()
        .await
        .map_err(|e| format!("RSD lockdown checkin failed: {e:?}"))?;
    let mut lockdown = LockdownClient::new(idevice);

    let ecid_val = lockdown
        .get_value(Some("UniqueChipID"), None)
        .await
        .map_err(|e| format!("RSD UniqueChipID lookup failed: {e:?}"))?;

    ecid_val
        .as_unsigned_integer()
        .ok_or_else(|| "UniqueChipID is not an unsigned integer".to_string())
}

pub async fn ensure_personalized_ddi_mounted_rsd(
    handle: &mut AdapterHandle,
    handshake: &mut RsdHandshake,
    ecid: u64,
    data_dir: PathBuf,
) -> Result<(), String> {
    let port = handshake
        .services
        .get(RSD_IMAGE_MOUNTER_SERVICE)
        .map(|s| s.port)
        .ok_or_else(|| format!("{RSD_IMAGE_MOUNTER_SERVICE} not found in RSD services"))?;

    let stream = handle
        .connect(port)
        .await
        .map_err(|e| format!("RSD ImageMounter TCP connect failed: {e:?}"))?;
    let mut idevice = Idevice::new(Box::new(stream), "PinLock");
    idevice
        .rsd_checkin()
        .await
        .map_err(|e| format!("RSD ImageMounter checkin failed: {e:?}"))?;
    let mut mounter = ImageMounter::new(idevice);

    if mounter.lookup_image("Personalized").await.is_ok() {
        log_info("Personalized DDI already mounted (via RSD)");
        return Ok(());
    }

    log_info("Personalized DDI not mounted; preparing DDI files...");
    download_ddi_if_needed(data_dir.clone()).await?;

    let (image, trust_cache, build_manifest) = read_cached_ddi(&data_dir).await?;

    log_info("Mounting Personalized DDI via RSD + Apple TSS...");
    mounter
        .mount_personalized_rsd(handle, handshake, image, trust_cache, &build_manifest, None, ecid)
        .await
        .map_err(|e| format!("RSD mount_personalized failed: {e:?}"))?;

    log_info("Personalized DDI mounted successfully (via RSD)");
    Ok(())
}

pub async fn ensure_personalized_ddi_mounted(
    provider: TcpProvider,
    ecid: u64,
    data_dir: PathBuf,
) -> Result<(), String> {
    {
        let mut mounter = ImageMounter::connect(&provider)
            .await
            .map_err(|e| format!("Lockdown mobile_image_mounter connect failed: {e:?}"))?;
        if mounter.lookup_image("Personalized").await.is_ok() {
            log_info("Personalized Developer Disk Image already mounted (via Lockdown)");
            return Ok(());
        }
    }

    log_info("Personalized DDI not mounted (Lockdown); preparing DDI files...");
    download_ddi_if_needed(data_dir.clone()).await?;

    let (image, trust_cache, build_manifest) = read_cached_ddi(&data_dir).await?;

    log_info("Mounting Personalized DDI via Lockdown + Apple TSS...");
    let mut mounter = ImageMounter::connect(&provider)
        .await
        .map_err(|e| format!("failed reconnecting mobile_image_mounter: {e:?}"))?;

    mounter
        .mount_personalized(&provider, image, trust_cache, &build_manifest, None, ecid)
        .await
        .map_err(|e| format!("Lockdown mount_personalized failed: {e:?}"))?;

    log_info("Personalized DDI mounted successfully (via Lockdown)");
    Ok(())
}

async fn read_cached_ddi(data_dir: &Path) -> Result<(Vec<u8>, Vec<u8>, Vec<u8>), String> {
    let dir = ddi_dir(data_dir);
    let image = tokio::fs::read(dir.join("Image.dmg"))
        .await
        .map_err(|e| format!("failed reading Image.dmg: {e}"))?;
    let trust_cache = tokio::fs::read(dir.join("Image.dmg.trustcache"))
        .await
        .map_err(|e| format!("failed reading Image.dmg.trustcache: {e}"))?;
    let build_manifest = tokio::fs::read(dir.join("BuildManifest.plist"))
        .await
        .map_err(|e| format!("failed reading BuildManifest.plist: {e}"))?;
    Ok((image, trust_cache, build_manifest))
}
