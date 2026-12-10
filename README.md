# PinLock — Untethered iOS Virtual Location (iOS 17–27)

PinLock locks your iPhone's system-wide GPS location to a chosen map coordinate without keeping a PC plugged in. It uses Apple's built-in **Developer Location Simulation (`LocationSimulation`)** over an on-device **WireGuard loopback tunnel** (`127.0.0.1:51820` ↔ `10.7.0.1`), compiled cleanly from open-source SwiftUI + Rust (`idevice` + `boringtun`).

## Privacy & Safety
- **Zero private files in this repo:** `.gitignore` blocks all `.mobiledevicepairing`, `.conf`, `.p12`, `.mobileprovision`, and key files.
- **Unsigned cloud build:** GitHub Actions compiles an unsigned `PinLock.ipa`. You sign it yourself directly on the iPhone inside SideStore using your burner Apple ID.
- **On-device loopback only:** The WireGuard tunnel connects only to `127.0.0.1` inside your phone — no external VPN server ever sees your traffic.

---

## One-Time Setup Guide

### 1. Download `PinLock.ipa`
1. Open the **Actions** tab of this GitHub repository.
2. Click the latest green **Build PinLock IPA** workflow run.
3. Under **Artifacts**, download **`PinLock-ipa`** and unzip it to get **`PinLock.ipa`**.
4. Send `PinLock.ipa` to the iPhone (AirDrop, iCloud Drive, etc.) into the **Files** app.

### 2. Install via SideStore & Save Pairing File
1. On the iPhone, ensure **Settings → Privacy & Security → Developer Mode** is **On**.
2. Install the official **WireGuard** app (free) from the App Store.
3. On your PC (one time only, via **iLoader**), install **SideStore** onto the iPhone and click **Manage Pairing File** to save a copy of your **`.mobiledevicepairing`** file into the iPhone's **Files** app.
4. Open **SideStore** on the iPhone → **My Apps** → **`+`** → select **`PinLock.ipa`** to install it. *(If prompted about Untrusted Developer, trust it under Settings → General → VPN & Device Management.)*

### 3. Configure PinLock (First Launch Only)
1. Open **PinLock** and tap the **Gear icon (Setup)** in the top right.
2. **Step 1 (Pairing File):** Tap **Import .mobiledevicepairing File** and pick the file from the Files app.
3. **Step 2 (WireGuard):** Tap **Export PinLock.conf to WireGuard** and choose **WireGuard** from the share sheet (save as `PinLock`).
4. In PinLock Setup, tap **Pre-download Personalized DDI** (or let it auto-download on your first lock).
5. Grant **Location Permission → Always Allow** when prompted so PinLock can stay active in the background and show live verified GPS coordinates.

---

## Daily Use (No PC Needed)
1. Open the **WireGuard** app and turn the **PinLock** tunnel **ON**.
2. Open **PinLock**, search or tap anywhere on the map, and tap **Lock Location Here**.
3. Wait a few seconds for **Location Locked** (green pill). Your phone's system-wide GPS is now pinned until you tap **Reset** (or reboot the phone).
4. Whenever you want your real GPS back, tap **Reset** in PinLock (and optionally turn WireGuard off).
