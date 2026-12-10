import Foundation

final class BonjourDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published var discoveredPort: UInt16?
    @Published var statusText: String = "Scanning _remotepairing._tcp..."

    private var browser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []

    func start() {
        stop()
        let b = NetServiceBrowser()
        b.delegate = self
        browser = b
        statusText = "Scanning _remotepairing._tcp..."
        b.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
    }

    func stop() {
        browser?.stop()
        browser = nil
        resolvingServices.forEach { $0.stop() }
        resolvingServices.removeAll()
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        service.delegate = self
        resolvingServices.append(service)
        service.resolve(withTimeout: 5.0)
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        DispatchQueue.main.async {
            self.statusText = "Bonjour scan inactive (using default port)"
        }
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let port = sender.port
        if port > 0 && port <= Int(UInt16.max) {
            let p = UInt16(port)
            DispatchQueue.main.async {
                self.discoveredPort = p
                self.statusText = "Found _remotepairing._tcp on port \(p)"
            }
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        resolvingServices.removeAll { $0 === sender }
    }
}
