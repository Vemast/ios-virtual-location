import Foundation

@MainActor
final class BonjourDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    var onDiscoveredPort: ((UInt16) -> Void)?
    var onStatusChange: ((String, Bool) -> Void)?

    private var browser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []
    private var timeoutTask: Task<Void, Never>?

    func start() {
        stop()
        let browser = NetServiceBrowser()
        browser.delegate = self
        self.browser = browser
        onStatusChange?("Scanning for Apple Pairing service…", true)
        browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")

        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self else { return }
            if self.resolvingServices.isEmpty {
                self.onStatusChange?("Using default port (49152)", false)
            }
        }
    }

    func stop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        browser?.stop()
        browser = nil
        resolvingServices.forEach { $0.stop() }
        resolvingServices.removeAll()
    }

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            service.delegate = self
            self.resolvingServices.append(service)
            service.resolve(withTimeout: 5.0)
        }
    }

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        Task { @MainActor [weak self] in
            self?.onStatusChange?("Auto-scan unavailable (using port 49152)", false)
        }
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        let port = sender.port
        guard port > 0, port <= Int(UInt16.max) else { return }
        let resolved = UInt16(port)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.timeoutTask?.cancel()
            self.onDiscoveredPort?(resolved)
            self.onStatusChange?("Detected service on port \(resolved)", false)
        }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        Task { @MainActor [weak self] in
            self?.resolvingServices.removeAll { $0 === sender }
        }
    }
}
