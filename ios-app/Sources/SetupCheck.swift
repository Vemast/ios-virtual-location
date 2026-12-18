import Foundation

/// One row of Settings → Setup Check.
struct SetupCheck: Identifiable, Equatable {
    enum Status: Equatable {
        case ready
        case attention
        case problem
        case info

        /// Counted in the "N to fix" summary.
        var needsFixing: Bool {
            self == .attention || self == .problem
        }
    }

    enum Action: Equatable {
        case importPairingFile
        case openSetupGuide
        case sendVpnConfig
        case openVpnApp
        case openSystemSettings
        case requestLocationPermission
        case enableAlerts
        case downloadOfflineSupport
        case testConnection
    }

    let id: String
    let title: String
    let detail: String
    let status: Status
    var action: Action?
    var actionTitle: String?
}
