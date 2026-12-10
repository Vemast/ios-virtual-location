# PinLock — Untethered iOS Virtual Location (iOS 17–27)

PinLock lets you set your iPhone's system-wide GPS location to any point on Earth—**without keeping your iPhone plugged into a PC**—until you tap **Reset**.

- **100% Free & Open Source:** Uses a free Apple ID + the free **WireGuard** App Store app + automated GitHub Actions builds (you can inspect every line of code).
- **Works Untethered & Offline:** Runs an on-device WireGuard loopback tunnel (`127.0.0.1:51820` ↔ `10.7.0.1`) so your pinned GPS stays locked even after unplugging USB, locking the screen, or passing through areas with zero cell service (subways, tunnels, basements, flights, or Airplane Mode).
- **1-Click PC Setup:** Double-click **`PinLock-Setup.exe`** (Windows) or run **`PinLock-Setup-macOS`** (Mac) over USB and it pairs and pushes the pairing file directly inside PinLock—no emailing or digging through folders.

---

## Privacy & Safety (Read Before Starting)

- **Use a free burner Apple ID for sideloading:** Because free Apple developer signing asks you to log into **iLoader** with an Apple ID to generate a personal 7-day app signing certificate, create a separate **free burner Apple ID** instead of signing into your main personal iCloud account on sideloading tools. *(Do **not** log out of your main Apple ID in iPhone Settings—only enter the burner Apple ID inside iLoader on your PC.)*
- **Your pairing file stays on your PC and iPhone:** `PinLock-Setup.exe` creates a unique `PinLock.rppairing` file cryptographically tied to your iPhone and copies it into PinLock over USB. **Never share or upload your `.rppairing` file anywhere.**
- **No external VPN servers:** PinLock's WireGuard config routes **only** `10.7.0.1/32` back to `127.0.0.1` inside your own phone. Zero internet traffic leaves your device through WireGuard.

---

## What You Need Before Starting

1. **iPhone** running **iOS 17 through iOS 27** (including iOS 26.4+ and iOS 27).
2. **Windows 10/11 PC** or **Mac** (needed once for ~5 minutes to install & pair, and once every 7 days for a 10-second app refresh).
3. **USB data cable** connecting your iPhone to your PC (charging-only cables won't work).
4. **A free burner Apple ID** (with 2FA enabled on a phone number/device so Apple allows free developer signing).
5. **Free software:**
   - **On iPhone:** Install **[WireGuard](https://apps.apple.com/app/wireguard/id1441195209)** from the App Store (official free app).
   - **On Windows PC:** Install **[Apple Devices](https://apps.microsoft.com/detail/9NP83LWLPZ9K)** (or iTunes) from the Microsoft Store so Windows can talk to your iPhone over USB.
   - **On PC (Windows/Mac):** Download **[iLoader](https://github.com/nab138/iloader/releases)** (used to install `PinLock.ipa` onto your iPhone).

---

## Step-by-Step First-Time Setup (~5 Minutes)

### Step 1: Prepare Your iPhone

1. Install the free **WireGuard** app from the App Store on your iPhone.
2. Turn on **Developer Mode** on your iPhone:
   - Open **Settings → Privacy & Security → Developer Mode** → toggle **ON**.
   - Tap **Restart**. After the iPhone boots back up, unlock it and tap **Turn On** on the popup (enter your passcode).
   - *(Don't see "Developer Mode" in Settings? Don't worry—Step 4's `PinLock-Setup` will automatically reveal it on your iPhone and tell you.)*

---

### Step 2: Download PinLock Files on Your PC

Open **Releases** on the right sidebar of this GitHub repository (click the latest release) and download **2 files**:

1. **`PinLock.ipa`** *(for everyone)*
2. Pick your computer's 1-click setup tool:
   - **Windows:** **`PinLock-Setup.exe`**
   - **macOS:** **`PinLock-Setup-macOS`**

Put **`PinLock.ipa`** and **`PinLock-Setup.exe`** in the same folder (for example, your `Downloads` or a `PinLock` folder).

> *(Alternative if you want the absolute newest commit instead of a tagged release: open the **Actions** tab → click the top green **Build PinLock IPA** run → download **PinLock-ipa** and **PinLock-Setup-windows** / **PinLock-Setup-macOS** and unzip them.)*

---

### Step 3: Install `PinLock.ipa` onto Your iPhone (Using iLoader)

1. Run only **one** iPhone/USB management app at a time on your PC (close iTunes, Apple Devices, or any other sideloading/device manager before using iLoader or `PinLock-Setup`).
2. *(Windows only)* If you just installed **Apple Devices** from the Microsoft Store, open it once, plug in your iPhone via USB, unlock the iPhone, and tap **Trust This Computer**, then close it.
3. Open **iLoader** on your PC.
4. Click **Apple ID** (top-left) and sign in with your **burner Apple ID** (complete any 2FA code prompt).
5. In **Devices**, make sure your iPhone shows up (if it says *No devices found*, click **Refresh** or see [Troubleshooting](#troubleshooting--error-fixes) below).
6. Click **Import IPA** and select **`PinLock.ipa`**.
   - Wait until iLoader says installation succeeded.
7. Trust PinLock on your iPhone:
   - Open iPhone **Settings → General → VPN & Device Management**.
   - Tap your burner Apple ID email under *Developer App*.
   - Tap **Trust "..." → Trust** (enter your passcode if asked).

---

### Step 4: Run 1-Click `PinLock-Setup` (Pairs & Installs Into PinLock Automatically)

Keep your iPhone **plugged in via USB and unlocked on the Home Screen**:

- **On Windows:** Double-click **`PinLock-Setup.exe`**.
  - *(If Windows Defender SmartScreen says "Windows protected your PC", click **More info → Run anyway**.)*
- **On macOS:** Open **Terminal**, `cd` into the folder with the downloaded file, and run:
  ```bash
  chmod +x ./PinLock-Setup-macOS && ./PinLock-Setup-macOS
  ```
  *(If macOS Gatekeeper blocks it, go to **System Settings → Privacy & Security → Open Anyway**.)*

**What `PinLock-Setup` does automatically:**
1. Connects to your iPhone over USB and verifies Developer Mode is **ON**.
2. Detects the installed PinLock app on your iPhone.
3. Generates a fresh iOS 17–27 **Remote Pairing** file (tap **Allow** / **Trust** and enter your iPhone passcode if iOS prompts!).
4. Pushes the pairing file directly into PinLock's internal storage and verifies the byte count.
5. Saves an extra backup copy (`PinLock.rppairing`) next to `PinLock-Setup.exe`.

Wait until you see **`ALL DONE!`** before pressing **Enter** and unplugging the USB cable.

> *(Manual fallback: if auto-push ever says PinLock wasn't found, send the backup `PinLock.rppairing` to the iPhone's **Files** app—via iCloud Drive / email / AirDrop—then open **PinLock → Settings (gear icon) → Import Pairing File (.rppairing)**.)*

---

### Step 5: Finish Inside PinLock & WireGuard (~1 Minute, No PC Needed)

1. **Open PinLock** on your iPhone:
   - If the Quick Setup screen appears, **Step 1 (Add Pairing File)** should already show a green **Paired ✓** badge!
2. **Send the WireGuard config:**
   - Tap **Send Config to WireGuard** (or **Copy Config Instead**).
   - Pick **WireGuard** in the share sheet. WireGuard will open and create a tunnel named **`PinLock`**.
   - Flip the **`PinLock`** switch in WireGuard to **ON** (tap **Allow** if iOS asks permission to add VPN configurations, then enter your passcode).
3. **Grant permissions so background lock works reliably:**
   - Return to **PinLock** and tap **Allow Location Access** (Step 3 of Setup). First pick **Allow While Using App**, then tap **Open Settings → Set to Always** and select **Always** (in **Settings → Apps → PinLock → Location → Always**).
   - If iOS asks *"PinLock would like to find and connect to devices on your local network"*, tap **Allow**.
4. **(Recommended for Travel / Low Signal) Pre-download Offline Support:**
   - In **PinLock → Settings (gear icon) → Offline Mode**, tap **Download Offline Support (~70 MB)** while on Wi-Fi/cellular.
   - *(Once downloaded and locked at least once after a reboot, your pinned GPS stays active even with zero cell signal!)*

---

## Everyday Usage (Completely Wireless!)

1. Make sure **PinLock** is switched **ON** inside the **WireGuard** app.
2. Open **PinLock**—the map opens centered near your current location. You can:
   - **Tap once** anywhere on the map to place a pin *(quick double-tap or one-finger drag-zoom safely zooms the map without accidentally dropping a pin)*.
   - **Search** at the top with live autocomplete suggestions.
   - Use the **floating buttons on the right** to switch **Map Style (Standard / Hybrid / Satellite)**, **Jump to Locked Pin**, or **Recenter** on your live/current GPS.
   - Tap **`#`** to enter or paste coordinates, or **`★`** for **Saved Places**.
3. Tap **Lock Location Here**.
4. Wait 1–3 seconds for the green **Location Locked** pill + toast notification.
5. Verify in **Apple Maps** or **Google Maps**, then **unplug USB (if connected), switch apps, or lock your screen**—your location stays pinned until you tap **Reset**!

### How Offline Mode Works
- **Works with zero signal:** Once locked, everything runs locally on `127.0.0.1` inside your phone, so you will stay pinned underground (subways/tunnels), in buildings with poor reception, on flights, or in Airplane Mode (as long as WireGuard stays ON).
- **Signal flickers:** PinLock detects cellular/Wi-Fi drops automatically and reconnects the loopback tunnel within ~1 second if iOS interrupts it.
- **Note on map search offline:** Searching by street name requires internet, so while offline pick a **Saved Place (`★`)**, enter **Coordinates (`#`)**, or tap the map.
- **What WILL reset your location:**
  1. Tapping **Reset** in PinLock
  2. Swiping **PinLock** closed in the iOS App Switcher (keep it open in background!)
  3. Turning **WireGuard** off (or turning on a different VPN)
  4. Restarting/rebooting your iPhone *(reopen PinLock after rebooting and lock again; only the first lock after a phone restart needs brief internet to re-verify Developer Mode with Apple)*

---

## How to Turn Off PinLock Completely

To make sure PinLock is 100% turned off (not just unlocked) and using zero battery or background location:

1. **Open PinLock and tap `Reset`** — wait until the top status pill says **Real GPS** so iOS cleanly restores your real location before shutting down the tunnel.
2. **Close PinLock from the App Switcher** — swipe up from the bottom of your screen to open the App Switcher and swipe **PinLock** up to close it (stops background keep-alive).
3. **Turn off WireGuard** — open the **WireGuard** app and flip the **PinLock** switch **OFF**.

> **Tip after long-distance teleports (e.g., jumping to another country and resetting back):** PinLock primes your real area and flushes iOS's location simulation on Reset, so your real GPS returns automatically. If your iPhone is deep indoors with weak GPS reception and Apple Maps / Find My takes a moment to acquire a fresh fix, toggle **Airplane Mode ON for 5 seconds then OFF**, or step near a window. You can also turn WireGuard back **ON** and tap **PinLock → Settings (gear icon) → Force Reset GPS to Real Location**.

---

## Complete Uninstallation Guide (iPhone & PC)

### On Your iPhone

1. **Reset your location first:** While **WireGuard → PinLock** is still **ON**, open **PinLock** and tap **Reset** (or **Settings → Force Reset GPS to Real Location**), and wait for **Real GPS**.
2. **Remove the WireGuard tunnel:** Open the **WireGuard** app, swipe left on **PinLock**, and tap **Delete**. *(Optionally delete the WireGuard app from your Home Screen if you do not use it for anything else.)*
3. **Delete the PinLock app:** Long-press **PinLock** on your Home Screen → **Remove App → Delete App**. *(This also erases the internal pairing file, saved places, and cached offline image inside PinLock.)*
4. **Remove the developer profile:** Open iPhone **Settings → General → VPN & Device Management**, tap your burner Apple ID email under *Developer App*, and tap **Remove** / **Delete Apps** if still shown.
5. *(Optional)* Delete any backup `PinLock.rppairing` or `PinLock.conf` files you saved inside the iPhone **Files** app.
6. *(Optional)* Turn off **Developer Mode** in **Settings → Privacy & Security → Developer Mode** → toggle **OFF** and restart your iPhone.

### On Your PC (Windows & macOS)

- **Windows:**
  1. Delete **`PinLock.ipa`**, **`PinLock-Setup.exe`**, and any backup **`PinLock.rppairing`** file from your Downloads / PinLock folder (and empty the Recycle Bin if you want `PinLock.rppairing` permanently erased).
  2. *(Optional)* Open **iLoader** → click **Sign Out** (or delete stored pairing/settings in iLoader), then uninstall **iLoader** and **Apple Devices** via Windows **Settings → Apps → Installed apps**.
- **macOS:**
  1. Move **`PinLock.ipa`**, **`PinLock-Setup-macOS`**, and any backup **`PinLock.rppairing`** file to **Trash** (and empty Trash).
  2. *(Optional)* Sign out inside **iLoader**, quit **iLoader**, and move **`iLoader.app`** from Applications to Trash.

---

## Weekly 7-Day Refresh (10 Seconds, Nothing to Re-Configure!)

Because apps signed with a **free** Apple ID expire after **7 days** (PinLock will crash immediately on launch when expired):

1. Plug your iPhone into your PC via USB (once a week, *before* or *after* the 7 days are up).
2. Open **iLoader → Import IPA → `PinLock.ipa`** (same burner Apple ID).
3. Done! **Do not uninstall PinLock first**—re-installing over the top keeps your pairing file, WireGuard tunnel, offline image, and saved places intact.

> *(If you ever see `"No longer available"` or immediate crash on launch after 7 days, just run Step 2 above—do NOT delete PinLock or your saved places/pairing will be erased.)*

---

## Troubleshooting & Error Fixes

### Installing & Setup Errors (PC / USB)

| What You See | Cause | Exact Fix |
| :--- | :--- | :--- |
| **`iLoader` says `No devices found` or `PinLock-Setup` says `No iPhone detected over USB`** | Windows doesn't have Apple USB drivers running, iPhone isn't unlocked/trusted, or another Apple USB app is grabbing the port. | 1. Install/open **Apple Devices** (Microsoft Store) once while the iPhone is plugged in.<br>2. Unlock the iPhone and tap **Trust This Computer?** → enter passcode.<br>3. Run only **one** iPhone/USB management app at a time (close other device managers or iTunes first).<br>4. Try a different USB port or cable (must transfer data, not charge-only). |
| **`Could not talk to Apple's USB service (usbmuxd)`** | Apple Mobile Device Service / Apple Devices driver is missing or stopped on Windows. | Install **Apple Devices** from the Microsoft Store, launch it once so the driver initializes, then close it and re-run `PinLock-Setup.exe`. |
| **`Developer Mode is OFF on this iPhone`** | iOS requires Developer Mode enabled to mount the developer location service. | On your iPhone: **Settings → Privacy & Security → Developer Mode → ON** → Restart phone → Unlock → tap **Turn On** → run `PinLock-Setup.exe` again.<br>*(Running `PinLock-Setup.exe` once already forces the Developer Mode menu to appear in Settings if it was hidden!)* |
| **`Untrusted Developer` when opening PinLock on iPhone** | iOS blocks newly sideloaded free-account apps until you trust your burner Apple ID profile. | Open iPhone **Settings → General → VPN & Device Management** → tap your burner email → tap **Trust** → confirm **Trust**. |
| **iLoader fails with Anisette / Server error** | Default Anisette server is temporarily busy. | Inside **iLoader → Settings → Anisette Server**, switch from `Jkcoxson` to **`iloader`** or **`StikStore`** and retry **Import IPA**. |
| **iLoader says maximum 3 apps / App IDs reached** | Free Apple IDs only allow **3 sideloaded apps** active at a time. | Delete unused sideloaded apps from your iPhone, or use a fresh free burner Apple ID in iLoader. *(Using **Import IPA** directly means PinLock is only 1 app total!)* |
| **Windows Defender says `"Windows protected your PC"`** | Unsigned open-source `.exe` downloaded from GitHub triggers Windows SmartScreen. | Click **More info → Run anyway** (or build `pinlock-cli` from source with Rust yourself). |
| **`PinLock app was not found` in `PinLock-Setup.exe`** | `PinLock-Setup.exe` was run before `PinLock.ipa` finished installing, or the developer profile wasn't trusted yet. | Install `PinLock.ipa` with **iLoader**, trust it in iPhone Settings, then double-click `PinLock-Setup.exe` again (or manually import the saved `PinLock.rppairing` via the iPhone Files app inside **PinLock → Settings**). |

---

### Connection & Location Lock Errors (In PinLock App)

| What You See | Cause | Exact Fix |
| :--- | :--- | :--- |
| **`Open the WireGuard app and make sure PinLock is switched ON`** / `Timed out connecting to 10.7.0.1` | The WireGuard tunnel is OFF, another VPN is active, or an older PinLock WireGuard config (`10.7.0.2/24`) is still loaded. | 1. Open **WireGuard** → switch **PinLock** **ON**.<br>2. If upgrading from an older version, **delete the old PinLock tunnel** in WireGuard, then go to **PinLock → Settings → Send Config to WireGuard** (`10.7.0.2/30` subnet) and switch it ON. |
| **`Cannot connect` or hangs while connecting on first launch** | iOS **Local Network** permission was denied or never accepted for PinLock. | Open iPhone **Settings → Apps → PinLock** (or Privacy & Security → Local Network) → switch **Local Network** **ON**. Also toggle WireGuard OFF and back ON. |
| **`Lockdown TLS start_session failed: BrokenPipe (code 32)`** / yellow *"Legacy Lockdown File"* badge | On iOS 26.4 / 27+, Apple blocks legacy `.mobiledevicepairing` files over VPN tunnels. | Do **not** import an old `.mobiledevicepairing` file. Run **`PinLock-Setup.exe`** over USB to generate and push an iOS 27 **`.rppairing`** file instead. |
| **`Couldn't download offline support` / `Personalized DDI` error after rebooting phone** | After a full iPhone restart, iOS needs internet once to ask Apple for a personalized ticket for the Developer Disk Image. | Connect your iPhone to Wi-Fi or cellular (not Airplane Mode), open **PinLock → Settings → Download Offline Support (~70 MB)**, then lock once. Afterward it works offline again! |
| **Status pill shows `Reconnecting…` when signal changes** | Normal! Cell signal switched or iOS paused the local socket briefly. | Wait 1–3 seconds—PinLock reconnects automatically over the local WireGuard tunnel. Only if it still fails after several tries, check that WireGuard is still ON. |
| **GPS resets to real location when screen locks or after 1–2 minutes** | Background Location wasn't set to **Always**, WireGuard was turned off, or PinLock was swiped closed. | 1. iPhone **Settings → Apps → PinLock → Location →** choose **Always** (and leave Precise Location ON).<br>2. Do **not** swipe PinLock away in the App Switcher.<br>3. Make sure **Low Power Mode** isn't killing WireGuard, or reopen PinLock once. |
| **Apple / Google Maps shows real GPS right after PinLock says `Location Locked`** | Another app cached real GPS just before locking, OR old WireGuard tunnel is conflicting. | Force-quit Apple Maps / Google Maps and reopen it, **or** tap **Reset** and **Lock Location Here** again. Check **Settings → Advanced & Diagnostics → Diagnostic Logs** if it persists. |
| **Location stays stuck or blank on my own iPhone after resetting from far away** | iOS CoreLocation cached the far-away coordinates indoors while waiting for real GPS satellites, or PinLock was closed / WireGuard was turned off before Reset finished clearing. | 1. Make sure **WireGuard → PinLock** is switched **ON**, open **PinLock → Settings (gear icon)**, and tap **Force Reset GPS to Real Location**.<br>2. Wait until the top pill says **Real GPS** before turning WireGuard OFF or swiping PinLock closed.<br>3. If your iPhone is indoors, toggle **Airplane Mode ON for 5 seconds then OFF** (or step near a window) so iOS drops the stale cache and locks onto a fresh real fix. |

---

### How to Grab Diagnostic Logs (If Something Unexpected Happens)
Open **PinLock → Settings (gear icon) → Advanced & Diagnostics → Copy Diagnostic Logs** (button turns green when copied) and share or inspect them when troubleshooting. *(Diagnostic logs contain no passwords or pairing keys.)*

---

## Project Layout (For Developers)

- [rust-core/](rust-core) — Static Rust library (`pinlock_core`) with WireGuard `boringtun` UDP packet reflector (`10.7.0.2 ↔ 10.7.0.1`), Remote Pairing TLS-PSK CDTunnel + RSD client, DDI downloader/mounter, and fast offline-resilient reconnect supervisor.
- [ios-app/](ios-app) — SwiftUI + MapKit iOS 17–27 app (`@Observable`, iOS 26 Liquid Glass with Material fallbacks, silent audio + background location keep-alive, `NWPathMonitor`, Bonjour discovery, onboarding & self-service settings).
- [pinlock-cli/](pinlock-cli) — Cross-platform USB companion tool (**`PinLock-Setup`**) for Windows & macOS: verifies Developer Mode, pairs via Remote Pairing over USB, auto-pushes `rp_pairing.plist` into PinLock via `HouseArrest`/`AFC`, and provides CLI location tests.
- [.github/workflows/build-ipa.yml](.github/workflows/build-ipa.yml) — Automated cloud CI compiling `PinLock.ipa`, `PinLock-Setup.exe`, and `PinLock-Setup-macOS`, running unit tests, and publishing GitHub Releases on `v*` tags.
