import Foundation
import Network
import os

/// Opens (and immediately closes) a TCP connection to check that PinLock can reach the iPhone's
/// Remote Pairing service through the loopback tunnel. Nothing is sent over the connection.
enum ConnectionProbe {
    static func canConnect(host: String, port: UInt16, timeout: TimeInterval = 4) async -> Bool {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
        let outcome = OneShotResult()
        // Network.framework delivers callbacks on a dispatch queue.
        let queue = DispatchQueue(label: "org.pinlock.connection-probe")

        let reachable = await withCheckedContinuation { continuation in
            outcome.install(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    outcome.finish(true)
                case .failed, .cancelled, .waiting:
                    // `.waiting` covers refused connections and missing routes.
                    outcome.finish(false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                outcome.finish(false)
            }
        }
        connection.cancel()
        return reachable
    }
}

/// Resumes a continuation exactly once, whichever callback finishes first.
private final class OneShotResult: Sendable {
    private let continuation = OSAllocatedUnfairLock<CheckedContinuation<Bool, Never>?>(initialState: nil)

    func install(_ newContinuation: CheckedContinuation<Bool, Never>) {
        continuation.withLock { $0 = newContinuation }
    }

    func finish(_ value: Bool) {
        let pending = continuation.withLock { state -> CheckedContinuation<Bool, Never>? in
            defer { state = nil }
            return state
        }
        pending?.resume(returning: value)
    }
}
