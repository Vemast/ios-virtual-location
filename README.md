# PinLock — Untethered iOS Virtual Location (iOS 17–27)

PinLock lets you set your iPhone's system-wide GPS location to any point on Earth—**without keeping your iPhone plugged into a PC**—until you tap **Reset**.

- **100% Free & Open Source:** Uses a free Apple ID + the free **[Clash Mi](https://apps.apple.com/app/clash-mi/id6744321968)** App Store app (with **[WireGuard](https://apps.apple.com/app/wireguard/id1441195209)** selectable as a fallback) + automated GitHub Actions builds (you can inspect every line of code).
- **Works Untethered & Offline (With Clash Mi):** Uses Clash Mi's native Layer-3 loopback TUN (`10.7.0.1` or `198.19.0.1`) so your iPhone stays pinned wirelessly **with zero web traffic proxied**, activates **offline (SOS / Airplane Mode / subways)** once Apple's Developer Image is mounted after a boot, and works on **cellular data**.
- **1-Click Setup (Windows & macOS):** Double-click **`PinLock-Setup.exe`** on Windows or **`PinLock-Setup.app`** inside **`PinLock-Setup-macOS.dmg`** on Mac (Apple Silicon & Intel) over USB — it pairs and pushes the pairing file directly inside PinLock with no emailing or digging through folders.

**Quick Jump:** [Privacy & Safety](#privacy--safety-read-before-starting) · [What You Need](#what-you-need-before-starting) · [First-Time Setup](#step-by-step-first-time-setup-5-minutes) · [Everyday Usage](#everyday-usage-completely-wireless) · [Offline & Network Guide](#how-offline-mode-works-clash-mi-vs-wireguard) · [Disclaimers](#important-disclaimers--common-misconceptions) · [Turn Off PinLock](#how-to-turn-off-pinlock-completely) · [Uninstall Guide](#complete-uninstallation-guide) · [7-Day Refresh](#weekly-7-day-refresh-free-apple-ids-only--10-seconds-nothing-to-re-configure) · [Troubleshooting](#troubleshooting--error-fixes) · [Diagnostic Logs](#how-to-grab-diagnostic-logs-if-something-unexpected-happens)

---

## Privacy & Safety (Read Before Starting)

- **Apple ID for sideloading (Main or Burner — your choice):** Using your **main Apple ID** is perfectly fine, and a burner Apple ID is **not required**. Creating a separate free Apple ID is purely optional if you prefer not to sign into sideloading tools with your primary iCloud account. *(Either way, do **not** log out of your main Apple ID in iPhone Settings—you only sign in inside your sideloading tool on PC.)*
- **Your pairing file stays on your computer and iPhone:** PinLock Setup (`PinLock-Setup.exe` / `PinLock-Setup-macOS.dmg`) creates a unique `PinLock.rppairing` file cryptographically tied to your iPhone and copies it into PinLock over USB, where PinLock moves it into private app storage (hidden from the Files app and excluded from backups). **Never share or upload your `.rppairing` file anywhere.**
- **No external VPN servers:** PinLock's **Clash Mi** YAML sets `dns.enable: false`, `route-address: [10.7.0.1/32]`, and `MATCH,DIRECT` — only the single loopback IP enters Clash Mi's tunnel, and zero internet traffic leaves your device through any remote server. *(If you choose **WireGuard** instead, it likewise loops only `10.7.0.1/32` to `127.0.0.1` inside your phone.)*

---

## What You Need Before Starting

1. **iPhone** running **iOS 17 through iOS 27** (including iOS 26.4+ and iOS 27).
2. **Windows 10/11 PC or Mac (macOS 12+, Apple Silicon or Intel)** — needed once for ~5 minutes to install & pair; with a free Apple ID, also needed once every 7 days for a 10-second app refresh (paid Apple Developer accounts last 1 year).
3. **USB data cable** connecting your iPhone to your computer (charging-only cables won't work).
4. **An Apple ID** (your **main Apple ID works perfectly fine** — a burner Apple ID is optional; 2FA enabled on a phone number/device so Apple allows free developer signing).
5. **Free software:**
   - **On iPhone:** Install **[Clash Mi](https://apps.apple.com/app/clash-mi/id6744321968)** from the App Store *(recommended free & open-source [`KaringX/clashmi`](https://github.com/KaringX/clashmi) loopback TUN app — activates even offline in SOS/Airplane Mode and works on cellular)*. **[WireGuard](https://apps.apple.com/app/wireguard/id1441195209)** is also supported and selectable inside PinLock as a fallback, though WireGuard refuses to activate without internet and often fails on cellular data.
   - **On Windows PC only (if Apple USB drivers aren't already installed):** Install **[Apple Devices](https://apps.microsoft.com/detail/9NP83LWLPZ9K)** (or iTunes) from the Microsoft Store so Windows can talk to your iPhone over USB *(skip on macOS, or on Windows if you already have Apple Devices or iTunes working)*.
   - **On PC or Mac (optional sideloader choice):** Download **[iLoader](https://github.com/nab138/iloader/releases)** (recommended free, simple tool to install `PinLock.ipa`, though **not required** — any iOS IPA sideloader such as Sideloadly, AltStore, SideStore, or Xcode works too).

---

## Step-by-Step First-Time Setup (~5 Minutes)

### Step 1: Prepare Your iPhone

1. Install **[Clash Mi](https://apps.apple.com/app/clash-mi/id6744321968)** from the App Store on your iPhone *(recommended; if you prefer **[WireGuard](https://apps.apple.com/app/wireguard/id1441195209)** or another loopback VPN, you can select it inside PinLock Step 2 or **Settings → Loopback VPN App**)*.
2. Turn on **Developer Mode** on your iPhone:
   - Open **Settings → Privacy & Security → Developer Mode** → toggle **ON**.
   - Tap **Restart**. After the iPhone boots back up, unlock it and tap **Turn On** on the popup (enter your passcode).
   - *(Don't see "Developer Mode" in Settings? Don't worry—Step 4's `PinLock-Setup` will automatically reveal it on your iPhone and tell you.)*

---

### Step 2: Download PinLock Files on Your Computer

Open **[Releases](../../releases)** on this GitHub repository (click the latest release) and download **2 files**:

1. **`PinLock.ipa`** *(for everyone)*
2. Pick your computer's 1-click setup installer:
   - **Windows:** **`PinLock-Setup.exe`**
   - **macOS (Apple Silicon & Intel):** **`PinLock-Setup-macOS.dmg`**

Put **`PinLock.ipa`** and your installer in your `Downloads` or a `PinLock` folder.

> *(Alternative if you want the absolute newest commit instead of a tagged release: open the **Actions** tab → click the top green **Build PinLock IPA** run → download **PinLock-ipa** and **PinLock-Setup-windows** or **PinLock-Setup-macOS** and unzip them.)*

---

### Step 3: Install `PinLock.ipa` onto Your iPhone (Using iLoader or Any Sideloader)

*(The steps below use **iLoader** because it is free and straightforward, though it isn't mandatory—any IPA sideloader such as Sideloadly, AltStore, SideStore, or Xcode works too.)*

1. Run only **one** iPhone/USB management app at a time on your computer (close iTunes, Apple Devices, Finder sync windows, or any other sideloading/device manager before using iLoader or `PinLock-Setup`).
2. *(Windows only)* If you just installed **Apple Devices** from the Microsoft Store (skip on macOS, or on Windows if Apple USB drivers were already installed), open it once, plug in your iPhone via USB, unlock the iPhone, and tap **Trust This Computer**, then close it. On macOS, simply plug in via USB, unlock your iPhone, and tap **Trust** if prompted.
3. Open **iLoader** on your PC (or your chosen sideloader).
4. Click **Apple ID** (top-left) and sign in with your **Apple ID** — your **main Apple ID works fine**, or use an optional separate free Apple ID (complete any 2FA code prompt).
5. In **Devices**, make sure your iPhone shows up (if it says *No devices found*, click **Refresh** or see [Troubleshooting](#troubleshooting--error-fixes) below).
6. Click **Import IPA** and select **`PinLock.ipa`**.
   - Wait until iLoader says installation succeeded.
7. Trust PinLock on your iPhone:
   - Open iPhone **Settings → General → VPN & Device Management**.
   - Tap your signing Apple ID email under *Developer App*.
   - Tap **Trust "..." → Trust** (enter your passcode if asked).

---

### Step 4: Run 1-Click `PinLock-Setup` (Pairs & Installs Into PinLock Automatically)

Keep your iPhone **plugged in via USB and unlocked on the Home Screen**:

- **On Windows:** Double-click **`PinLock-Setup.exe`**.
  - *(If Windows Defender SmartScreen says "Windows protected your PC", click **More info → Run anyway**.)*
- **On macOS (Apple Silicon & Intel):**
  1. Double-click **`PinLock-Setup-macOS.dmg`**, then drag **`PinLock-Setup.app`** into **Applications**.
  2. Double-click **`PinLock-Setup.app`** — it opens Terminal automatically and runs setup.
  - *(If macOS Gatekeeper says it cannot be verified: click **Done/Cancel**, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to `PinLock-Setup.app`, then confirm **Open**.)*

**What `PinLock-Setup` does automatically:**
1. Connects to your iPhone over USB and verifies Developer Mode is **ON**.
2. Detects the installed PinLock app on your iPhone.
3. Generates a fresh iOS 17–27 **Remote Pairing** file (tap **Allow** / **Trust** and enter your iPhone passcode if iOS prompts!).
4. Pushes the pairing file directly into PinLock's internal storage and verifies the byte count.
5. Saves an extra backup copy (`PinLock.rppairing`) next to `PinLock-Setup.exe` on Windows, or inside your `~/Downloads` folder on macOS (readable only by your user account).

Wait until you see **`ALL DONE!`** before pressing **Enter** and unplugging the USB cable.

> *(Manual fallback: if auto-push ever says PinLock wasn't found, send the backup `PinLock.rppairing` to the iPhone's **Files** app—via iCloud Drive / email / AirDrop—then open **PinLock → Settings (gear icon) → Import Pairing File (.rppairing)**.)*

---

### Step 5: Finish Inside PinLock & Clash Mi (~1 Minute, No PC Needed)

1. **Open PinLock** on your iPhone:
   - If the Quick Setup screen appears, **Step 1 (Add Pairing File)** should already show a green **Paired ✓** badge!
2. **Send the Clash Mi profile (Recommended — or pick WireGuard):**
   - **With Clash Mi (Recommended):**
     1. In **Step 2**, keep **Clash Mi** selected and tap **Import Directly into Clash Mi** *(opens Clash Mi automatically via a local `127.0.0.1` config link — Step 2 turns green once sent)*.
     2. *(Fallback if needed:* tap **Save .yaml to Files Instead** → pick **Save to Files** → open **Clash Mi → Profiles → `+` → Import** and choose `PinLock-ClashMi.yaml`.)*
     3. When asked how to apply overrides/overwrite, pick **No Overwrite** (or disable profile overwrite in Clash Mi settings) so Clash Mi keeps the `tun.loopback-address` rules intact.
     4. Select the **`PinLock`** profile and flip the main switch in **Clash Mi** to **ON** (tap **Allow** if iOS asks permission to add VPN configurations, then enter your passcode).
   - **Optional WireGuard fallback:** Switch the Step 2 selector to **WireGuard**, tap **Send Config to WireGuard**, import `PinLock` into WireGuard, and flip it **ON** *(note: WireGuard requires active Wi-Fi to turn ON and often fails on cellular).*
3. **Grant permissions so background lock works reliably:**
   - Return to **PinLock** and tap **Allow Location Access** (Step 3 of Setup). First pick **Allow While Using App** *(this already works while PinLock stays open on screen)*; for background locking after you lock your screen or switch apps, **Always** is strongly recommended (**Open Settings → Set to Always** in **Settings → Apps → PinLock → Location → Always**).
   - If iOS asks *"PinLock would like to find and connect to devices on your local network"*, tap **Allow**.
4. **(Optional — Recommended Before Going Offline) Pre-cache Offline Support (~70 MB):**
   - In **PinLock → Settings (gear icon) → Download Offline Support (~70 MB)**, tap **Get** while on Wi-Fi or cellular.
   - *(Once mounted once after an iPhone reboot — which needs brief internet once to verify with Apple — having this ~70 MB image cached lets **Clash Mi** start and lock locations completely offline in SOS, Airplane Mode, or subways!)*

---

## Everyday Usage (Completely Wireless!)

1. Make sure **PinLock** is switched **ON** inside **Clash Mi** (or **WireGuard** if you chose the fallback).
2. Open **PinLock**—the map opens centered near your current location. You can:
   - **Tap once** anywhere on the map to place a pin *(quick double-tap or one-finger drag-zoom safely zooms the map without accidentally dropping a pin)*.
   - **Search** at the top with live autocomplete suggestions. You can also paste **coordinates** (`40.758, -73.9855`, `40°45'28.8"N 73°59'07.8"W`, …) or a **Google Maps / Apple Maps link**, including share links like `maps.app.goo.gl/…`. Coordinates work offline.
   - Tap **Last Pin** at the bottom to jump back to the last place you locked (for example after a reboot or the weekly re-sign), then choose whether to lock it. Long-press it to forget it.
   - Use the **floating buttons on the right** to open the **Map Type menu** (`Standard`, `Hybrid`, or `Satellite`), **Jump to Locked Pin**, or **Recenter** on your live/current GPS.
   - Tap **`×`** on a selected pin card to dismiss the temporary pin and collapse the bottom bar, or tap **`★`** for **Saved Places**.
3. Tap **Lock Location Here**. If Clash Mi (or WireGuard) is off, PinLock says so right away instead of timing out.
4. Wait 1–3 seconds for the green **Location Locked** pill + toast notification. The first time, PinLock asks to send notifications so it can **alert you if the lock drops** in the background, if PinLock is closed while locked, and the day before a free Apple ID signature expires.
5. Not sure something is set up right? Open **Settings → Setup Check** for a live checklist (pairing file, tunnel, connection, background location, alerts, signature expiry, offline support) with a fix button for each item.
6. Verify in **Apple Maps** or **Google Maps**, then **unplug USB (if connected), switch apps, or lock your screen**—your location stays pinned until you tap **Reset**!

### How Offline Mode Works (Clash Mi vs. WireGuard)
- **Why Clash Mi is recommended:** Unlike the official WireGuard iOS app, **Clash Mi** uses a native Mihomo TUN (`loopback-address`) that reflects `10.7.0.1` directly inside Clash Mi's VPN extension — **without** running a UDP Noise server inside PinLock (`127.0.0.1:51820`) and **without** blocking activation when there is no internet.
- **How offline & cellular mode work in Clash Mi:**
  - **Same iPhone boot session (already mounted):** As long as you have locked once since turning on/restarting your iPhone (or mounted the Developer Disk Image on Wi-Fi/cellular), you can turn **Clash Mi ON**, lock new pins, move pins, and tap **Reset** completely offline — in **SOS / no service**, **Airplane Mode**, **subways**, and standard Wi-Fi!
  - **Using PinLock away from Wi-Fi (Cellular Data workaround):** On iOS 17–27, when **Wi-Fi is OFF** and only **Cellular Data** is active, iOS refuses loopback connections to port `49152` (`Connection refused (os error 61)`). Whenever you are on cellular-only and want to **lock**, **move**, or **reset** your location *(with Clash Mi already ON)*:
    1. Flip **Airplane Mode ON** in Control Center.
    2. In **PinLock**, tap **Lock Location Here**, move your pin, or tap **Reset** *(takes ~1 second)*.
    3. Flip **Airplane Mode OFF** — cellular data returns and your lock or reset holds cleanly.
  - **One-time check after a full iPhone reboot:** If you **restart/reboot** your iPhone, Apple requires brief internet once (Wi-Fi or cellular) to verify the Developer Disk Image ticket with Apple TSS (`gs.apple.com`) before iOS allows simulated locations on that boot. Pre-caching **Offline Support (~70 MB)** in Settings avoids re-downloading 70 MB from GitHub during that step.
  - **Map search offline:** Searching places by street name requires internet, while **Saved Places (`★`)** and tapping the map work without signal.
- **If you choose WireGuard instead:** Official **WireGuard** refuses to activate from **OFF → ON** during SOS / Airplane Mode (`"Please ensure that you are connected to the Internet"`), so the Airplane Mode cellular workaround only works with **Clash Mi**. Switch to **Clash Mi** in **Settings → VPN App** for offline & Airplane Mode support.
- **School / Corporate Wi-Fi (`198.19.0.1`):** Restricted networks sometimes collide with `10.x.x.x` addresses. Open **PinLock → Settings → Advanced & Diagnostics**, switch **Tunnel Subnet** to **School / Enterprise Safe (`198.19.0.1`)**, then re-export `PinLock-ClashMi.yaml` to Clash Mi with **No Overwrite** (or delete the old WireGuard tunnel and re-send `PinLock.conf`). *(PinLock uses `198.19.0.1` instead of `198.18.0.1` to stay clear of Clash Mi's default `198.18.0.1/16` Fake-IP range.)*
- **What WILL reset your location:**
  1. Tapping **Reset** in PinLock
  2. Swiping **PinLock** closed in the iOS App Switcher (keep it open in background!)
  3. Turning **Clash Mi** (or **WireGuard**) off, or turning on a different VPN
  4. Restarting/rebooting your iPhone *(reopen PinLock after rebooting and lock once while online so iOS remounts the Developer Disk Image)*

---

## How to Turn Off PinLock Completely

To make sure PinLock is 100% turned off (not just unlocked) and using zero battery or background location:

1. **Open PinLock and tap `Reset`** *(if you are on cellular-only without Wi-Fi, flip **Airplane Mode ON** for 3 seconds while tapping Reset, then flip it back **OFF**)* — wait until the top status pill says **Real GPS** so iOS cleanly restores your real location before shutting down the tunnel.
2. **Close PinLock from the App Switcher** — swipe up from the bottom of your screen to open the App Switcher and swipe **PinLock** up to close it (stops background keep-alive).
3. **Turn off Clash Mi (or WireGuard)** — open **Clash Mi** (or **WireGuard**) and flip the switch **OFF**.

> **Tip after Reset (anywhere in the world):** PinLock performs a clean GPS reset without injecting old cached coordinates, so iOS returns directly to your real sensors regardless of how far away you pinned. If you are deep indoors and Apple Maps or Find My shows a wide gray circle or waits for a `≤100 m` Wi-Fi/GPS fix, make sure **Wi-Fi** is enabled, tap **Refresh** on the recovery banner, step near a window, or toggle **Airplane Mode ON for 5 seconds then OFF**. You can also turn Clash Mi (or WireGuard) back **ON** and tap **PinLock → Settings (gear icon) → Force Reset GPS**.

---

## Important Disclaimers & Common Misconceptions

- **Keep PinLock & Clash Mi / WireGuard alive:** Your pinned location immediately drops back to real GPS if you swipe **PinLock** closed in the App Switcher, switch **Clash Mi** (or **WireGuard**) **OFF**, restart your iPhone, or let a free 7-day Apple ID signing certificate expire. Set Location permission to **Always** if you want locks to hold while your screen is locked or while using other apps.
- **Clash Mi, Wi-Fi & cellular-only workaround:** **Clash Mi** activates offline in SOS/Airplane Mode once you choose **No Overwrite** on import; however, (1) after a full iPhone reboot, brief internet is needed once so Apple can verify the Developer Disk Image mount, and (2) when **Wi-Fi is OFF** and only **Cellular Data** is active, iOS refuses port `49152` (`os error 61`) — flip **Airplane Mode ON for 3 seconds**, tap **Lock / Reset**, then flip **Airplane Mode OFF**. Official **WireGuard** cannot turn ON without internet, so the Airplane Mode workaround only works with **Clash Mi**.
- **No instant "jump" protection:** PinLock does not simulate travel routes or movement speed. If you lock a pin across cities or countries and then tap **Reset** (or move the pin far away), your GPS jumps thousands of miles in 1 second — which can look unnatural to apps that track travel history.
- **GPS only — not an IP or streaming VPN:** PinLock's Clash Mi YAML (`route-address: 10.7.0.1/32` / `198.19.0.1/32`, `MATCH,DIRECT`) and WireGuard config handle only local Apple pairing traffic inside your own phone. All normal internet traffic still uses your real IP address, so region-locked streaming apps (like **Netflix**) will **not** switch countries. Also, iOS allows only one VPN at a time, so turning on a traditional VPN disconnects PinLock.
- **Stationary pin (motion sensors unchanged):** PinLock overrides system-wide `CoreLocation` GPS coordinates for all apps (including Find My and location-sharing apps like Life360), but hardware motion/pedometer sensors (`CoreMotion`), battery/charging status, and nearby Wi-Fi network names are not spoofed.
- **Wait for `Real GPS` on Reset:** Always wait until the top status pill says **Real GPS** before turning Clash Mi/WireGuard off or closing PinLock. Indoors without satellite reception, iOS can briefly drop to coarse cell accuracy (`>100 m`, causing Find My to wait for a `≤100 m` Wi-Fi/GPS fix) — enable Wi-Fi, tap **Refresh**, move near a window, or toggle Airplane Mode for 5 seconds.
- **Parental locks & MDM restrictions:** iOS **Screen Time** (Content & Privacy Restrictions, Downtime, or App Limits) and supervised/MDM profiles that block app installs, Developer Mode, VPN configurations, or Location Services changes will prevent PinLock from installing or staying active.

---

## Complete Uninstallation Guide

### On Your iPhone

1. **Reset your location first:** While **Clash Mi** (or **WireGuard**) is still **ON**, open **PinLock** and tap **Reset** (or **Settings → Force Reset GPS to Real Location**), and wait for **Real GPS**.
2. **Remove the VPN profile & app:**
   - **Clash Mi:** Open **Clash Mi**, delete the **PinLock** profile (and optionally delete the Clash Mi app if you don't use it for anything else).
   - **WireGuard (if used):** Open **WireGuard**, swipe left on **PinLock**, and tap **Delete** (and optionally delete WireGuard).
3. **Delete the PinLock app:** Long-press **PinLock** on your Home Screen → **Remove App → Delete App**. *(This also erases the internal pairing file, saved places, and cached Developer Disk Image inside PinLock.)*
4. **Remove the developer profile:** Open iPhone **Settings → General → VPN & Device Management**, tap the Apple ID email you used to sign PinLock under *Developer App*, and tap **Remove** / **Delete Apps** if still shown.
5. *(Optional)* Delete any backup `PinLock.rppairing`, `PinLock-ClashMi.yaml`, or `PinLock.conf` files you saved inside the iPhone **Files** app.
6. *(Optional)* Turn off **Developer Mode** in **Settings → Privacy & Security → Developer Mode** → toggle **OFF** and restart your iPhone.

### On Your Computer (Windows & macOS)

- **Windows:**
  1. Delete **`PinLock.ipa`**, **`PinLock-Setup.exe`**, and any backup **`PinLock.rppairing`** file from your Downloads / PinLock folder (and empty the Recycle Bin if you want `PinLock.rppairing` permanently erased).
  2. *(Optional)* If you used **iLoader**, open it → click **Sign Out** (or delete stored pairing/settings), then uninstall your sideloader and **Apple Devices** via Windows **Settings → Apps → Installed apps** if you no longer need them.
- **macOS:**
  1. Move **`PinLock.ipa`**, **`PinLock-Setup-macOS.dmg`**, **`PinLock-Setup.app`** (from Applications), and `~/Downloads/PinLock.rppairing` to **Trash** (and empty Trash).
  2. *(Optional)* Sign out in your sideloader (e.g., **iLoader**) and move it to Trash if you no longer need it.

---

## Weekly 7-Day Refresh (Free Apple IDs Only — 10 Seconds, Nothing to Re-Configure!)

Apps signed with a **free** Apple ID expire after **7 days** (paid Apple Developer accounts last 1 year instead). When a free-signed app is approaching expiry or crashes on launch:

1. Plug your iPhone into your PC via USB (once a week, *before* or *after* the 7 days are up).
2. Open your sideloader (e.g., **iLoader → Import IPA → `PinLock.ipa`**) using the same Apple ID.
3. Done! **Do not uninstall PinLock first**—re-installing over the top keeps your pairing file, Clash Mi / WireGuard profile, cached Developer Disk Image, and saved places intact.

> *(If you ever see `"No longer available"` or immediate crash on launch after 7 days, just run Step 2 above—do NOT delete PinLock or your saved places/pairing will be erased.)*

---

## Troubleshooting & Error Fixes

### Installing & Setup Errors (PC / USB)

| What You See | Cause | Exact Fix |
| :--- | :--- | :--- |
| **`iLoader` says `No devices found` or `PinLock-Setup` says `No iPhone detected over USB`** | Windows doesn't have Apple USB drivers running, iPhone isn't unlocked/trusted, or another Apple USB app is grabbing the port. | 1. Install/open **Apple Devices** (Microsoft Store) once while the iPhone is plugged in.<br>2. Unlock the iPhone and tap **Trust This Computer?** → enter passcode.<br>3. Run only **one** iPhone/USB management app at a time (close other device managers or iTunes first).<br>4. Try a different USB port or cable (must transfer data, not charge-only). |
| **`Could not talk to Apple's USB service (usbmuxd)`** | Apple Mobile Device Service / Apple Devices driver is missing or stopped on Windows. | Install **Apple Devices** from the Microsoft Store, launch it once so the driver initializes, then close it and re-run `PinLock-Setup.exe`. |
| **`Developer Mode is OFF on this iPhone`** | iOS requires Developer Mode enabled to mount the developer location service. | On your iPhone: **Settings → Privacy & Security → Developer Mode → ON** → Restart phone → Unlock → tap **Turn On** → run `PinLock-Setup.exe` again.<br>*(Running `PinLock-Setup.exe` once already forces the Developer Mode menu to appear in Settings if it was hidden!)* |
| **`Untrusted Developer` when opening PinLock on iPhone** | iOS blocks newly sideloaded free-account apps until you trust your signing Apple ID profile. | Open iPhone **Settings → General → VPN & Device Management** → tap your Apple ID email → tap **Trust** → confirm **Trust**. |
| **iLoader fails with Anisette / Server error** | Default Anisette server is temporarily busy. | Inside **iLoader → Settings → Anisette Server**, switch from `Jkcoxson` to **`iloader`** or **`StikStore`** and retry **Import IPA**. |
| **iLoader says maximum 3 apps / App IDs reached** | Free Apple IDs only allow **3 sideloaded apps** active at a time. | Delete unused sideloaded apps from your iPhone, or sign in with a separate free Apple ID in iLoader. *(Using **Import IPA** directly means PinLock is only 1 app total!)* |
| **Windows Defender says `"Windows protected your PC"`** | Unsigned open-source `.exe` downloaded from GitHub triggers Windows SmartScreen. | Click **More info → Run anyway** (or build `pinlock-cli` from source with Rust yourself). |
| **macOS says `"PinLock-Setup.app" Not Opened` / unidentified developer** | Unsigned open-source app downloaded from GitHub triggers macOS Gatekeeper. | Open **System Settings → Privacy & Security** → click **Open Anyway** next to `PinLock-Setup.app` (or right-click → **Open**, or build `pinlock-cli` from source with Rust yourself). |
| **`PinLock app was not found` in `PinLock-Setup`** | Setup ran before `PinLock.ipa` finished installing, or the developer profile wasn't trusted yet. | Install `PinLock.ipa` with your sideloader (e.g. **iLoader**), trust it in iPhone Settings, then run `PinLock-Setup.exe` / `PinLock-Setup.app` again (or manually import `PinLock.rppairing` via the iPhone Files app inside **PinLock → Settings**). |

---

### Connection & Location Lock Errors (In PinLock App)

| What You See | Cause | Exact Fix |
| :--- | :--- | :--- |
| **Clash Mi says `Invalid Clash Yaml file: proxies and proxy-providers not found`** | Clash Mi requires a non-empty `proxies:` section, or an old hand-pasted YAML omitted `Local-Stub`. | Export `PinLock-ClashMi.yaml` straight from **PinLock → Setup / Settings → Send Config to Clash Mi** (which includes the `Local-Stub` entry automatically). |
| **Clash Mi says `LibclashStart failed: ... mapping values are not allowed in this context`** | Copy-pasting into Notes/Files added leading spaces, tabs, smart quotes, or Clash Mi's Overwrite merged a template into the YAML. | 1. Open Clash Mi profile settings and set Overwrite to **No Overwrite**.<br>2. Use **Send Config to Clash Mi** (Share Sheet) instead of copy-pasting via Notes so indentation and spaces stay exact. |
| **WireGuard says `Activation failure: Please ensure that you are connected to the Internet`** | Your iPhone is in SOS / Airplane Mode / no service. Official WireGuard refuses to switch ON from OFF with no internet. | Switch to **Clash Mi** in **PinLock → Settings → VPN App** *(recommended — Clash Mi works in SOS & Airplane Mode after boot mount)*, or connect WireGuard to standard Wi-Fi first. |
| **`Connection refused (os error 61)` or won't lock/reset on Cellular Data** | When Wi-Fi is OFF and only Cellular Data is active, iOS blocks loopback connections to Apple's Remote Pairing port (`49152`). | 1. Make sure **Clash Mi** is selected (**Settings → VPN App**) and switched **ON**.<br>2. Flip **Airplane Mode ON** in Control Center.<br>3. Open **PinLock** and tap **Lock Location Here**, move your pin, or tap **Reset** *(takes ~1s)*.<br>4. Flip **Airplane Mode OFF** — cellular returns and your lock or reset holds. |
| **`Open Clash Mi...` / `Ensure WireGuard is ON...` / `Timed out connecting to 10.7.0.1`** | The Clash Mi / WireGuard tunnel is OFF, Clash Mi wasn't set to **No Overwrite**, another VPN is active, or school/corporate Wi-Fi collides with `10.x.x.x`. | 1. Open **Clash Mi** (recommended) and confirm the `PinLock` profile is selected (with **No Overwrite**) and switched **ON**.<br>2. Make sure **Local Network** permission is ON for PinLock.<br>3. On restricted school/corporate Wi-Fi, open **PinLock → Settings → Advanced & Diagnostics**, switch **Tunnel Subnet** to **School / Enterprise Safe (`198.19.0.1`)**, and re-send the config to Clash Mi (or delete and re-send WireGuard's tunnel).<br>4. If using WireGuard on cellular-only, switch to **Clash Mi** in **Settings → VPN App** and use the 3-second Airplane Mode flip above. |
| **`Cannot connect` or hangs while connecting on first launch** | iOS **Local Network** permission was denied or never accepted for PinLock. | Open iPhone **Settings → Apps → PinLock** (or Privacy & Security → Local Network) → switch **Local Network** **ON**. Also toggle Clash Mi / WireGuard OFF and back ON. |
| **`Lockdown TLS start_session failed: BrokenPipe (code 32)`** / yellow *"Legacy Lockdown File"* badge | On iOS 26.4 / 27+, Apple blocks legacy `.mobiledevicepairing` files over VPN tunnels. | Do **not** import an old `.mobiledevicepairing` file. Run **`PinLock-Setup.exe`** / **`PinLock-Setup.app`** over USB to generate and push an iOS 27 **`.rppairing`** file instead. |
| **`Couldn't download Developer Disk Image` / `Personalized DDI` error after rebooting phone** | After a full iPhone restart, iOS needs brief internet once to ask Apple for a personalized ticket for the Developer Disk Image before offline mode can resume. | Connect your iPhone to Wi-Fi or cellular once, tap **PinLock → Settings → Download Offline Support (~70 MB)** if not already cached, and lock once. Afterward Clash Mi works offline again until the next reboot! |
| **Status pill shows `Reconnecting…`** | Network changed or iOS paused the local tunnel briefly. | Wait 1–3 seconds while Clash Mi (or WireGuard) reconnects. If it keeps failing, open Clash Mi / WireGuard and confirm the tunnel is still **ON**. |
| **GPS resets to real location when screen locks or after 1–2 minutes** | Background Location wasn't set to **Always**, Clash Mi / WireGuard was turned off, or PinLock was swiped closed. | 1. iPhone **Settings → Apps → PinLock → Location →** choose **Always** (and leave Precise Location ON).<br>2. Do **not** swipe PinLock away in the App Switcher.<br>3. Check that **Low Power Mode** isn't killing background tasks, or reopen PinLock once. |
| **Apple / Google Maps shows real GPS right after PinLock says `Location Locked`** | Another app cached real GPS just before locking, or old VPN tunnel is conflicting. | Force-quit Apple Maps / Google Maps and reopen it, **or** tap **Reset** and **Lock Location Here** again. Check **Settings → Advanced & Diagnostics → Diagnostic Logs** if it persists. |
| **Location stays blank, gray, or frozen indoors after tapping Reset** | When simulation clears indoors, `locationd` rebuilds Wi-Fi positioning and can temporarily fall back to coarse cell accuracy (`>100 m`, which Find My pauses on until a `≤100 m` fix arrives), or PinLock was closed before Reset finished. | 1. Ensure **Wi-Fi** is ON and tap **Refresh** if PinLock shows the indoor recovery banner.<br>2. If Find My/Maps still waits indoors, toggle **Airplane Mode ON for 5 seconds then OFF** or step near a window.<br>3. If PinLock was closed early, turn **Clash Mi** (or **WireGuard**) back **ON** and tap **PinLock → Settings (gear icon) → Force Reset GPS**, waiting for **Real GPS** before turning the tunnel OFF. |

---

### How to Grab Diagnostic Logs (If Something Unexpected Happens)
Open **PinLock → Settings (gear icon) → Advanced & Diagnostics → Copy Diagnostic Logs** (button turns green when copied) and share or inspect them when troubleshooting. *(Diagnostic logs contain no passwords or pairing keys, and locked coordinates are rounded to ~100 m.)*

---

## Project Layout (For Developers)

- [rust-core/](rust-core) — Static Rust library (`pinlock_core`) with **Clash Mi** Mihomo loopback YAML generator + WireGuard `boringtun` UDP packet reflector (`10.7.0.2 ↔ 10.7.0.1` / `198.19.0.2 ↔ 198.19.0.1`), Remote Pairing TLS-PSK CDTunnel + RSD client, DDI downloader/mounter, and automatic reconnect supervisor.
- [ios-app/](ios-app) — SwiftUI + MapKit iOS 17–27 app (`@Observable`, iOS 26 Liquid Glass with Material fallbacks, silent audio + background location keep-alive, `NWPathMonitor`, Bonjour discovery, onboarding & self-service settings).
- [pinlock-cli/](pinlock-cli) — Cross-platform USB companion tool (**`PinLock-Setup.exe`** for Windows & Universal **`PinLock-Setup-macOS.dmg`** for Apple Silicon/Intel Macs): verifies Developer Mode, pairs via Remote Pairing over USB, auto-pushes `rp_pairing.plist` into PinLock via `HouseArrest`/`AFC`, and provides CLI location tests.
- [.github/workflows/build-ipa.yml](.github/workflows/build-ipa.yml) — Automated cloud CI compiling `PinLock.ipa`, `PinLock-Setup.exe`, and `PinLock-Setup-macOS.dmg`, running unit tests, and publishing GitHub Releases on `v*` tags.

---

## Contributing & License

Pull requests and bug reports are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) for local build/test instructions, [.github/ISSUE_TEMPLATE](.github/ISSUE_TEMPLATE) for bug/feature templates, and [SECURITY.md](SECURITY.md) for security reporting. Licensed under the [MIT License](LICENSE).
