import CoreLocation
import Foundation
import UserNotifications

extension PinLockStore {
    /// Everything PinLock needs to lock reliably, in the order a user would fix it.
    var setupChecks: [SetupCheck] {
        [
            pairingCheck,
            tunnelCheck,
            connectionCheck,
            locationCheck,
            alertsCheck,
            signingCheck,
            offlineSupportCheck,
            networkCheck,
        ].compactMap(\.self)
    }

    var setupIssueCount: Int {
        setupChecks.count { $0.status.needsFixing }
    }

    private var vpnName: String { vpnAppChoice.shortName }

    private var pairingCheck: SetupCheck {
        if status.pairing_mode == "remote_pairing" {
            return SetupCheck(id: "pairing", title: "Pairing File", detail: "Installed and ready.", status: .ready)
        }
        if status.has_pairing_file {
            return SetupCheck(
                id: "pairing",
                title: "Pairing File",
                detail: "This is an older pairing file. iOS 26 and later need PinLock.rppairing from PinLock-Setup.",
                status: .attention,
                action: .importPairingFile,
                actionTitle: "Import"
            )
        }
        return SetupCheck(
            id: "pairing",
            title: "Pairing File",
            detail: "Missing. Run PinLock-Setup on your computer with this iPhone connected by USB.",
            status: .problem,
            action: .openSetupGuide,
            actionTitle: "Setup Guide"
        )
    }

    private var tunnelCheck: SetupCheck {
        let title = "\(vpnName) Tunnel"
        switch tunnelRoute {
        case .pinLockTunnel:
            return SetupCheck(id: "tunnel", title: title, detail: "On. PinLock's traffic stays on this iPhone.", status: .ready)
        case .otherTunnel:
            return SetupCheck(
                id: "tunnel",
                title: title,
                detail: "A VPN is on, but it isn't PinLock's profile. Select the PinLock profile in \(vpnName), or send the config again if you changed the tunnel IP.",
                status: .attention,
                action: .sendVpnConfig,
                actionTitle: "Send Config"
            )
        case .physicalNetwork, .noRoute:
            let canOpen = vpnAppURL != nil && hasSentCurrentVpnConfig
            return SetupCheck(
                id: "tunnel",
                title: title,
                detail: hasSentCurrentVpnConfig
                    ? "Off. Turn on the PinLock profile in \(vpnName) before locking."
                    : "Off. Send PinLock's config to \(vpnName), then turn the profile on.",
                status: .problem,
                action: canOpen ? .openVpnApp : .sendVpnConfig,
                actionTitle: canOpen ? "Open" : "Send Config"
            )
        case .unknown:
            return SetupCheck(id: "tunnel", title: title, detail: "Couldn't check the tunnel right now.", status: .info)
        }
    }

    private var connectionCheck: SetupCheck {
        let title = "Connection to iPhone"
        if isLocked {
            return SetupCheck(id: "connection", title: title, detail: "Connected. Your location is locked.", status: .ready)
        }
        guard tunnelRoute.staysInsideTunnel else {
            return SetupCheck(id: "connection", title: title, detail: "Turn on the tunnel to test the connection.", status: .info)
        }
        if isTestingConnection {
            return SetupCheck(id: "connection", title: title, detail: "Testing…", status: .info)
        }
        switch connectionTestPassed {
        case true?:
            return SetupCheck(
                id: "connection",
                title: title,
                detail: "PinLock reached your iPhone through the tunnel.",
                status: .ready,
                action: .testConnection,
                actionTitle: "Test Again"
            )
        case false?:
            return SetupCheck(
                id: "connection",
                title: title,
                detail: "The tunnel is on, but your iPhone didn't answer. Send the config to \(vpnName) again, then turn the profile off and on.",
                status: .problem,
                action: .sendVpnConfig,
                actionTitle: "Send Config"
            )
        case nil:
            return SetupCheck(
                id: "connection",
                title: title,
                detail: "Checks that PinLock can reach your iPhone through the tunnel.",
                status: .info,
                action: .testConnection,
                actionTitle: "Test"
            )
        }
    }

    private var locationCheck: SetupCheck {
        let title = "Background Location"
        switch locationAuthStatus {
        case .authorizedAlways:
            return SetupCheck(id: "location", title: title, detail: "Always. Locks hold while PinLock is in the background.", status: .ready)
        case .authorizedWhenInUse:
            return SetupCheck(
                id: "location",
                title: title,
                detail: "While Using only. Locks can drop when you leave PinLock. Choose Always in Settings.",
                status: .attention,
                action: .openSystemSettings,
                actionTitle: "Settings"
            )
        case .denied, .restricted:
            return SetupCheck(
                id: "location",
                title: title,
                detail: "Off. PinLock can't stay running in the background to hold your lock.",
                status: .problem,
                action: .openSystemSettings,
                actionTitle: "Settings"
            )
        default:
            return SetupCheck(
                id: "location",
                title: title,
                detail: "Not set yet. Allow location access so locks hold in the background.",
                status: .attention,
                action: .requestLocationPermission,
                actionTitle: "Allow"
            )
        }
    }

    private var alertsCheck: SetupCheck {
        let title = "Lock Alerts"
        if canPostAlerts {
            return SetupCheck(
                id: "alerts",
                title: title,
                detail: "On. PinLock tells you if a lock drops or the app is about to expire.",
                status: .ready
            )
        }
        if notificationStatus == .denied {
            return SetupCheck(
                id: "alerts",
                title: title,
                detail: "Off. Turn on notifications to hear when a lock drops.",
                status: .attention,
                action: .openSystemSettings,
                actionTitle: "Settings"
            )
        }
        return SetupCheck(
            id: "alerts",
            title: title,
            detail: "Get an alert if a lock drops while PinLock is in the background.",
            status: .attention,
            action: .enableAlerts,
            actionTitle: "Turn On"
        )
    }

    private var signingCheck: SetupCheck? {
        guard let signingProfile else { return nil }
        let title = "App Signature"
        let expiry = signingProfile.expirationDate
        if signingProfile.timeRemaining() <= 0 {
            return SetupCheck(
                id: "signing",
                title: title,
                detail: "Expired. Re-sign PinLock with your sideloader.",
                status: .problem
            )
        }
        if signingProfile.expiresSoon() {
            return SetupCheck(
                id: "signing",
                title: title,
                detail: "Expires \(expiry.formatted(.relative(presentation: .named))). Re-sign PinLock with your sideloader before then.",
                status: .attention
            )
        }
        return SetupCheck(
            id: "signing",
            title: title,
            detail: "Valid until \(expiry.formatted(date: .abbreviated, time: .shortened)).",
            status: .ready
        )
    }

    private var offlineSupportCheck: SetupCheck {
        let title = "Offline Support"
        if status.has_cached_ddi {
            return SetupCheck(id: "offline", title: title, detail: "Downloaded. You can lock without internet after a reboot.", status: .ready)
        }
        if status.ddi_status == "downloading" {
            return SetupCheck(id: "offline", title: title, detail: "Downloading…", status: .info)
        }
        return SetupCheck(
            id: "offline",
            title: title,
            detail: "Optional. Download once so you can lock without internet after a reboot.",
            status: .info,
            action: .downloadOfflineSupport,
            actionTitle: "Download"
        )
    }

    private var networkCheck: SetupCheck? {
        guard networkLabel == "Cellular" else { return nil }
        return SetupCheck(
            id: "network",
            title: "Cellular Only",
            detail: "iOS blocks the loopback connection on cellular. Turn on Airplane Mode for 3 seconds while locking or resetting.",
            status: .info
        )
    }
}
