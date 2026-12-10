import Foundation
import Network

@MainActor
final class NetworkMonitor {
    var isOnline = true
    var interfaceLabel = "Online"

    var onPathChanged: ((_ isOnline: Bool, _ label: String, _ isInitial: Bool) -> Void)?

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.vemast.pinlock.network")
    private var hasReceivedInitial = false

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let label: String
            if !online {
                label = "Offline"
            } else if path.usesInterfaceType(.wifi) {
                label = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                label = "Cellular"
            } else if path.usesInterfaceType(.wiredEthernet) {
                label = "Ethernet"
            } else {
                label = "Online"
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = self.isOnline != online || self.interfaceLabel != label
                self.isOnline = online
                self.interfaceLabel = label
                let initial = !self.hasReceivedInitial
                self.hasReceivedInitial = true
                if initial || changed {
                    self.onPathChanged?(online, label, initial)
                }
            }
        }
        monitor.start(queue: queue)
    }

    func stop() {
        monitor.cancel()
    }
}
