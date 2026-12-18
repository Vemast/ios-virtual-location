import CoreLocation
import Foundation
import MapKit
import Observation
import UIKit
import UniformTypeIdentifiers
import UserNotifications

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
    var hideStartupDisclaimers: Bool
    var hasDismissedDisclaimersThisLaunch = false
    var vpnAppChoice: VpnAppChoice = .clashMi
    var sentVpnConfigs: Set<String> = []
    var lastPairingFeedback: PairingFeedback?

    /// How a connection to the tunnel IP would be routed right now (see `TunnelPreflight`).
    var tunnelRoute: TunnelRoute = .unknown
    /// Set when a lock was refused because the loopback VPN is off; shows a fix-it callout.
    var lockBlockedByTunnelOff = false
    var lastPin: LastPin?
    var notificationStatus: UNAuthorizationStatus = .notDetermined
    var isTestingConnection = false
    var connectionTestPassed: Bool?
    /// The sideloader's provisioning profile; `nil` when the build has none (Simulator, TrollStore).
    let signingProfile: ProvisioningProfileInfo?

    var isWaitingForRealFix = false
    var realLocationAccuracy: CLLocationAccuracy?
    var showRealFixRecoveryHint = false
    var lastLocationErrorCode: Int?

    var successHaptic = 0
    var warningHaptic = 0
    var errorHaptic = 0
    var selectionHaptic = 0

    @ObservationIgnored let keepAlive = BackgroundKeepAlive()
    @ObservationIgnored let bonjour = BonjourDiscovery()
    @ObservationIgnored private let networkMonitor = NetworkMonitor()
    @ObservationIgnored private let clashConfigServer = LocalClashConfigServer()
    @ObservationIgnored private let notifier = LockAlertNotifier()
    @ObservationIgnored private var lockDropTracker = LockDropTracker()
    @ObservationIgnored private var pendingLockTarget: (coordinate: CLLocationCoordinate2D, name: String?)?
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    @ObservationIgnored private let favoritesKey = "pinlock.savedLocations.v1"
    @ObservationIgnored private let onboardingKey = "pinlock.hasSeenOnboarding.v1"
    @ObservationIgnored private let hideDisclaimersKey = "pinlock.hideStartupDisclaimers.v1"
    @ObservationIgnored private let vpnAppChoiceKey = "pinlock.vpnAppChoice.v1"
    @ObservationIgnored private let sentVpnConfigsKey = "pinlock.sentVpnConfigs.v1"
    @ObservationIgnored private let lastPinKey = "pinlock.lastPin.v1"
    @ObservationIgnored private var lastResetAt: Date = .distantPast
    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored private var geocodeTask: Task<Void, Never>?
    @ObservationIgnored private var realFixHintTask: Task<Void, Never>?
    @ObservationIgnored private var isSceneActive = true
    @ObservationIgnored private var pollTick = 0
    @ObservationIgnored var isViewingDiagnostics = false
    @ObservationIgnored var isViewingSetupCheck = false

    init() {
        hasSeenOnboarding = UserDefaults.standard.bool(forKey: onboardingKey)
        hideStartupDisclaimers = UserDefaults.standard.bool(forKey: hideDisclaimersKey)
        sentVpnConfigs = Set(UserDefaults.standard.stringArray(forKey: sentVpnConfigsKey) ?? [])
        signingProfile = ProvisioningProfileInfo.loadEmbedded()
        UserDefaults.standard.removeObject(forKey: "pinlock.lastRealLocation.v1")

        // Keys and config live in private Application Support storage (not the Files app).
        let dataDir = PinLockDataStorage.preparePrivateDataDirectory()
        _ = dataDir.path.withCString { cstr in
            pinlock_init(cstr)
        }
        // Install a pairing file pushed by PinLock-Setup (or left by an older version) before
        // the first status refresh so onboarding sees the correct pairing state.
        ingestPushedPairingFileIfPresent(announce: false)

        loadFavorites()
        loadLastPin()
        wireCallbacks()
        observeTermination()
        keepAlive.requestLocationPermission()
        bonjour.start()
        networkMonitor.start()
        refreshNow()
        if let savedVpn = UserDefaults.standard.string(forKey: vpnAppChoiceKey),
           let parsedVpn = VpnAppChoice(rawValue: savedVpn)
        {
            vpnAppChoice = parsedVpn
            if parsedVpn.usesInternalWg != status.use_internal_wg {
                _ = status.device_ip.withCString { cstr in
                    pinlock_set_config(cstr, parsedVpn.usesInternalWg ? 1 : 0)
                }
                refreshNow()
            }
        } else {
            vpnAppChoice = status.use_internal_wg ? .wireguard : .clashMi
            UserDefaults.standard.set(vpnAppChoice.rawValue, forKey: vpnAppChoiceKey)
        }
        refreshTunnelRoute()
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

    var hasSentCurrentVpnConfig: Bool {
        sentVpnConfigs.contains(vpnAppChoice.rawValue) || isLocked
    }

    var needsSetupAttention: Bool {
        !isReadyToLock
            || locationAuthStatus == .denied
            || locationAuthStatus == .restricted
            || signingExpiresSoon
    }

    var signingExpiresSoon: Bool {
        signingProfile?.expiresSoon() ?? false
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
            return "Mounting Developer Image…"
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
                return vpnAppChoice == .clashMi ? "Pinned · Offline via Clash Mi" : "Pinned · No signal (keep WireGuard ON)"
            }
            if let live = liveCoordinate {
                return String(format: "Active · %.4f, %.4f", live.latitude, live.longitude)
            }
            return "Active · Stays locked until Reset"
        case "starting_vpn":
            return vpnAppChoice == .clashMi ? "Waking local loopback…" : "Waking local WireGuard tunnel…"
        case "connecting":
            return "Connecting on-device loopback…"
        case "mounting_ddi":
            return "One-time setup after reboot (~10s)…"
        case "reconnecting":
            let suffix = status.reconnect_attempt > 1 ? " (try \(status.reconnect_attempt))" : ""
            return "Restoring pin automatically\(suffix)…"
        case "pairing":
            return "Waiting for iOS prompt (up to 12s)…"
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
        if tunnelRoute.vpnIsOff {
            return "\(vpnAppChoice.shortName) is off. Turn on the PinLock profile in \(vpnAppChoice.shortName) and PinLock will reconnect."
        }
        let raw = status.message.lowercased()
        if raw.contains("self-pairing")
            || raw.contains("no ios prompt")
            || raw.contains("on-device pairing")
            || raw.contains("rejected on-device")
        {
            return "On-device pairing timed out or is blocked on iOS 26/27. Use 1-click USB PinLock-Setup on your computer and import PinLock.rppairing instead."
        }
        if raw.contains("connection refused") || raw.contains("os error 61") {
            if networkLabel == "Cellular" {
                return "iOS blocks local loopback on cellular-only. Turn Airplane Mode ON for 3s, tap Retry/Reset, then turn Airplane Mode OFF (keep \(vpnAppChoice.shortName) ON)."
            }
            return "iOS refused local loopback connection. If you are on cellular-only (Wi-Fi off), flip Airplane Mode ON for 3s while locking/resetting, or confirm \(vpnAppChoice.shortName) is ON."
        }
        if raw.contains("timed out")
            || raw.contains("refused")
            || raw.contains("10.7.0.1")
            || raw.contains("198.19.0.1")
            || raw.contains("198.18.0.1")
            || raw.contains(status.device_ip.lowercased())
            || raw.contains("cannot connect")
        {
            if vpnAppChoice == .clashMi {
                return "Open Clash Mi, make sure the PinLock profile is imported with No Overwrite, and switch it ON. On cellular-only, flip Airplane Mode ON for 3s when locking/resetting."
            }
            return "Ensure WireGuard is ON and connected to standard Wi-Fi. For offline / SOS / cellular use, switch to Clash Mi in Settings."
        }
        if raw.contains("validate") || raw.contains("pair") || raw.contains("brokenpipe") {
            return "Pairing check failed — open Settings and re-import PinLock.rppairing."
        }
        if raw.contains("download") || raw.contains("ddi") {
            return "Couldn't download Developer Disk Image — check Wi-Fi/cellular and retry."
        }
        if raw.contains("wireguard") {
            return "Local WireGuard listener could not start. Check Settings."
        }
        return "Could not connect — ensure \(vpnAppChoice.shortName) is ON, then tap Retry."
    }

    var realFixRecoveryMessage: String {
        if let acc = realLocationAccuracy, acc > 100 {
            return "Indoor cell accuracy (~\(Int(acc.rounded()))m). Find My needs ≤100m — enable Wi-Fi, step near a window, or toggle Airplane Mode for 5s."
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return "Waiting for real GPS/Wi-Fi fix (Low Power Mode can slow recovery). Toggle Airplane Mode for 5s or move near a window."
        }
        return "Waiting for real Wi-Fi/GPS fix indoors — enable Wi-Fi, toggle Airplane Mode for 5s, or step near a window."
    }

    var shouldShowStartupDisclaimers: Bool {
        !hideStartupDisclaimers && !hasDismissedDisclaimersThisLaunch
    }

    func markOnboardingSeen() {
        hasSeenOnboarding = true
        UserDefaults.standard.set(true, forKey: onboardingKey)
    }

    func markVpnConfigSent(for choice: VpnAppChoice, showToastMessage: Bool = true) {
        sentVpnConfigs.insert(choice.rawValue)
        UserDefaults.standard.set(Array(sentVpnConfigs), forKey: sentVpnConfigsKey)
        if showToastMessage {
            successHaptic += 1
            showToast(
                "Config Sent to \(choice.shortName)",
                subtitle: "Switch PinLock ON inside \(choice.shortName)",
                icon: "checkmark.circle.fill",
                style: .success
            )
        }
    }

    func dismissDisclaimersForThisLaunch() {
        hasDismissedDisclaimersThisLaunch = true
    }

    func dismissDisclaimersPermanently() {
        hasDismissedDisclaimersThisLaunch = true
        hideStartupDisclaimers = true
        UserDefaults.standard.set(true, forKey: hideDisclaimersKey)
        showToast(
            "Reminders Hidden",
            subtitle: "Re-enable anytime in Settings → Disclaimers",
            icon: "bell.slash",
            style: .info
        )
    }

    func setShowDisclaimersOnLaunch(_ show: Bool) {
        let shouldHide = !show
        guard hideStartupDisclaimers != shouldHide else { return }
        hideStartupDisclaimers = shouldHide
        UserDefaults.standard.set(shouldHide, forKey: hideDisclaimersKey)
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
        await refreshNotificationStatus()
        await scheduleSigningRemindersIfAllowed()
        announceSigningExpiryIfNeeded()

        while !Task.isCancelled {
            let interval: Duration = isSceneActive ? .milliseconds(500) : .seconds(5)
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { break }
            pollTick &+= 1
            // PinLock-Setup can push a pairing file while the app is open; pick it up every ~3s.
            if !isSceneActive || pollTick % 6 == 0 {
                ingestPushedPairingFileIfPresent(announce: true)
            }
            refreshNow()
            // The route check is a couple of local system calls; run it about once a second when it matters.
            if (lockBlockedByTunnelOff || isLockActive || isViewingSetupCheck) && (!isSceneActive || pollTick % 2 == 0) {
                refreshTunnelRoute()
            }
            evaluateLockDrop()
        }
    }

    func handleScenePhaseChange(_ isActive: Bool) {
        isSceneActive = isActive
        if isActive {
            handleSceneActive()
        }
    }

    func handleSceneActive() {
        Task { await refreshNotificationStatus() }
        ingestPushedPairingFileIfPresent(announce: true)
        keepAlive.requestLocationPermission()
        if isLockActive && status.state != "resetting" {
            _ = pinlock_nudge_reconnect()
        }
        refreshNow(includeLogs: isViewingDiagnostics)
    }

    func refreshLogsNow() {
        let logsJson = takeRustString(pinlock_get_logs_json())
        if let data = logsJson.data(using: .utf8),
           let decodedLogs = try? JSONDecoder().decode([String].self, from: data),
           logs != decodedLogs
        {
            logs = decodedLogs
        }
    }

    func refreshNow(includeLogs: Bool = false) {
        let prevState = status.state
        let prevDdi = status.ddi_status

        let statusJson = takeRustString(pinlock_get_status_json())
        if let data = statusJson.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(EngineStatusPayload.self, from: data),
           status != decoded
        {
            status = decoded
            let keepAliveStates: Set<String> = [
                "starting_vpn", "connecting", "mounting_ddi", "reconnecting", "locked"
            ]
            keepAlive.setKeepAliveActive(keepAliveStates.contains(decoded.state))

            if decoded.state == "locked", let lat = decoded.locked_lat, let lng = decoded.locked_lng {
                recordLastPin(at: CLLocationCoordinate2D(latitude: lat, longitude: lng), isNewLock: prevState != "locked")
            }

            if prevState != "locked" && decoded.state == "locked" {
                if notificationStatus == .notDetermined {
                    // Ask once a lock works, when "alert me if this drops" makes sense to the user.
                    Task { await requestNotificationPermission() }
                }
                if !sentVpnConfigs.contains(vpnAppChoice.rawValue) {
                    sentVpnConfigs.insert(vpnAppChoice.rawValue)
                    UserDefaults.standard.set(Array(sentVpnConfigs), forKey: sentVpnConfigsKey)
                }
                successHaptic += 1
                let label = selectedPlaceName ?? String(
                    format: "%.4f, %.4f",
                    decoded.locked_lat ?? 0,
                    decoded.locked_lng ?? 0
                )
                showToast("Location Locked", subtitle: label, icon: "lock.fill", style: .success)
            } else if prevState == "pairing" && decoded.state != "pairing" {
                let lowered = decoded.message.lowercased()
                if decoded.state == "error" || (decoded.state == "idle" && lowered.contains("failed")) {
                    lastPairingFeedback = PairingFeedback(message: decoded.message, isError: true)
                    errorHaptic += 1
                    showToast("On-Device Pairing Failed", subtitle: friendlyErrorAdvice, icon: "exclamationmark.triangle.fill", style: .error)
                } else if decoded.state == "idle" && decoded.pairing_mode == "remote_pairing" {
                    lastPairingFeedback = PairingFeedback(message: "On-device Remote Pairing saved and ready!", isError: false)
                    successHaptic += 1
                    showToast("iPhone Paired", subtitle: "Ready to lock locations", icon: "checkmark.seal.fill", style: .success)
                }
            } else if prevState != "error" && decoded.state == "error" {
                errorHaptic += 1
                showToast("Connection Needs Attention", subtitle: friendlyErrorAdvice, icon: "exclamationmark.triangle.fill", style: .error)
            } else if ["resetting", "locked", "reconnecting", "error", "connecting", "starting_vpn", "mounting_ddi"].contains(prevState)
                && decoded.state == "idle"
            {
                keepAlive.setKeepAliveActive(false)
                keepAlive.forceRefreshRealLocation()
                if decoded.message.lowercased().contains("airplane mode") {
                    isWaitingForRealFix = false
                    showRealFixRecoveryHint = false
                    realFixHintTask?.cancel()
                    warningHaptic += 1
                    showToast(
                        "Reset Needs Airplane Mode",
                        subtitle: "Turn Airplane Mode ON for 3s, tap Force Reset GPS, then turn it OFF",
                        icon: "airplane",
                        style: .warning
                    )
                } else if decoded.message.lowercased().contains("wireguard")
                    || decoded.message.lowercased().contains("clash mi")
                {
                    isWaitingForRealFix = false
                    showRealFixRecoveryHint = false
                    realFixHintTask?.cancel()
                    warningHaptic += 1
                    showToast(
                        "PinLock Stopped",
                        subtitle: "Turn \(vpnAppChoice.shortName) ON & tap Force Reset GPS if stuck",
                        icon: "exclamationmark.triangle.fill",
                        style: .warning
                    )
                } else {
                    if isWaitingForRealFix {
                        scheduleRealFixRecoveryCheck()
                    }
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
                showToast("Developer Image Cached", subtitle: "No need to re-download 70 MB from GitHub", icon: "checkmark.circle.fill", style: .success)
            } else if prevDdi == "downloading" && decoded.ddi_status == "error" {
                errorHaptic += 1
                showToast("Developer Image Download Failed", subtitle: "Check Wi-Fi and try again", icon: "xmark.circle.fill", style: .error)
            }
        }

        if includeLogs || isViewingDiagnostics {
            refreshLogsNow()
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
        let target = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        let locked = CLLocation(latitude: lat, longitude: lng)
        return target.distance(from: locked) < 15.0
    }

    func isCoordinateSaved(_ coord: CLLocationCoordinate2D) -> Bool {
        let target = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        return favorites.contains {
            let saved = CLLocation(latitude: $0.latitude, longitude: $0.longitude)
            return target.distance(from: saved) < 25.0
        }
    }

    private func savePairingData(_ data: Data) -> Int32 {
        data.withUnsafeBytes { rawBuf -> Int32 in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return pinlock_save_pairing_file(base, data.count)
        }
    }

    /// Validates a pairing file that PinLock-Setup pushed into the user-visible Documents inbox,
    /// installs it into private storage, and deletes the exposed copy.
    func ingestPushedPairingFileIfPresent(announce: Bool) {
        guard let url = PinLockDataStorage.pushedPairingFileURL,
              FileManager.default.fileExists(atPath: url.path)
        else { return }

        let data = try? PinLockDataStorage.readPairingFile(at: url)
        let rc = data.map { savePairingData($0) } ?? -1
        try? FileManager.default.removeItem(at: url)
        PinLockDataStorage.removeInboxDirectoryIfEmpty()
        refreshNow()

        guard announce else { return }
        if rc == 0 {
            successHaptic += 1
            showToast("Pairing File Installed", subtitle: "Received from PinLock-Setup", icon: "checkmark.seal.fill", style: .success)
        } else {
            errorHaptic += 1
            showToast("Invalid Pairing File", subtitle: "Run PinLock-Setup again over USB", icon: "xmark.circle.fill", style: .error)
        }
    }

    func importPairingFile(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            guard let data = try PinLockDataStorage.readPairingFile(at: url) else {
                errorHaptic += 1
                showToast("Invalid Pairing File", subtitle: "File is empty or too large — choose PinLock.rppairing", icon: "xmark.circle.fill", style: .error)
                return
            }
            let rc = savePairingData(data)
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

    /// Locks GPS to `coord`. Unless `skipTunnelCheck` is set, first confirms the loopback VPN is on,
    /// so the user gets an immediate, specific message instead of a timeout.
    func lockLocation(_ coord: CLLocationCoordinate2D, skipTunnelCheck: Bool = false) {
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

        if !skipTunnelCheck {
            refreshTunnelRoute()
            if tunnelRoute.vpnIsOff {
                lockBlockedByTunnelOff = true
                errorHaptic += 1
                showToast(
                    "\(vpnAppChoice.shortName) Is Off",
                    subtitle: "Turn on the PinLock profile, then lock again",
                    icon: "exclamationmark.triangle.fill",
                    style: .error
                )
                return
            }
        }
        lockBlockedByTunnelOff = false
        pendingLockTarget = (coord, selectedPlaceName)

        let wasLocked = isLocked
        selectionHaptic += 1
        realFixHintTask?.cancel()
        isWaitingForRealFix = false
        showRealFixRecoveryHint = false
        lastLocationErrorCode = nil
        keepAlive.requestLocationPermission()
        let rc = pinlock_lock_location(coord.latitude, coord.longitude)
        if rc != 0 {
            errorHaptic += 1
            showToast("Could Not Start Lock", subtitle: "Open Settings to verify setup", icon: "xmark.circle.fill", style: .error)
        } else {
            if !wasLocked {
                showToast("Locking Location…", subtitle: "Connecting through \(vpnAppChoice.shortName) tunnel", icon: "lock.rotation", style: .info)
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

    func refreshRealLocation() {
        selectionHaptic += 1
        isWaitingForRealFix = true
        showRealFixRecoveryHint = false
        lastLocationErrorCode = nil
        keepAlive.forceRefreshRealLocation()
        scheduleRealFixRecoveryCheck()
        showToast("Refreshing Real GPS…", subtitle: "Requesting fresh Wi-Fi/GPS fix", icon: "location.magnifyingglass", style: .info)
    }

    private func performReset(force: Bool) {
        lockDropTracker.userRequestedReset()
        notifier.clearLockStatus()
        lockBlockedByTunnelOff = false
        realFixHintTask?.cancel()
        keepAlive.setKeepAliveActive(false)
        lastResetAt = Date()
        liveCoordinate = nil
        realLocationAccuracy = nil
        lastLocationErrorCode = nil
        isWaitingForRealFix = true
        showRealFixRecoveryHint = false

        let rc = pinlock_reset_location()

        selectionHaptic += 1
        if rc == 0 {
            scheduleRealFixRecoveryCheck()
            showToast(
                force ? "Forcing Real GPS Reset…" : "Resetting to Real GPS…",
                subtitle: "Clearing simulated location",
                icon: "location.slash.fill",
                style: .info
            )
        } else {
            isWaitingForRealFix = false
            errorHaptic += 1
            showToast(
                "Could Not Start Reset",
                subtitle: "Turn \(vpnAppChoice.shortName) ON and try again",
                icon: "exclamationmark.triangle.fill",
                style: .error
            )
        }
        refreshNow()
    }

    private func scheduleRealFixRecoveryCheck() {
        realFixHintTask?.cancel()
        realFixHintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self else { return }
            if self.status.state == "idle" && self.isWaitingForRealFix {
                self.showRealFixRecoveryHint = true
            }
        }
    }

    func downloadDdi() {
        if status.has_cached_ddi {
            successHaptic += 1
            showToast("Developer Image Cached", subtitle: "Already cached on this iPhone", icon: "checkmark.circle.fill", style: .success)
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
        showToast("Downloading Developer Image…", subtitle: "About 70 MB — stay on Wi-Fi", icon: "icloud.and.arrow.down", style: .info)
        refreshNow()
    }

    func selectVpnApp(_ choice: VpnAppChoice) {
        vpnAppChoice = choice
        UserDefaults.standard.set(choice.rawValue, forKey: vpnAppChoiceKey)
        setTunnelConfig(deviceIP: status.device_ip, useInternalWG: choice.usesInternalWg)
    }

    func setTunnelConfig(deviceIP: String, useInternalWG: Bool) {
        let resolvedChoice: VpnAppChoice = useInternalWG ? .wireguard : .clashMi
        vpnAppChoice = resolvedChoice
        UserDefaults.standard.set(resolvedChoice.rawValue, forKey: vpnAppChoiceKey)

        let rc = deviceIP.withCString { cstr in
            pinlock_set_config(cstr, useInternalWG ? 1 : 0)
        }
        refreshNow()
        if rc == 0 {
            successHaptic += 1
            showToast(
                "Tunnel Setting Saved",
                subtitle: useInternalWG ? "WireGuard mode (\(deviceIP))" : "Clash Mi / Loopback mode (\(deviceIP))",
                icon: "checkmark.circle.fill",
                style: .success
            )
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
        if isLockActive {
            let msg = "Reset your active location lock before running on-device pairing."
            lastPairingFeedback = PairingFeedback(message: msg, isError: true)
            errorHaptic += 1
            showToast("Reset Lock First", subtitle: "Reset GPS before pairing on-device", icon: "exclamationmark.triangle.fill", style: .warning)
            return
        }
        selectionHaptic += 1
        lastPairingFeedback = nil
        let rc = pinlock_pair_on_device()
        refreshNow()
        if rc == 0 {
            showToast("Pairing Started…", subtitle: "Waiting for iOS prompt (times out in 12s)", icon: "link.badge.plus", style: .info)
        } else {
            let msg = "Could not start on-device pairing — ensure \(vpnAppChoice.shortName) is ON."
            lastPairingFeedback = PairingFeedback(message: msg, isError: true)
            errorHaptic += 1
            showToast("Could Not Start Pairing", subtitle: "Make sure \(vpnAppChoice.shortName) is turned ON", icon: "xmark.circle.fill", style: .error)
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
        // Contains the WireGuard private key: keep it off Universal Clipboard and expire it.
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: conf]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
        )
        successHaptic += 1
        showToast("WireGuard Config Copied", subtitle: "Paste into WireGuard within 2 minutes", icon: "doc.on.doc.fill", style: .success)
    }

    func clashMiConfigText() -> String {
        takeRustString(pinlock_get_clash_mi_config())
    }

    func importIntoClashMiDirectly() async -> Bool {
        let yaml = clashMiConfigText()
        guard !yaml.isEmpty else {
            errorHaptic += 1
            showToast("Could Not Create Config", subtitle: "Try restarting PinLock", icon: "xmark.circle.fill", style: .error)
            return false
        }
        guard let localURL = await clashConfigServer.serve(yaml: yaml) else {
            return false
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        guard let encoded = localURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return false
        }
        let candidates = [
            "clashmi://install-config?url=\(encoded)&name=PinLock",
            "clash://install-config?url=\(encoded)&name=PinLock"
        ]
        for raw in candidates {
            guard let schemeURL = URL(string: raw),
                  UIApplication.shared.canOpenURL(schemeURL)
            else { continue }
            let opened = await UIApplication.shared.open(schemeURL)
            if opened {
                markVpnConfigSent(for: .clashMi, showToastMessage: false)
                successHaptic += 1
                showToast("Opening Clash Mi…", subtitle: "Pick No Overwrite when importing", icon: "arrow.up.forward.app.fill", style: .success)
                return true
            }
        }
        return false
    }

    func copyClashMiConfig() {
        let yaml = clashMiConfigText()
        guard !yaml.isEmpty else { return }
        UIPasteboard.general.string = yaml
        successHaptic += 1
        showToast("Clash Mi YAML Copied", subtitle: "Import in Clash Mi with No Overwrite", icon: "doc.on.doc.fill", style: .success)
    }

    func copyCoordinates(_ coord: CLLocationCoordinate2D) {
        let formatted = String(format: "%.6f, %.6f", coord.latitude, coord.longitude)
        UIPasteboard.general.string = formatted
        selectionHaptic += 1
        showToast("Coordinates Copied", subtitle: formatted, icon: "doc.on.doc.fill", style: .success)
    }

    func copyDiagnosticLogs() {
        refreshLogsNow()
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: logs.joined(separator: "\n")]],
            options: [.localOnly: true]
        )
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

    func exportClashMiConfigURL() -> URL? {
        let yaml = clashMiConfigText()
        guard !yaml.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PinLock-ClashMi.yaml")
        do {
            try yaml.write(to: url, atomically: true, encoding: .utf8)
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

        let target = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if let existingIdx = favorites.firstIndex(where: {
            let saved = CLLocation(latitude: $0.latitude, longitude: $0.longitude)
            return target.distance(from: saved) < 25.0
        }) {
            favorites[existingIdx].name = label
            favorites[existingIdx].subtitle = subtitle
            saveFavorites()
            successHaptic += 1
            showToast("Updated Saved Place", subtitle: label, icon: "star.fill", style: .success)
            return
        }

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

    private func handleLocationSample(_ location: CLLocation) {
        guard status.state != "resetting",
              location.horizontalAccuracy > 0
        else { return }

        if status.state == "idle" {
            guard location.sourceInformation?.isSimulatedBySoftware != true,
                  location.timestamp >= lastResetAt
            else { return }

            realLocationAccuracy = location.horizontalAccuracy
            lastLocationErrorCode = nil

            if location.horizontalAccuracy <= 100 {
                isWaitingForRealFix = false
                showRealFixRecoveryHint = false
                realFixHintTask?.cancel()
            } else if isWaitingForRealFix {
                showRealFixRecoveryHint = true
            }
        }

        if let prev = liveCoordinate {
            let prevCL = CLLocation(latitude: prev.latitude, longitude: prev.longitude)
            if prevCL.distance(from: location) < 2.0 {
                return
            }
        }
        liveCoordinate = location.coordinate
        liveCoordinateVersion += 1
    }

    private func handleLocationError(_ error: Error) {
        guard status.state == "idle", isWaitingForRealFix else { return }
        if let clErr = error as? CLError {
            lastLocationErrorCode = clErr.code.rawValue
            if clErr.code == .locationUnknown {
                showRealFixRecoveryHint = true
            }
        }
    }

    private func wireCallbacks() {
        keepAlive.onLocationSample = { [weak self] location in
            self?.handleLocationSample(location)
        }
        keepAlive.onLocationError = { [weak self] error in
            self?.handleLocationError(error)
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

    // MARK: - Loopback VPN check

    /// Re-checks whether traffic to the tunnel IP would go through the loopback VPN. Sends nothing.
    @discardableResult
    func refreshTunnelRoute() -> TunnelRoute {
        let route = TunnelPreflight.currentRoute(
            deviceIP: status.device_ip,
            port: status.rp_port,
            expectedClientIP: status.client_ip
        )
        if route != tunnelRoute {
            tunnelRoute = route
        }
        if lockBlockedByTunnelOff && route.staysInsideTunnel {
            lockBlockedByTunnelOff = false
            if isSceneActive {
                successHaptic += 1
                showToast(
                    "\(vpnAppChoice.shortName) Is On",
                    subtitle: "Tap Lock Location Here to pin GPS",
                    icon: "checkmark.circle.fill",
                    style: .success
                )
            }
        }
        return route
    }

    /// URL that opens the selected VPN app, when it supports one and is installed.
    var vpnAppURL: URL? {
        guard vpnAppChoice == .clashMi,
              let url = URL(string: "clashmi://"),
              UIApplication.shared.canOpenURL(url)
        else { return nil }
        return url
    }

    /// Opens a TCP connection to the iPhone's Remote Pairing port through the tunnel. Only runs when the
    /// connection would stay inside a VPN tunnel, so nothing is sent to the real network.
    func testTunnelConnection() async {
        guard refreshTunnelRoute().staysInsideTunnel else {
            connectionTestPassed = nil
            return
        }
        isTestingConnection = true
        let reachable = await ConnectionProbe.canConnect(host: status.device_ip, port: status.rp_port)
        isTestingConnection = false
        connectionTestPassed = reachable
    }

    // MARK: - Last pin

    func forgetLastPin() {
        lastPin = nil
        UserDefaults.standard.removeObject(forKey: lastPinKey)
        selectionHaptic += 1
        showToast("Removed Last Pin", icon: "trash", style: .info)
    }

    private func recordLastPin(at coordinate: CLLocationCoordinate2D, isNewLock: Bool) {
        let knownName = pendingLockTarget.flatMap { target in
            target.coordinate.isWithin(25, of: coordinate) ? target.name : nil
        }
        if var existing = lastPin, existing.coordinate.isWithin(25, of: coordinate) {
            var changed = false
            if existing.name == nil, let knownName {
                existing.name = knownName
                changed = true
            }
            if isNewLock {
                existing.lockedAt = .now
                changed = true
            }
            guard changed else { return }
            lastPin = existing
        } else {
            lastPin = LastPin(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                name: knownName,
                lockedAt: .now
            )
        }
        saveLastPin()
    }

    private func loadLastPin() {
        guard let data = UserDefaults.standard.data(forKey: lastPinKey),
              let decoded = try? JSONDecoder().decode(LastPin.self, from: data)
        else { return }
        lastPin = decoded
    }

    private func saveLastPin() {
        guard let lastPin, let data = try? JSONEncoder().encode(lastPin) else { return }
        UserDefaults.standard.set(data, forKey: lastPinKey)
    }

    // MARK: - Alerts

    var canPostAlerts: Bool {
        notificationStatus == .authorized || notificationStatus == .provisional || notificationStatus == .ephemeral
    }

    func refreshNotificationStatus() async {
        let current = await notifier.authorizationStatus()
        if current != notificationStatus {
            notificationStatus = current
        }
    }

    func requestNotificationPermission() async {
        await notifier.requestAuthorization()
        await refreshNotificationStatus()
        await scheduleSigningRemindersIfAllowed()
    }

    private func scheduleSigningRemindersIfAllowed() async {
        guard canPostAlerts, let signingProfile else { return }
        await notifier.scheduleSigningReminders(expiresAt: signingProfile.expirationDate)
    }

    private func announceSigningExpiryIfNeeded() {
        guard let signingProfile, signingProfile.expiresSoon(), signingProfile.timeRemaining() > 0 else { return }
        warningHaptic += 1
        showToast(
            "PinLock Expires Soon",
            subtitle: "It stops opening \(signingProfile.expirationDate.formatted(.relative(presentation: .named))). Re-sign it with your sideloader.",
            icon: "clock.badge.exclamationmark",
            style: .warning
        )
    }

    private var lockLostMessage: String {
        let vpn = vpnAppChoice.shortName
        if tunnelRoute.vpnIsOff {
            return "\(vpn) is off, so your iPhone is using real GPS. Turn \(vpn) back on, then open PinLock."
        }
        if status.state == "error" {
            return "Your iPhone is using real GPS. Open PinLock to reconnect."
        }
        return "Your iPhone is using real GPS while PinLock reconnects."
    }

    private func evaluateLockDrop() {
        guard let event = lockDropTracker.observe(state: status.state, at: .now, appIsActive: isSceneActive) else { return }
        switch event {
        case .dropped:
            guard canPostAlerts else { return }
            let body = lockLostMessage
            Task { await notifier.postLockStatus(title: "Location Lock Lost", body: body) }
        case .stopped:
            guard canPostAlerts else { return }
            Task {
                await notifier.postLockStatus(
                    title: "Location Lock Stopped",
                    body: "Your iPhone is back on real GPS. Open PinLock to lock your location again."
                )
            }
        case .restored:
            notifier.clearLockStatus()
            guard canPostAlerts, !isSceneActive else { return }
            let place = lastPin?.displayName ?? "your pin"
            Task { await notifier.postLockStatus(title: "Location Lock Restored", body: "Pinned to \(place).") }
        }
    }

    private func observeTermination() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillTerminate()
            }
        }
    }

    /// Swiping PinLock away ends the lock. Tell the user, since nothing on screen will.
    private func handleWillTerminate() {
        guard isLockActive, status.state != "resetting", canPostAlerts else { return }
        notifier.postAppClosedBeforeExit(
            title: "PinLock Was Closed",
            body: "Your iPhone is back on real GPS. Open PinLock to lock your location again."
        )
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
