import Combine
import CoreLocation
import Foundation

struct EngineStatusPayload: Codable, Equatable {
    var state: String
    var message: String
    var locked_lat: Double?
    var locked_lng: Double?
    var wg_running: Bool
    var wg_port: UInt16
    var has_pairing_file: Bool
    var pairing_mode: String
    var has_cached_ddi: Bool
    var device_ip: String
    var use_internal_wg: Bool
    var rp_port: UInt16

    static let empty = EngineStatusPayload(
        state: "idle",
        message: "Ready",
        locked_lat: nil,
        locked_lng: nil,
        wg_running: false,
        wg_port: 51820,
        has_pairing_file: false,
        pairing_mode: "none",
        has_cached_ddi: false,
        device_ip: "10.7.0.1",
        use_internal_wg: true,
        rp_port: 49152
    )
}

struct SavedLocation: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var latitude: Double
    var longitude: Double
}

@MainActor
final class PinLockStore: ObservableObject {
    @Published var status: EngineStatusPayload = .empty
    @Published var logs: [String] = []
    @Published var favorites: [SavedLocation] = []
    @Published var liveCoordinate: CLLocationCoordinate2D?
    @Published var locationAuthStatus: CLAuthorizationStatus = .notDetermined
    @Published var alertMessage: String?

    let keepAlive = BackgroundKeepAlive()
    let bonjour = BonjourDiscovery()

    private let favoritesKey = "pinlock.savedLocations.v1"
    private var pollTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dataDir = docsURL.appendingPathComponent("PinLockData", isDirectory: true)
        _ = dataDir.path.withCString { cstr in
            pinlock_init(cstr)
        }

        loadFavorites()
        bindKeepAlive()
        keepAlive.requestLocationPermission()
        bonjour.start()
        refreshNow()
        startPolling()
    }

    deinit {
        pollTask?.cancel()
    }

    private func bindKeepAlive() {
        keepAlive.$liveCoordinate
            .receive(on: DispatchQueue.main)
            .sink { [weak self] coord in
                self?.liveCoordinate = coord
            }
            .store(in: &cancellables)

        keepAlive.$authStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] auth in
                self?.locationAuthStatus = auth
            }
            .store(in: &cancellables)

        bonjour.$discoveredPort
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] port in
                self?.setRpPort(port)
            }
            .store(in: &cancellables)
    }

    private func startPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                self?.refreshNow()
            }
        }
    }

    func refreshNow() {
        let statusJson = takeRustString(pinlock_get_status_json())
        if let data = statusJson.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(EngineStatusPayload.self, from: data)
        {
            status = decoded
            let activeStates: Set<String> = ["starting_vpn", "connecting", "mounting_ddi", "locked"]
            keepAlive.setKeepAliveActive(activeStates.contains(decoded.state))
        }

        let logsJson = takeRustString(pinlock_get_logs_json())
        if let data = logsJson.data(using: .utf8),
           let decodedLogs = try? JSONDecoder().decode([String].self, from: data)
        {
            logs = decodedLogs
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
            if rc != 0 {
                alertMessage = "That file is not a valid Remote Pairing (.rppairing) or Lockdown pairing plist."
            }
            refreshNow()
        } catch {
            alertMessage = "Could not read pairing file: \(error.localizedDescription)"
        }
    }

    func lockLocation(_ coord: CLLocationCoordinate2D) {
        if !status.has_pairing_file {
            alertMessage = "Import your .mobiledevicepairing file in Setup before locking a location."
            return
        }
        keepAlive.requestLocationPermission()
        let rc = pinlock_lock_location(coord.latitude, coord.longitude)
        if rc != 0 {
            alertMessage = "Could not start location lock. Check Setup and Logs."
        }
        refreshNow()
    }

    func resetLocation() {
        _ = pinlock_reset_location()
        keepAlive.setKeepAliveActive(false)
        refreshNow()
    }

    func downloadDdi() {
        _ = pinlock_download_ddi()
        refreshNow()
    }

    func setTunnelConfig(deviceIP: String, useInternalWG: Bool) {
        let rc = deviceIP.withCString { cstr in
            pinlock_set_config(cstr, useInternalWG ? 1 : 0)
        }
        if rc != 0 {
            alertMessage = "Invalid IP address or failed to update tunnel settings."
        }
        refreshNow()
    }

    func setRpPort(_ port: UInt16) {
        guard port > 0 else { return }
        _ = pinlock_set_rp_port(port)
        refreshNow()
    }

    func pairOnDevice() {
        let rc = pinlock_pair_on_device()
        if rc != 0 {
            alertMessage = "Could not start on-device Remote Pairing."
        }
        refreshNow()
    }

    func toggleWgListener(_ start: Bool) {
        let rc = start ? pinlock_start_wg() : pinlock_stop_wg()
        if rc != 0 {
            alertMessage = "Failed to \(start ? "start" : "stop") local WireGuard listener."
        }
        refreshNow()
    }

    func wgConfigText() -> String {
        takeRustString(pinlock_get_wg_config())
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
        let label = trimmed.isEmpty
            ? String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
            : trimmed
        let item = SavedLocation(
            id: UUID(),
            name: label,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        favorites.insert(item, at: 0)
        saveFavorites()
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        saveFavorites()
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
