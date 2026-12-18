import Testing
@testable import PinLock

struct TunnelPreflightTests {
    private static let routeCases: [(TunnelPreflight.RouteLookup, String?, TunnelRoute)] = [
        (.source(address: "10.7.0.2"), "utun4", .pinLockTunnel(interface: "utun4")),
        (.source(address: "10.8.0.6"), "utun5", .otherTunnel(interface: "utun5")),
        (.source(address: "192.168.1.20"), "en0", .physicalNetwork(interface: "en0")),
        (.source(address: "100.64.3.9"), "pdp_ip0", .physicalNetwork(interface: "pdp_ip0")),
        (.noRoute, nil, .noRoute),
        (.failed, nil, .unknown),
    ]

    @Test(arguments: routeCases)
    func classifiesRoutes(lookup: TunnelPreflight.RouteLookup, interface: String?, expected: TunnelRoute) {
        #expect(TunnelPreflight.classify(lookup, interface: interface, expectedClientIP: "10.7.0.2") == expected)
    }

    @Test func onlyACertainlyMissingTunnelBlocksLocking() {
        #expect(TunnelRoute.physicalNetwork(interface: "en0").vpnIsOff)
        #expect(TunnelRoute.noRoute.vpnIsOff)
        #expect(TunnelRoute.pinLockTunnel(interface: "utun4").vpnIsOff == false)
        #expect(TunnelRoute.otherTunnel(interface: "utun5").vpnIsOff == false)
        #expect(TunnelRoute.unknown.vpnIsOff == false, "An unknown route must never block locking")
    }

    @Test func connectionTestOnlyRunsInsideATunnel() {
        #expect(TunnelRoute.pinLockTunnel(interface: "utun4").staysInsideTunnel)
        #expect(TunnelRoute.physicalNetwork(interface: "en0").staysInsideTunnel == false)
        #expect(TunnelRoute.unknown.staysInsideTunnel == false)
    }

    @Test func realRouteLookupFindsLoopback() {
        let lookup = TunnelPreflight.lookUpRoute(toIPv4: "127.0.0.1", port: 49152)
        #expect(lookup == .source(address: "127.0.0.1"))
        #expect(TunnelPreflight.interfaceName(forIPv4: "127.0.0.1") == "lo0")
    }

    @Test func invalidAddressIsUnknownNotOff() {
        #expect(TunnelPreflight.lookUpRoute(toIPv4: "not-an-ip", port: 49152) == .failed)
        #expect(TunnelPreflight.currentRoute(deviceIP: "not-an-ip", port: 49152, expectedClientIP: "10.7.0.2") == .unknown)
    }
}
