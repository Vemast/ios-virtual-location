import Darwin
import Foundation

/// Works out whether traffic to PinLock's tunnel IP would go through the loopback VPN, without sending anything.
///
/// Connecting a UDP socket only performs a route lookup; no packet leaves the device. The local address the
/// kernel picks for that route tells us which interface the traffic would use: PinLock's Clash Mi and
/// WireGuard profiles give the VPN interface the tunnel client address (`10.7.0.2` for device IP `10.7.0.1`).
enum TunnelPreflight {
    /// Result of asking the kernel for a route to the tunnel IP.
    enum RouteLookup: Equatable, Sendable {
        case source(address: String)
        case noRoute
        case failed
    }

    static func currentRoute(deviceIP: String, port: UInt16, expectedClientIP: String) -> TunnelRoute {
        let lookup = lookUpRoute(toIPv4: deviceIP, port: port)
        let interface: String? = if case let .source(address) = lookup {
            interfaceName(forIPv4: address)
        } else {
            nil
        }
        return classify(lookup, interface: interface, expectedClientIP: expectedClientIP)
    }

    /// Pure classification step, separated so it can be unit tested.
    static func classify(_ lookup: RouteLookup, interface: String?, expectedClientIP: String) -> TunnelRoute {
        switch lookup {
        case .failed:
            return .unknown
        case .noRoute:
            return .noRoute
        case let .source(address):
            guard let interface else { return .unknown }
            if isTunnelInterface(interface) {
                return address == expectedClientIP ? .pinLockTunnel(interface: interface) : .otherTunnel(interface: interface)
            }
            return .physicalNetwork(interface: interface)
        }
    }

    static func isTunnelInterface(_ name: String) -> Bool {
        ["utun", "ipsec", "tun", "ppp"].contains { name.hasPrefix($0) }
    }

    static func lookUpRoute(toIPv4 host: String, port: UInt16) -> RouteLookup {
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &destination.sin_addr) == 1 else { return .failed }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return .failed }
        defer { close(fd) }

        let connected = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected != 0 {
            switch errno {
            case ENETUNREACH, EHOSTUNREACH, EADDRNOTAVAIL: return .noRoute
            default: return .failed
            }
        }

        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard named == 0, let address = ipv4String(local.sin_addr) else { return .failed }
        return .source(address: address)
    }

    /// Name of the interface (for example `utun4` or `en0`) that owns `address`.
    static func interfaceName(forIPv4 address: String) -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let socketAddress = entry.pointee.ifa_addr,
                  socketAddress.pointee.sa_family == sa_family_t(AF_INET)
            else { continue }
            let inAddress = socketAddress.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            if ipv4String(inAddress) == address {
                return String(cString: entry.pointee.ifa_name)
            }
        }
        return nil
    }

    private static func ipv4String(_ address: in_addr) -> String? {
        var address = address
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in
            pointer.baseAddress.map { String(cString: $0) }
        }
    }
}
