import Foundation
import MapKit
import SwiftUI

enum VpnAppChoice: String, CaseIterable, Identifiable, Sendable {
    case clashMi = "clash_mi"
    case wireguard = "wireguard"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .clashMi: return "Clash Mi (Recommended)"
        case .wireguard: return "WireGuard"
        }
    }

    var shortName: String {
        switch self {
        case .clashMi: return "Clash Mi"
        case .wireguard: return "WireGuard"
        }
    }

    var usesInternalWg: Bool {
        self == .wireguard
    }
}

enum MapStyleChoice: Int, CaseIterable, Identifiable, Sendable {
    case standard
    case hybrid
    case imagery

    var id: Int { rawValue }

    var menuTitle: String {
        switch self {
        case .standard: return "Standard"
        case .hybrid: return "Hybrid"
        case .imagery: return "Satellite"
        }
    }

    var title: String {
        switch self {
        case .standard: return "Standard Map"
        case .hybrid: return "Hybrid Map"
        case .imagery: return "Satellite Map"
        }
    }

    var iconName: String {
        switch self {
        case .standard: return "map.fill"
        case .hybrid: return "square.stack.3d.up.fill"
        case .imagery: return "globe.americas.fill"
        }
    }

    var mapStyle: MapStyle {
        switch self {
        case .standard: return .standard(elevation: .realistic)
        case .hybrid: return .hybrid(elevation: .realistic)
        case .imagery: return .imagery(elevation: .realistic)
        }
    }
}

struct EngineStatusPayload: Codable, Equatable, Sendable {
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
    /// The VPN client's tunnel address (e.g. `10.7.0.2`), used by `TunnelPreflight`.
    var client_ip: String
    var use_internal_wg: Bool
    var rp_port: UInt16
    var ddi_status: String
    var ddi_message: String
    var reconnect_attempt: UInt32

    init(
        state: String,
        message: String,
        locked_lat: Double?,
        locked_lng: Double?,
        wg_running: Bool,
        wg_port: UInt16,
        has_pairing_file: Bool,
        pairing_mode: String,
        has_cached_ddi: Bool,
        device_ip: String,
        client_ip: String,
        use_internal_wg: Bool,
        rp_port: UInt16,
        ddi_status: String,
        ddi_message: String,
        reconnect_attempt: UInt32
    ) {
        self.state = state
        self.message = message
        self.locked_lat = locked_lat
        self.locked_lng = locked_lng
        self.wg_running = wg_running
        self.wg_port = wg_port
        self.has_pairing_file = has_pairing_file
        self.pairing_mode = pairing_mode
        self.has_cached_ddi = has_cached_ddi
        self.device_ip = device_ip
        self.client_ip = client_ip
        self.use_internal_wg = use_internal_wg
        self.rp_port = rp_port
        self.ddi_status = ddi_status
        self.ddi_message = ddi_message
        self.reconnect_attempt = reconnect_attempt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "idle"
        message = try container.decodeIfPresent(String.self, forKey: .message) ?? "Ready"
        locked_lat = try container.decodeIfPresent(Double.self, forKey: .locked_lat)
        locked_lng = try container.decodeIfPresent(Double.self, forKey: .locked_lng)
        wg_running = try container.decodeIfPresent(Bool.self, forKey: .wg_running) ?? false
        wg_port = try container.decodeIfPresent(UInt16.self, forKey: .wg_port) ?? 51820
        has_pairing_file = try container.decodeIfPresent(Bool.self, forKey: .has_pairing_file) ?? false
        pairing_mode = try container.decodeIfPresent(String.self, forKey: .pairing_mode) ?? "none"
        let cached = try container.decodeIfPresent(Bool.self, forKey: .has_cached_ddi) ?? false
        has_cached_ddi = cached
        device_ip = try container.decodeIfPresent(String.self, forKey: .device_ip) ?? "10.7.0.1"
        client_ip = try container.decodeIfPresent(String.self, forKey: .client_ip) ?? "10.7.0.2"
        use_internal_wg = try container.decodeIfPresent(Bool.self, forKey: .use_internal_wg) ?? false
        rp_port = try container.decodeIfPresent(UInt16.self, forKey: .rp_port) ?? 49152
        ddi_status = try container.decodeIfPresent(String.self, forKey: .ddi_status)
            ?? (cached ? "ready" : "not_downloaded")
        ddi_message = try container.decodeIfPresent(String.self, forKey: .ddi_message)
            ?? (cached ? "Cached on device (~70 MB)" : "Not downloaded yet")
        reconnect_attempt = try container.decodeIfPresent(UInt32.self, forKey: .reconnect_attempt) ?? 0
    }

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
        client_ip: "10.7.0.2",
        use_internal_wg: false,
        rp_port: 49152,
        ddi_status: "not_downloaded",
        ddi_message: "Not downloaded yet (~70 MB)",
        reconnect_attempt: 0
    )
}

struct SavedLocation: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var subtitle: String?
    var latitude: Double
    var longitude: Double
}

struct ToastMessage: Identifiable, Equatable, Sendable {
    enum Style: Sendable, Equatable {
        case success
        case info
        case warning
        case error
    }

    let id: UUID
    let icon: String
    let title: String
    let subtitle: String?
    let style: Style

    init(
        id: UUID = UUID(),
        icon: String,
        title: String,
        subtitle: String? = nil,
        style: Style
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.style = style
    }
}

struct PairingFeedback: Equatable, Sendable {
    let message: String
    let isError: Bool
}

enum ActiveSheet: String, Identifiable {
    case settings
    case favorites
    case onboarding
    case disclaimers

    var id: String { rawValue }
}
