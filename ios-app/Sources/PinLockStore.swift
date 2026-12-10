import CoreLocation
import Foundation
import MapKit
import Observation
import UIKit

@MainActor
@Observable
final class PinLockStore {
    var status: EngineStatusPayload = .empty
    var logs: [String] = []
    var favorites: [SavedLocation] = []
    var liveCoordinate: CLLocationCoordinate2D?
    var liveCoordinateVersion = 0
    var locationAuthStatus: CLAuthorizationStatus = .notDetermined

    var isOnline = true
    var networkLabel = "Online"
    var bonjourStatusText = "Checking local service…"
    var isScanningBonjour = false

    var selectedPlaceName: String?
    var activeToast: ToastMessage?
    var hasSeenOnboarding: Bool

    var successHaptic = 0
    var warningHaptic = 0
    var errorHaptic = 0
    var selectionHaptic = 0

    @ObservationIgnored let keepAlive = BackgroundKeepAlive()
    @ObservationIgnored let bonjour = BonjourDiscovery()
    @ObservationIgnored private let networkMonitor = NetworkMonitor()

    @ObservationIgnored private let favoritesKey = "pinlock.savedLocations.v1"
    @ObservationIgnored private let onboardingKey = "pinlock.hasSeenOnboarding.v1"
    @ObservationIgnored private let lastRealLocationKey = "pinlock.lastRealLocation.v1"
    @ObservationIgnored private var lastRealCoordinate: StoredRealLocation?
    @ObservationIgnored private var lastLockedCoordinate: CLLocationCoordinate2D?
    @ObservationIgnored private var lastResetAt: Date = .distantPast
    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored private var geocodeTask: Task<Void, Never>?

    private struct StoredRealLocation: Codable {
        let latitude: Double
        let longitude: Double
        let timestamp: Date
    }

    init() {
        hasSeenOnboarding = UserDefaults.standard.bool(forKey: onboardingKey)

        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dataDir = docsURL.appendingPathComponent("PinLockData", isDirectory: true)
        _ = dataDir.path.withCString { cstr in
            pinlock_init(cstr)
        }

        loadFavorites()
        loadLastRealCoordinate()
        wireCallbacks()
        if let cached = keepAlive.cachedRealLocation {
            recordRealLocationIfValid(cached)
        }
        keepAlive.requestLocationPermission()
        bonjour.start()
        networkMonitor.start()
        refreshNow()
    }

    var isLocked: Bool {
        status.state == "locked"
    }

    var isBusy: Bool {
        switch status.state {
        case "starting_vpn", "connecting", "mounting_ddi", "reconnecting", "pairing", "resetting":
            return true
        default:
            return false
        }
    }

    var isLockActive: Bool {
        status.state != "idle" && status.state != "pairing"
    }

    var isReadyToLock: Bool {
        status.pairing_mode == "remote_pairing"
    }

    var needsSetupAttention: Bool {
        !isReadyToLock || locationAuthStatus == .denied || locationAuthStatus == .restricted
    }

    var friendlyStatusTitle: String {
        switch status.state {
        case "locked":
            return "Location Locked"
        case "starting_vpn":
            return "Starting Tunnel…"
        case "connecting":
            return "Connecting…"
        case "mounting_ddi":
            return "Preparing Offline Mode…"
        case "reconnecting":
            return "Reconnecting…"
        case "pairing":
            return "Pairing iPhone…"
        case "resetting":
            return "Resetting GPS…"
        case "error":
            return "Needs Attention"
        default:
            return "Real GPS"
        }
    }

    var friendlyStatusSubtitle: String {
        switch status.state {
        case "locked":
            if !isOnline {
                return "Pinned · Working offline"
            }
            if let live = liveCoordinate {
                return String(format: "Active · %.4f, %.4f", live.latitude, live.longitude)
            }
            return "Active · Stays locked until Reset"
        case "starting_vpn":
            return "Waking local WireGuard tunnel…"
        case "connecting":
            return "Connecting on-device loopback…"
        case "mounting_ddi":
            return "One-time setup for this boot (~10s)…"
        case "reconnecting":
            let suffix = status.reconnect_attempt > 1 ? " (try \(status.reconnect_attempt))" : ""
            return "Restoring pin automatically\(suffix)…"
        case "pairing":
            return "Check iOS prompt and tap Allow"
        case "resetting":
            return "Returning to real GPS (~2s)…"
        case "error":
            return friendlyErrorAdvice
        default:
            if !status.has_pairing_file {
                return "Tap Setup to add pairing file"
            }
            if status.pairing_mode == "legacy_lockdown" {
                return "Tap Setup to import .rppairing file"
            }
            return "Tap anywhere on the map to choose"
        }
    }

    var friendlyErrorAdvice: String {
        let raw = status.message.lowercased()
        if raw.contains("timed out") || raw.contains("refused") || raw.contains("10.7.0.1") || raw.contains("cannot connect") {
            return "Open the WireGuard app and make sure PinLock is switched ON."
        }
        if raw.contains("validate") || raw.contains("pair") || raw.contains("brokenpipe") {
            return "Pairing check failed — open Settings and re-import PinLock.rppairing."
        }
        if raw.contains("download") || raw.contains("ddi") {
            return "Couldn't download offline support — check internet and retry."
        }
        if raw.contains("wireguard") {
            return "Local WireGuard listener could not start. Check Settings."
        }
        return "Could not connect — ensure WireGuard is ON, then tap Retry."
    }

    func markOnboardingSeen() {
        hasSeenOnboarding = true
        UserDefaults.standard.set(true, forKey: onboardingKey)
    }

    func showToast(
        _ title: String,
        subtitle: String? = nil,
        icon: String,
        style: ToastMessage.Style
    ) {
        toastDismissTask?.cancel()
        let toast = ToastMessage(icon: icon, title: title, subtitle: subtitle, style: style)
        activeToast = toast
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            if self?.activeToast?.id == toast.id {
                self?.activeToast = nil
            }
        }
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        activeToast = nil
    }

    func runPollingLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { break }
            refreshNow()
        }
    }

    func handleSceneActive() {
        keepAlive.requestLocationPermission()
        if isLockActive && status.state != "resetting" {
            _ = pinlock_nudge_reconnect()
        }
        refreshNow()
    }

    func refreshNow() {
        let prevState = status.state
        let prevDdi = status.ddi_status

        let statusJson = takeRustString(pinlock_get_status_json())
        if let data = statusJson.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(EngineStatusPayload.self, from: data),
           status != decoded
        {
            status = decoded
            let keepAliveStates: Set<String> = [
                "starting_vpn", "connecting", "mounting_ddi", "reconnecting", "locked", "resetting", "error"
            ]
            keepAlive.setKeepAliveActive(keepAliveStates.contains(decoded.state))

            if prevState != "locked" && decoded.state == "locked" {
                successHaptic += 1
                let label = selectedPlaceName ?? String(
                    format: "%.4f, %.4f",
                    decoded.locked_lat ?? 0,
                    decoded.locked_lng ?? 0
                )
                showToast("Location Locked", subtitle: label, icon: "lock.fill", style: .success)
            } else if prevState != "error" && decoded.state == "error" {
                errorHaptic += 1
                showToast("Connection Needs Attention", subtitle: friendlyErrorAdvice, icon: "exclamationmark.triangle.fill", style: .error)
            } else if prevState == "pairing" && decoded.state == "idle" && decoded.pairing_mode == "remote_pairing" {
                successHaptic += 1
                showToast("iPhone Paired", subtitle: "Ready to lock locations", icon: "checkmark.seal.fill", style: .success)
            } else if ["resetting", "locked", "reconnecting", "error", "connecting", "starting_vpn", "mounting_ddi"].contains(prevState)
                && decoded.state == "idle"
            {
                keepAlive.setKeepAliveActive(false)
                keepAlive.forceRefreshRealLocation()
                if decoded.message.lowercased().contains("wireguard") {
                    warningHaptic += 1
                    showToast(
                        "PinLock Stopped",
                        subtitle: "Turn WireGuard ON & tap Force Reset GPS if stuck",
                        icon: "exclamationmark.triangle.fill",
                        style: .warning
                    )
                } else {
                    successHaptic += 1
                    showToast(
                        "Back to Real GPS",
                        subtitle: "Location simulation cleared",
                        icon: "location.fill",
                        style: .success
                    )
                }
            }

            if prevDdi == "downloading" && decoded.ddi_status == "ready" {
                successHaptic += 1
                showToast("Offline Mode Ready", subtitle: "Works offline in low-signal areas", icon: "checkmark.circle.fill", style: .success)
            } else if prevDdi == "downloading" && decoded.ddi_status == "error" {
                errorHaptic += 1
                showToast("Offline Download Failed", subtitle: "Check Wi-Fi/cellular and try again", icon: "xmark.circle.fill", style: .error)
            }
        }

        let logsJson = takeRustString(pinlock_get_logs_json())
        if let data = logsJson.data(using: .utf8),
           let decodedLogs = try? JSONDecoder().decode([String].self, from: data),
           logs != decodedLogs
        {
            logs = decodedLogs
        }
    }

    func cancelPendingGeocode() {
        geocodeTask?.cancel()
        geocodeTask = nil
    }

    func resolvePlaceName(for coord: CLLocationCoordinate2D, knownName: String? = nil) {
        geocodeTask?.cancel()
        if let knownName, !knownName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            selectedPlaceName = knownName
            return
        }
        selectedPlaceName = nil
        guard isOnline else { return }

        geocodeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let location = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
            let name: String?

            if #available(iOS 26, *) {
                if let request = MKReverseGeocodingRequest(location: location),
                   let items = try? await request.mapItems,
                   let first = items.first
                {
                    name = first.name ?? first.address?.fullAddress
                } else {
                    name = nil
                }
            } else {
                let geocoder = CLGeocoder()
                if let placemarks = try? await geocoder.reverseGeocodeLocation(location),
                   let first = placemarks.first
                {
                    let parts = [first.name, first.locality].compactMap { $0 }.filter { !$0.isEmpty }
                    name = parts.isEmpty ? nil : parts.joined(separator: ", ")
                } else {
                    name = nil
                }
            }

            guard !Task.isCancelled else { return }
            self?.selectedPlaceName = name
        }
    }

    func isCoordinateAlreadyLocked(_ coord: CLLocationCoordinate2D) -> Bool {
        guard status.state == "locked",
              let lat = status.locked_lat,
              let lng = status.locked_lng
        else { return false }
        return abs(coord.latitude - lat) < 0.0001 && abs(coord.longitude - lng) < 0.0001
    }

    func isCoordinateSaved(_ coord: CLLocationCoordinate2D) -> Bool {
        favorites.contains {
            abs($0.latitude - coord.latitude) < 0.0002 && abs($0.longitude - coord.longitude) < 0.0002
        }
    }

    func importPairingFile(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            let rc = data.withUnsafeBytes { rawBuf -> Int32 in
                guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return pinlock_save_pairing_file(base, data.count)
            }
            refreshNow()
            if rc == 0 {
                successHaptic += 1
                if status.pairing_mode == "remote_pairing" {
                    showToast("Pairing File Imported", subtitle: "Remote Pairing ready", icon: "checkmark.seal.fill", style: .success)
                } else {
                    showToast("Legacy File Imported", subtitle: "iOS 26/27 works best with .rppairing", icon: "exclamationmark.triangle.fill", style: .warning)
                }
            } else {
                errorHaptic += 1
                showToast("Invalid Pairing File", subtitle: "Choose the PinLock.rppairing file", icon: "xmark.circle.fill", style: .error)
            }
        } catch {
            errorHaptic += 1
            showToast("Could Not Read File", subtitle: error.localizedDescription, icon: "xmark.circle.fill", style: .error)
        }
    }

    func lockLocation(_ coord: CLLocationCoordinate2D) {
        if !status.has_pairing_file {
            warningHaptic += 1
            showToast("Setup Required", subtitle: "Import PinLock.rppairing in Setup first", icon: "exclamationmark.circle.fill", style: .warning)
            return
        }
        if isCoordinateAlreadyLocked(coord) {
            selectionHaptic += 1
            showToast("Already Locked Here", subtitle: "GPS is already pinned to this spot", icon: "lock.fill", style: .success)
            return
        }

        let wasLocked = isLocked
        selectionHaptic += 1
        if let cached = keepAlive.cachedRealLocation {
            recordRealLocationIfValid(cached)
        }
        keepAlive.requestLocationPermission()
        let rc = pinlock_lock_location(coord.latitude, coord.longitude)
        if rc != 0 {
            errorHaptic += 1
            showToast("Could Not Start Lock", subtitle: "Open Settings to verify setup", icon: "xmark.circle.fill", style: .error)
        } else {
            lastLockedCoordinate = coord
            if !wasLocked {
                showToast("Locking Location…", subtitle: "Connecting through WireGuard tunnel", icon: "lock.rotation", style: .info)
            } else {
                showToast("Pin Moved", subtitle: selectedPlaceName ?? String(format: "%.4f, %.4f", coord.latitude, coord.longitude), icon: "mappin.and.ellipse", style: .info)
            }
        }
        refreshNow()
    }

    func resetLocation() {
        performReset(force: false)
    }

    func forceResetGPS() {
        performReset(force: true)
    }

    private func performReset(force: Bool) {
        lastResetAt = Date()
        liveCoordinate = nil

        let validAnchor: StoredRealLocation? = lastRealCoordinate.flatMap { stored in
            guard Date().timeIntervalSince(stored.timestamp) < 72 * 3600 else { return nil }
            return stored
        }

        let rc: Int32
        if let anchor = validAnchor {
            rc = pinlock_reset_location_with_anchor(anchor.latitude, anchor.longitude, 1)
        } else {
            rc = pinlock_reset_location_with_anchor(0, 0, 0)
        }

        selectionHaptic += 1
        if rc == 0 {
            let subtitle = validAnchor != nil ? "Returning to your real area (~2s)" : "Clearing simulated location"
            showToast(
                force ? "Forcing Real GPS Reset…" : "Resetting to Real GPS…",
                subtitle: subtitle,
                icon: "location.slash.fill",
                style: .info
            )
        } else {
            keepAlive.setKeepAliveActive(false)
            errorHaptic += 1
            showToast(
                "Could Not Start Reset",
                subtitle: "Turn WireGuard ON and try again",
                icon: "exclamationmark.triangle.fill",
                style: .error
            )
        }
        refreshNow()
    }

    func downloadDdi() {
        if status.has_cached_ddi {
            successHaptic += 1
            showToast("Offline Mode Ready", subtitle: "Already downloaded and cached", icon: "checkmark.circle.fill", style: .success)
            refreshNow()
            return
        }
        if !isOnline {
            warningHaptic += 1
            showToast("Internet Required", subtitle: "Connect to Wi-Fi or cellular once to download", icon: "wifi.slash", style: .warning)
            return
        }
        selectionHaptic += 1
        _ = pinlock_download_ddi()
        showToast("Downloading Offline Support…", subtitle: "About 70 MB — stay connected", icon: "icloud.and.arrow.down", style: .info)
        refreshNow()
    }

    func setTunnelConfig(deviceIP: String, useInternalWG: Bool) {
        let rc = deviceIP.withCString { cstr in
            pinlock_set_config(cstr, useInternalWG ? 1 : 0)
        }
        refreshNow()
        if rc == 0 {
            successHaptic += 1
            showToast("Tunnel Setting Saved", subtitle: useInternalWG ? "Built-in WireGuard mode" : "External VPN (\(deviceIP))", icon: "checkmark.circle.fill", style: .success)
        } else {
            errorHaptic += 1
            showToast("Invalid IP Address", subtitle: "Check the address and try again", icon: "xmark.circle.fill", style: .error)
        }
    }

    func setRpPort(_ port: UInt16, silent: Bool = false) {
        guard port > 0 else { return }
        _ = pinlock_set_rp_port(port)
        refreshNow()
        if !silent {
            successHaptic += 1
            showToast("Port Updated", subtitle: "Remote Pairing port set to \(port)", icon: "checkmark.circle.fill", style: .success)
        }
    }

    func pairOnDevice() {
        selectionHaptic += 1
        let rc = pinlock_pair_on_device()
        refreshNow()
        if rc == 0 {
            showToast("Pairing Started…", subtitle: "Tap Allow if iOS asks permission", icon: "link.badge.plus", style: .info)
        } else {
            errorHaptic += 1
            showToast("Could Not Start Pairing", subtitle: "Make sure WireGuard is turned ON", icon: "xmark.circle.fill", style: .error)
        }
    }

    func toggleWgListener(_ start: Bool) {
        let rc = start ? pinlock_start_wg() : pinlock_stop_wg()
        refreshNow()
        if rc == 0 {
            selectionHaptic += 1
            showToast(start ? "Local Server Started" : "Local Server Stopped", subtitle: start ? "Listening on port \(status.wg_port)" : nil, icon: start ? "play.circle.fill" : "stop.circle.fill", style: .info)
        } else {
            errorHaptic += 1
            showToast("Listener Error", subtitle: "Could not \(start ? "start" : "stop") local WireGuard", icon: "xmark.circle.fill", style: .error)
        }
    }

    func rescanBonjour() {
        selectionHaptic += 1
        bonjour.start()
        showToast("Scanning…", subtitle: "Looking for iOS Remote Pairing port", icon: "antenna.radiowaves.left.and.right", style: .info)
    }

    func wgConfigText() -> String {
        takeRustString(pinlock_get_wg_config())
    }

    func copyWgConfig() {
        let conf = wgConfigText()
        guard !conf.isEmpty else { return }
        UIPasteboard.general.string = conf
        successHaptic += 1
        showToast("WireGuard Config Copied", subtitle: "Paste or create tunnel in WireGuard", icon: "doc.on.doc.fill", style: .success)
    }

    func copyCoordinates(_ coord: CLLocationCoordinate2D) {
        let formatted = String(format: "%.6f, %.6f", coord.latitude, coord.longitude)
        UIPasteboard.general.string = formatted
        selectionHaptic += 1
        showToast("Coordinates Copied", subtitle: formatted, icon: "doc.on.doc.fill", style: .success)
    }

    func copyDiagnosticLogs() {
        UIPasteboard.general.string = logs.joined(separator: "\n")
        successHaptic += 1
        showToast("Diagnostic Logs Copied", subtitle: "\(logs.count) log lines copied", icon: "doc.on.doc.fill", style: .success)
    }

    func exportWgConfigURL() -> URL? {
        let conf = wgConfigText()
        guard !conf.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PinLock.conf")
        do {
            try conf.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    func addFavorite(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = selectedPlaceName ?? String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
        let label = trimmed.isEmpty ? fallback : trimmed
        let subtitle = String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)

        let item = SavedLocation(
            id: UUID(),
            name: label,
            subtitle: subtitle,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        favorites.insert(item, at: 0)
        saveFavorites()
        successHaptic += 1
        showToast("Saved to Places", subtitle: label, icon: "star.fill", style: .success)
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        saveFavorites()
        selectionHaptic += 1
        showToast("Removed Saved Place", icon: "trash", style: .info)
    }

    private func recordRealLocationIfValid(_ location: CLLocation) {
        guard status.state == "idle",
              location.sourceInformation?.isSimulatedBySoftware != true,
              location.timestamp.timeIntervalSinceNow > -15,
              location.horizontalAccuracy > 0
        else { return }

        let acceptableAccuracy = location.horizontalAccuracy <= 500
            || (lastRealCoordinate == nil && location.horizontalAccuracy <= 3000)
        guard acceptableAccuracy else { return }

        if Date().timeIntervalSince(lastResetAt) < 15, let locked = lastLockedCoordinate {
            let lockedCL = CLLocation(latitude: locked.latitude, longitude: locked.longitude)
            if location.distance(from: lockedCL) < 50,
               let existing = lastRealCoordinate,
               CLLocation(latitude: existing.latitude, longitude: existing.longitude).distance(from: lockedCL) > 100
            {
                return
            }
        }

        let stored = StoredRealLocation(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            timestamp: Date()
        )
        lastRealCoordinate = stored
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: lastRealLocationKey)
        }
    }

    private func wireCallbacks() {
        keepAlive.onCoordinateUpdate = { [weak self] coord in
            guard let self else { return }
            if self.status.state == "resetting" {
                return
            }
            if let prev = self.liveCoordinate,
               abs(prev.latitude - coord.latitude) < 0.00001,
               abs(prev.longitude - coord.longitude) < 0.00001
            {
                return
            }
            self.liveCoordinate = coord
            self.liveCoordinateVersion += 1
        }
        keepAlive.onLocationSample = { [weak self] location in
            self?.recordRealLocationIfValid(location)
        }
        keepAlive.onAuthorizationChange = { [weak self] auth in
            self?.locationAuthStatus = auth
        }
        locationAuthStatus = keepAlive.authorizationStatus

        bonjour.onDiscoveredPort = { [weak self] port in
            self?.setRpPort(port, silent: true)
        }
        bonjour.onStatusChange = { [weak self] text, scanning in
            self?.bonjourStatusText = text
            self?.isScanningBonjour = scanning
        }

        networkMonitor.onPathChanged = { [weak self] online, label, isInitial in
            guard let self else { return }
            self.isOnline = online
            self.networkLabel = label
            guard !isInitial else { return }
            if self.isLockActive && self.status.state != "resetting" {
                _ = pinlock_nudge_reconnect()
                self.refreshNow()
            }
        }
    }

    private func loadLastRealCoordinate() {
        guard let data = UserDefaults.standard.data(forKey: lastRealLocationKey),
              let decoded = try? JSONDecoder().decode(StoredRealLocation.self, from: data)
        else { return }
        lastRealCoordinate = decoded
    }

    private func loadFavorites() {
        guard let data = UserDefaults.standard.data(forKey: favoritesKey),
              let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data)
        else { return }
        favorites = decoded
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favoritesKey)
        }
    }

    private func takeRustString(_ ptr: UnsafeMutablePointer<CChar>?) -> String {
        guard let ptr else { return "" }
        defer { pinlock_free_string(ptr) }
        return String(cString: ptr)
    }
}
