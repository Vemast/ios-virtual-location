# PinLock — Untethered iOS Virtual Location (iOS 17–27)

PinLock locks your iPhone's system-wide GPS location to a chosen map coordinate without keeping a PC plugged in. It uses Apple's **Developer Location Simulation (`LocationSimulation`)** over **Remote Pairing (TLS-PSK CDTunnel + RSD)** and an on-device **WireGuard loopback tunnel** (`127.0.0.1:51820` ↔ `10.7.0.1`).

## Privacy & Safety
- **Zero private files in this repo:** `.gitignore` blocks all `*.mobiledevicepairing`, `*.rppairing`, `*.conf`, `*.p12`, `*.mobileprovision`, and key files.
- **Unsigned cloud build:** GitHub Actions compiles an unsigned `PinLock.ipa` and `pinlock-cli.exe`. You sign the `.ipa` yourself using your burner Apple ID.
- **On-device loopback only:** The WireGuard tunnel routes only `10.7.0.1` back to `127.0.0.1` inside your phone — no external VPN server sees your traffic.

---

## One-Time Setup Guide (iOS 26.4 / 27)

### 1. Download `PinLock.ipa` & `pinlock-cli.exe`
1. Open the **Actions** tab of this GitHub repository and click the latest green **Build PinLock IPA** run.
2. Download both artifacts:
   - **`PinLock-ipa`** → unzip to get **`PinLock.ipa`**
   - **`PinLock-cli-windows`** → unzip to get **`pinlock-cli.exe`**

### 2. Install `PinLock.ipa` & Generate Remote Pairing File (PC Once)
1. On the iPhone, ensure **Settings → Privacy & Security → Developer Mode** is **On**, and install the official **WireGuard** app (free) from the App Store.
2. Plug the iPhone into your Windows PC via USB and unlock it.
3. Open **iLoader**, click **Import IPA**, and select **`PinLock.ipa`** (trust the burner developer certificate under **Settings → General → VPN & Device Management**).
4. Generate your iOS 27 **Remote Pairing** file using `pinlock-cli.exe` (accept the Allow/passcode prompt on the iPhone if shown):
   ```powershell
   .\pinlock-cli.exe pair PinLock.rppairing
   ```
5. Send **`PinLock.rppairing`** to the iPhone's **Files** app.

### 3. Configure PinLock (First Launch Only)
1. Open **PinLock** and tap the **Gear icon (Setup)**.
2. **Step 1 (Remote Pairing):** Tap **Import Remote Pairing (.rppairing / .plist)** and select **`PinLock.rppairing`**.
3. **Step 2 (WireGuard):** Tap **Export PinLock.conf to WireGuard** and import it into **WireGuard** (`Address = 10.7.0.2/30`).
4. **Step 3 (Developer Disk Image):** Tap **Pre-download Personalized DDI (~70 MB)** (or let it auto-download on first lock).
5. Grant **Location → Always Allow** and **Local Network** permissions when prompted.

---

## Daily Use (No PC Needed)
1. Open **WireGuard** and turn the **PinLock** tunnel **ON**.
2. Open **PinLock**, search or tap any spot on the map, and tap **Lock Location Here**.
3. Wait for the green **Location Locked** pill. Your GPS stays pinned there until you tap **Reset** (or reboot).

### Testing Location Over USB From Windows
```powershell
.\pinlock-cli.exe test-location 40.876829 -73.890622 15
```
