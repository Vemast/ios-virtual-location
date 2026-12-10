use std::path::{Path, PathBuf};

use idevice::IdeviceService;
use idevice::provider::{IdeviceProvider, TcpProvider};
use idevice::services::lockdown::LockdownClient;
use idevice::services::mobile_image_mounter::ImageMounter;

use crate::logger::log_info;

const DDI_BASE_URL: &str =
    "https://github.com/doronz88/DeveloperDiskImage/raw/main/PersonalizedImages/Xcode_iOS_DDI_Personalized";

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

pub async fn ensure_personalized_ddi_mounted(
    provider: TcpProvider,
    data_dir: PathBuf,
) -> Result<(), String> {
    {
        let mut mounter = ImageMounter::connect(&provider)
            .await
            .map_err(|e| format!("failed to connect mobile_image_mounter: {e}"))?;
        if mounter.lookup_image("Personalized").await.is_ok() {
            log_info("Personalized Developer Disk Image already mounted");
            return Ok(());
        }
    }

    log_info("Personalized DDI not mounted; querying device ECID...");
    let ecid = query_unique_chip_id(&provider).await?;

    download_ddi_if_needed(data_dir.clone()).await?;

    let dir = ddi_dir(&data_dir);
    let image = tokio::fs::read(dir.join("Image.dmg"))
        .await
        .map_err(|e| format!("failed reading Image.dmg: {e}"))?;
    let trust_cache = tokio::fs::read(dir.join("Image.dmg.trustcache"))
        .await
        .map_err(|e| format!("failed reading Image.dmg.trustcache: {e}"))?;
    let build_manifest = tokio::fs::read(dir.join("BuildManifest.plist"))
        .await
        .map_err(|e| format!("failed reading BuildManifest.plist: {e}"))?;

    log_info("Mounting Personalized DDI via Apple TSS...");
    let mut mounter = ImageMounter::connect(&provider)
        .await
        .map_err(|e| format!("failed reconnecting mobile_image_mounter: {e}"))?;

    mounter
        .mount_personalized(&provider, image, trust_cache, &build_manifest, None, ecid)
        .await
        .map_err(|e| format!("failed mounting Personalized DDI: {e}"))?;

    log_info("Personalized DDI mounted successfully");
    Ok(())
}

async fn query_unique_chip_id(provider: &TcpProvider) -> Result<u64, String> {
    let mut lockdown = LockdownClient::connect(provider)
        .await
        .map_err(|e| format!("failed connecting to lockdownd: {e}"))?;
    let pairing = provider
        .get_pairing_file()
        .await
        .map_err(|e| format!("failed reading pairing file: {e}"))?;
    lockdown
        .start_session(&pairing)
        .await
        .map_err(|e| format!("lockdown start_session failed: {e}"))?;

    if let Ok(ver) = lockdown.get_value(Some("ProductVersion"), None).await {
        if let Some(s) = ver.as_string() {
            log_info(format!("Device iOS version: {s}"));
        }
    }

    let ecid_val = lockdown
        .get_value(Some("UniqueChipID"), None)
        .await
        .map_err(|e| format!("failed reading UniqueChipID: {e}"))?;

    ecid_val
        .as_unsigned_integer()
        .ok_or_else(|| "UniqueChipID is not an unsigned integer".to_string())
}
