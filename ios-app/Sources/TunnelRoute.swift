import Foundation

/// How iOS would route a connection to PinLock's tunnel IP (for example `10.7.0.1`) right now.
enum TunnelRoute: Equatable, Sendable {
    /// Routed through a VPN interface that carries PinLock's tunnel client address (for example `10.7.0.2`).
    case pinLockTunnel(interface: String)
    /// Routed through a VPN interface with a different address: another VPN is on,
    /// or the VPN app still has an older PinLock profile for a different tunnel IP.
    case otherTunnel(interface: String)
    /// Routed over Wi-Fi, cellular, or another non-VPN interface: the loopback VPN is off.
    case physicalNetwork(interface: String)
    /// No route at all, for example Airplane Mode with the loopback VPN off.
    case noRoute
    /// The check could not run. Never block on this.
    case unknown

    /// True only when PinLock is certain the loopback VPN is not carrying its traffic.
    var vpnIsOff: Bool {
        switch self {
        case .physicalNetwork, .noRoute: true
        case .pinLockTunnel, .otherTunnel, .unknown: false
        }
    }

    /// True when a connection attempt would stay inside a VPN tunnel instead of reaching the real network.
    var staysInsideTunnel: Bool {
        switch self {
        case .pinLockTunnel, .otherTunnel: true
        case .physicalNetwork, .noRoute, .unknown: false
        }
    }
}
