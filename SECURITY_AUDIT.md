# PinLock Security & Performance Audit — December 2026

**Scope:** Full source review of `rust-core/`, `ios-app/`, `pinlock-cli/`, `.github/workflows/build-ipa.yml`, and project configuration at upstream commit `f89eb9b` (v1.0.6).
**Method:** Manual code review, `cargo clippy`, `cargo audit` (RustSec), Rust unit tests, Xcode builds (iOS Simulator + unsigned arm64 device build), and XCUITest runs comparing the original v1.0.6 build against the patched build on an iOS 27.3 simulator.

## Summary

| ID | Severity | Finding | Status |
|----|----------|---------|--------|
| H-1 | High | Pairing record and WireGuard private keys stored in the user-visible Documents folder | Fixed |
| M-1 | Medium | `PinLock-Setup` writes the pairing backup world-readable on macOS | Fixed |
| M-2 | Medium | CI grants a write token to every job and leaves it on disk for dependency build scripts | Fixed |
| L-1 | Low | Developer Disk Image download is unverified, unbounded, can hang, and can corrupt its cache | Fixed |
| L-2 | Low | WireGuard reflector updates its peer from unauthenticated datagrams | Fixed |
| L-3 | Low | WireGuard private key copied to the global, synced pasteboard with no expiry | Fixed |
| L-4 | Low | Pairing-file import reads arbitrarily large files into memory | Fixed |
| L-5 | Low | FFI exports dereference raw pointers but are declared safe | Fixed |
| L-6 | Low | Precise locked coordinates in diagnostic logs that users paste into public issues | Fixed |
| I-1 | Info | Tunnel IP is contacted over the real network when the loopback VPN is off | Partially fixed (user-started locks are checked) |
| I-2 | Info | Two RustSec advisories in transitive dependencies | Not exploitable; documented |
| I-3 | Info | DDI source is a third-party repo's `main` branch | Mitigated (L-1); design note |
| P-1 | Perf | Map panning re-renders the entire UI tree every frame | Fixed (measured) |
| P-2 | Perf | DDI held fully in RAM during download | Fixed |
| P-3 | Perf | Per-packet heap allocation in the WireGuard reflector | Fixed |

---

## Findings

### H-1 — Device pairing record and keys exposed in the Files app (High) — Fixed

**Where:** `ios-app/Sources/PinLockStore.swift` (data dir = `Documents/PinLockData`), `ios-app/Info.plist` (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace` = true).

PinLock stored `rp_pairing.plist` (the Remote Pairing host identity), `pairing.mobiledevicepairing`, `wg_keys.json` (WireGuard private keys) and its config in `Documents/PinLockData`. With file sharing and open-in-place enabled, that folder is browsable in the Files app (**On My iPhone → PinLock**), through Finder/iTunes file sharing on any computer the iPhone trusts, by any app the user grants Files access, and it is included in device backups. Files were written `0644`.

A pairing record lets its holder authenticate to the iPhone as a trusted host (the same trust as the computer that ran `PinLock-Setup`) whenever they can reach its pairing service, and it doesn't expire. *Exploitability:* requires access to the unlocked phone, a computer it trusts, a backup, or an app the user granted Files access.

**Fix:**
- All data now lives in `Application Support/PinLockData` (not user-visible), marked `isExcludedFromBackup`, with files written atomically as `0600` (`rust-core/src/fsutil.rs`).
- On first launch, existing data is migrated from Documents (keys preserved, permissions tightened) and the visible folder is removed (`PinLockDataStorage.swift`).
- `PinLock-Setup` can only write into Documents over USB (HouseArrest), so `Documents/PinLockData/rp_pairing.plist` is now treated as a short-lived **inbox**. The app validates it, installs it privately and deletes it on launch, on foreground, and every ~3 s while open. `PinLock-Setup` itself did not need to change.

**Verified:** Installed v1.0.6, seeded a pairing file, then upgraded in place. Afterwards Documents was empty and both files sat in Application Support as `0600`. The WireGuard keys were byte-identical (an existing WireGuard tunnel keeps working), the backup-exclusion attribute was set, and the app still showed as paired. Live pushes while the app is running were ingested within ~3 s. Invalid pushes were rejected and deleted without touching the existing pairing.

### M-1 — Pairing backup world-readable on macOS (Medium) — Fixed

`pinlock-cli` saved `~/Downloads/PinLock.rppairing` via `write_to_file` with the default umask (`0644`), readable by every local account. It is now written atomically with `0600`, and an existing backup is tightened when overwritten.

### M-2 — Over-privileged CI token and unpinned supply chain (Medium) — Fixed

`build-ipa.yml` set `permissions: contents: write` for **all** jobs, including pull-request builds. `actions/checkout` persisted that token in `.git/config` while `cargo build` ran third-party `build.rs` scripts. In addition, `Cargo.lock` was gitignored (every build resolved the newest semver-compatible crates), and actions were referenced by mutable tags (`dtolnay/rust-toolchain@stable`). A single compromised crate release could therefore read a token able to push code or tamper with releases.

**Fix:** the default token is now read-only, and only the `release` job gets `contents: write`. Checkouts use `persist-credentials: false`, every action is pinned to a commit SHA, both `Cargo.lock` files are committed and all builds use `--locked`, and a non-gating `dependency-audit` job runs `cargo audit`.

### L-1 — Unverified, unbounded DDI download (Low) — Fixed

`ddi.rs` (and the CLI copy) downloaded each file separately from a moving `main` branch. It had no HTTP timeouts (a stalled request left the status stuck on "Downloading" until relaunch) and buffered the whole body in RAM. A file that met a minimum size was cached forever, even if it was truncated, corrupt, or from a different DDI version than its siblings. Concurrent downloads (the Settings button plus an on-demand mount) also wrote the same `.tmp` paths.

**Fix:** downloads are now HTTPS-only, with connect and read timeouts, size caps, streaming to disk and a mutex around the whole operation. After download, and again before every mount, the image and trustcache are checked against the SHA-384 digests in `BuildManifest.plist`. A bad cache is purged and re-downloaded once. Verified against the live upstream files (141 build identities): the real set passes, and a single flipped byte fails.

*Context:* iOS independently verifies Apple's TSS-signed ticket, so a tampered image would not mount. This check mainly catches corruption early, before a slow TSS round-trip and upload.

### L-2 — Reflector trusted unauthenticated datagrams (Low) — Fixed

`wg_loopback.rs` set `last_peer`/`last_rx_at` for **every** datagram received on `127.0.0.1:51820` before decryption. Any local process could redirect the reflector's keepalives and handshake retries to its own port and make a dead session look alive. Peer tracking now updates only after boringtun authenticates the packet (handshake MAC, transport AEAD, or keepalive). The existing reconnect and stale-session tests still pass.

### L-3 — WireGuard private key on the synced pasteboard (Low) — Fixed

"Copy WireGuard Config" put the full config, including `PrivateKey`, on `UIPasteboard.general`. That syncs to the user's other devices via Universal Clipboard and stays readable by any app indefinitely. It is now `localOnly` with a 2-minute expiry; diagnostic logs are also copied `localOnly`.

### L-4 — Unbounded pairing-file import (Low) — Fixed

The file picker accepts any file type (`.item`) and `Data(contentsOf:)` read it entirely, so picking a large video by mistake could exhaust memory. Imports and inbox pushes now read at most 1 MiB + 1 byte, and Rust rejects anything over 1 MiB before parsing.

### L-5 — Unsound FFI signatures (Low) — Fixed

`pinlock_save_pairing_file` and `pinlock_free_string` dereferenced caller pointers inside safe `extern "C" fn`s (a clippy deny-level error). All pointer-taking exports are now `unsafe extern "C" fn` with documented safety contracts. The C ABI and the Swift call sites are unchanged.

### L-6 — Precise coordinates in shareable logs (Low) — Fixed

The bug-report template asks users to paste diagnostic logs into public GitHub issues, and logs contained locked coordinates to 6 decimals (~10 cm). Log lines now round to 3 decimals (~100 m); the on-screen status is unchanged.

### I-1 — Tunnel IP reachable over the real network when the VPN is off (Info) — Partially fixed

When Clash Mi or WireGuard is off, connections to `10.7.0.1` / `198.19.0.1` follow the normal routing table. This was observed in the simulator: the lock attempt sent traffic toward `10.7.0.1` over the Mac's network. On a network where that address is routable (for example a corporate `10.x` LAN), another host receives the pairing handshake attempts. Pair-verify is challenge/response, so the pairing key itself is not disclosed.

**Update (follow-up PR):** PinLock now runs a route lookup before every user-started lock (`TunnelPreflight.swift`): a connected UDP socket reveals which local address and interface iOS would use for the tunnel IP, without sending anything. If the route goes over Wi-Fi/cellular or there is no route, the lock is refused with "Clash Mi is off" (a **Try Anyway** button remains in case the check is ever wrong on a particular setup). Unknown results never block.

**Still open:** the Rust engine's automatic reconnect loop (after a lock was already active) does not run this check, so if the VPN is switched off mid-lock, reconnect attempts can still go out over the real network. Enforcing the same check in `connect_location_client` would close this, but it changes engine behavior without an escape hatch and should be verified on a device with both Clash Mi and WireGuard first.

### I-2 — RustSec advisories (Info) — Not exploitable

- `RUSTSEC-2023-0071` (rsa 0.9, Marvin timing attack on RSA **decryption**): idevice uses `rsa` only for key generation and signing. The `.decrypt` calls in its pairing code are ChaCha20-Poly1305, not RSA.
- `RUSTSEC-2026-0620` (curve25519-dalek 4.1.3 AVX-512 backend): that backend is only compiled on nightly Rust (`cfg(nightly)`). PinLock builds on stable, and iOS is ARM.

Both come through `idevice 0.1.68` and `boringtun 0.7.1`, which are the latest releases. The ignores are documented in `*/.cargo/audit.toml`; revisit when those crates update. The CLI also pulls `chrono`, which is flagged unmaintained (warning only).

### I-3 — DDI source (Info)

Disk images come from `doronz88/DeveloperDiskImage@main`, which is updated with each Xcode release. Pinning a commit would make builds reproducible, but older images may stop mounting on future iOS versions until PinLock ships an update. The current design (follow `main`, verify digests, rely on Apple TSS + device verification) is a reasonable trade-off. Separately, the UI says "~70 MB", but the current files total ~18 MB.

### Reviewed, no issues
- **Local config server** (`LocalClashConfigServer.swift`): binds to `127.0.0.1` only, serves non-secret YAML, and shuts down after 45 s.
- **Clash Mi YAML:** routes only `/32` of the tunnel IP with `MATCH,DIRECT` and DNS disabled, so there are no proxy leaks.
- **WireGuard reflector:** reflects only the exact client↔device IPv4 pair.
- **Coordinate and IP validation:** both enforced in Rust and Swift.

---

## Performance

**P-1 — Map panning (Fixed, measured).** `ContentView` kept 14 values that never affect rendering in `@State`: the camera region, tap timers, task handles and chrome frames. `onMapCameraChange(frequency: .continuous)` wrote several of them on every frame. Each write re-evaluated `ContentView.body`, and through closure-holding child views, the search bar, status pill and bottom card. They now live in a non-observed reference type. In an XCUITest benchmark (16 slow pans × 5 iterations, iOS 27.3 simulator, Debug build), the app's CPU during panning dropped as follows:

| Metric (per iteration) | v1.0.6 | Patched | Change |
|---|---|---|---|
| CPU time | 2.391 s | 2.281 s | −4.6% |
| CPU cycles | 5.82 B | 5.39 B | −7.5% |
| Instructions retired | 8.56 B | 8.24 B | −3.7% |

Run-to-run variance was under 2%. The gain is modest because MapKit rendering dominates.

**P-2 — DDI download memory (Fixed).** The image is streamed to disk in chunks instead of buffered whole (~17 MB today; the code assumed up to 70 MB), and verification hashing runs on a blocking thread, off the async runtime.

**P-3 — Reflector allocation (Fixed).** Each reflected packet was copied into a new `Vec` before re-encryption; it is now encrypted in place using disjoint field borrows.

**Not changed (recommendations):** while a pin is locked, the keep-alive runs continuous `kCLLocationAccuracyBest` updates plus a silent audio engine. Measuring battery drain on a real device, and trying a coarser accuracy while simulation is active, could save power without affecting the keep-alive. The 500 ms status poll is cheap (one small FFI and JSON round-trip) and was left as is.

---

## Verification

- `rust-core`: 19 unit tests pass (5 new: atomic `0600` writes, FFI size limit, DDI digest accept/reject, cache presence), plus an opt-in test against the real DDI. `cargo clippy --all-targets` is clean.
- `pinlock-cli`: 7 tests pass (2 new: backup permissions, DDI mismatch rejection). Clippy is clean.
- `cargo audit` (both crates): clean, apart from the documented ignores.
- Xcode 27.3: the Simulator build and the unsigned Release `iphoneos` arm64 build (CI parity) both succeed with no Swift warnings.
- XCUITest on the iOS 27.3 simulator, identical suites on v1.0.6 and the patched build. Drop pin → Lock (engine fails cleanly without a device/VPN, no crash) → Settings → Advanced & Diagnostics → pan benchmark. Both builds pass.
- Not covered: an end-to-end lock on a physical iPhone with Clash Mi/WireGuard. The simulator cannot run Remote Pairing or DDI mounting, so this needs a real device.
