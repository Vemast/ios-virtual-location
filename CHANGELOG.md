# Changelog

## Unreleased

### Quality of Life
- **Lock Alerts:** A notification tells you when a lock drops while PinLock is in the background (after a short grace period for quick reconnects), when it comes back, and when PinLock is closed while locked. Permission is requested after your first successful lock.
- **Signing Expiry Warnings:** PinLock reads the expiry date of the free Apple ID signature from its embedded provisioning profile, warns in the app during the last 2 days, and schedules reminders 24 hours and 2 hours before it stops opening.
- **Instant "Clash Mi Is Off" Check:** Before locking, PinLock checks (without sending anything) whether traffic to the tunnel IP would go through the loopback VPN. If not, it says so immediately with **Open Clash Mi** and **Try Anyway** buttons instead of timing out, and the reconnecting banner explains when the VPN was turned off.
- **Last Pin:** The last locked place is remembered across launches and shown at the bottom of the map. Tap it to move the pin there, then lock when you're ready.
- **Coordinates & Map Links in Search:** Paste decimal or degrees-minutes-seconds coordinates, Google Maps links, Apple Maps links, `geo:` links, or share-sheet text containing a short link. Coordinates work offline.
- **Setup Check:** A live checklist in Settings covering the pairing file, tunnel, connection test, background location, alerts, signature expiry, and offline support, each with a one-tap fix.
- **Tests:** Added a Swift Testing unit test target (`ios-app/Tests/PinLockTests`) for coordinate/link parsing, provisioning-profile parsing, lock-drop alerts, and tunnel route classification.

### Security & Performance Audit
See [SECURITY_AUDIT.md](SECURITY_AUDIT.md) for full details.
- **Private Key Storage:** Pairing records, WireGuard keys, config, and the Developer Disk Image cache moved from the user-visible `Documents/PinLockData` folder (Files app / Finder file sharing) to private `Application Support/PinLockData`, written atomically with `0600` permissions and excluded from backups. Existing installs migrate automatically on first launch (keys preserved), and pairing files pushed by `PinLock-Setup` are validated, installed privately, and removed from Documents.
- **Safer Setup Backups:** `PinLock-Setup` writes `PinLock.rppairing` with owner-only permissions.
- **Verified DDI Downloads:** Developer Disk Image files are streamed to disk (no 70 MB in-memory buffer), time out instead of hanging, are size-capped, serialized, and verified against `BuildManifest.plist` SHA-384 digests; a corrupt cache is purged and re-downloaded automatically.
- **Hardening:** WireGuard reflector only trusts authenticated peers, WireGuard config copies are local-only and expire after 2 minutes, pairing-file imports are capped at 1 MB, FFI pointer functions are marked `unsafe`, and diagnostic logs round coordinates.
- **CI Supply Chain:** Read-only `GITHUB_TOKEN` by default, `persist-credentials: false`, SHA-pinned actions, committed `Cargo.lock` with `--locked` builds, and a new `cargo audit` job.
- **Smoother Map Panning:** Gesture bookkeeping no longer invalidates the whole SwiftUI view tree on every camera frame.

## v1.0.6

### Highlights
- **Streamlined Settings Hub:** Reorganized Settings into 3 clean sections (`Status`, `Connection`, `Tools & Guides`) with dedicated **Disclaimers & Reminders** and **Help & FAQ** sub-pages instead of long inline paragraphs.
- **1-Tap Direct Clash Mi Import:** Added an on-device `127.0.0.1` HTTP server + `clashmi://install-config` deep-link opener (**Import Directly into Clash Mi**), plus a **Save .yaml to Files** fallback since Clash Mi does not register in the iOS Share Sheet like WireGuard.
- **Cellular-Only `os error 61` Guidance:** Added automatic detection and clear in-app / FAQ / README instructions for iOS cellular-only blocking on port `49152` (flip **Airplane Mode ON for 3s → Lock/Move/Reset → Airplane Mode OFF** with Clash Mi ON).
- **Edge-Case & Stability Fixes:** Rejected reserved/broadcast/`198.18.x.x` tunnel IPs in both Rust and Swift, blocked on-device pairing while a lock session is active, fixed async search-suggestion race conditions on clear/tap, and updated duplicate Saved Places in place.
- **Open-Source Contributor Ready:** Added MIT `LICENSE`, `CONTRIBUTING.md`, `SECURITY.md`, GitHub issue/PR templates, PR CI checks, and multi-SDK Simulator + Device support in `ios-app/project.yml`.

## v1.0.5

### Highlights
- **Clash Mi Offline & Cellular Support (Default):** Uses Clash Mi's native Mihomo loopback TUN (`PinLock-ClashMi.yaml`, `No Overwrite`) so locking works offline in SOS / Airplane Mode, subways, and on cellular after a single post-reboot Developer Disk Image mount, with WireGuard selectable as a fallback and a `198.19.0.1` school/enterprise Wi-Fi subnet preset.
- **WireGuard Loopback Recovery Hardening:** Improved IPv4/IPv6 loopback reflection and automatic session recovery on transient tunnel errors.
- **Readable Text Across All iPhone Sizes:** Replaced clipped capsule borders with padded rounded glass containers and multi-line wrapping so the top `Real GPS` bar, toast notifications, and cards never clip text.
- **Cleaner Map & Search Controls:** Removed the unused Enter Coordinates sheet, added an **`×`** button to dismiss a selected pin and collapse the bottom menu, upgraded Map Type to an expandable **Standard / Hybrid / Satellite** menu, and fixed search dropdown results getting crushed by the keyboard.
- **Quick Setup & Advanced Safety:** Step 2 in Quick Setup now turns green when the VPN config is sent (removing the redundant Copy Config button); on-device pairing now times out cleanly after 12s with inline status feedback; and added caution banners, confirmation prompts, and 1-tap default resets to all advanced/changeable settings.

## v1.0.4

### Highlights
- **True iOS 17–25 & macOS 12+ Compatibility:** Pinned `IPHONEOS_DEPLOYMENT_TARGET=17.0` and `MACOSX_DEPLOYMENT_TARGET=12.0` when compiling Rust crypto/network objects so `PinLock.ipa` links cleanly for iOS 17+ and `PinLock-Setup-macOS.dmg` targets macOS 12+.
- **Clean Zero-Warning Builds:** Added `UIRequiresFullScreen` to `Info.plist`, specified `-destination 'generic/platform=iOS'` for `xcodebuild`, removed unused Rust imports in `pinlock-cli`, and upgraded GitHub Actions to Node 24 workflows.

## v1.0.3

### Highlights
- **In-App Disclaimers & Reminders:** Added a compact **"Good to Know"** launch pop-up covering key PinLock reminders (keeping PinLock & WireGuard alive, no instant "jump" protection, GPS vs. IP VPN difference, stationary motion sensors, indoor `Real GPS` recovery, and Screen Time/MDM limits).
- **Flexible Dismissal:** Tap **Got It** to dismiss until the next full app restart, or **Don't Show Again** to hide launch pop-ups permanently (re-enable anytime in Settings).
- **Detailed Disclaimers & Live Reminder Strip:** Added expandable, detailed explanations and a launch-toggle under **Settings → Important Disclaimers & Reminders**, plus a subtle reminder strip while your location is locked.
- **README Disclaimers & Changelog Support:** Documented common misconceptions on GitHub and added curated release notes for every tagged release.

## v1.0.2

### Highlights
- **Universal macOS Installer:** Added **`PinLock-Setup-macOS.dmg`** (Apple Silicon + Intel) with automatic Terminal launch on double-click and backup pairing saved cleanly to `~/Downloads`.
- **README Quick Jump Links:** Added a top navigation bar linking straight to Privacy & Safety, Setup, Everyday Usage, Turn Off, Uninstall, and Troubleshooting.
- **Setup Flexibility Clarifications:** Clarified that a burner Apple ID, iLoader, Apple Devices (if USB drivers already exist), and pre-downloading offline support are optional choices rather than strict requirements.

## v1.0.1

### Highlights
- **Clean Worldwide GPS Reset:** Fixed GPS reset behavior to clear simulation cleanly without injecting stale cached coordinates, working uniformly anywhere on Earth and avoiding idle `Force Reset GPS` side effects.
- **Indoor Recovery Diagnostics:** Filtered post-reset location samples and added an indoor recovery prompt with a **Refresh** action when accuracy falls back above 100 m.
- **UI Hang & Responsiveness Fixes:** Moved `AVAudioSession` / `AVAudioEngine` keep-alive work off the main thread, eliminated blocking FFI calls when toggling tunnel settings, and fixed WireGuard reconnect detection on new ephemeral ports.
