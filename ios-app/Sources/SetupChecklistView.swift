import SwiftUI
import UniformTypeIdentifiers

/// Settings → Setup Check: everything PinLock needs, with a fix for anything that isn't ready.
struct SetupChecklistView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.openURL) private var openURL

    /// Sends the Clash Mi or WireGuard config using Settings' existing share flow.
    let onSendVpnConfig: () -> Void

    @State private var showPairingImporter = false
    @State private var showSetupGuide = false

    var body: some View {
        let checks = store.setupChecks
        Form {
            Section {
                ForEach(checks) { check in
                    SetupCheckRow(check: check) { action in
                        perform(action)
                    }
                }
            } footer: {
                Text("PinLock rechecks the tunnel every second while this screen is open. Nothing is sent over the network except the connection test, which stays inside the tunnel.")
            }
        }
        .navigationTitle("Setup Check")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showPairingImporter,
            allowedContentTypes: [.data, .propertyList, .item],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let first = urls.first {
                store.importPairingFile(from: first)
            }
        }
        .sheet(isPresented: $showSetupGuide) {
            OnboardingView()
        }
        .onAppear {
            store.isViewingSetupCheck = true
            store.refreshTunnelRoute()
        }
        .onDisappear {
            store.isViewingSetupCheck = false
        }
        .task {
            await store.refreshNotificationStatus()
        }
    }

    private func perform(_ action: SetupCheck.Action) {
        store.selectionHaptic += 1
        switch action {
        case .importPairingFile:
            showPairingImporter = true
        case .openSetupGuide:
            showSetupGuide = true
        case .sendVpnConfig:
            onSendVpnConfig()
        case .openVpnApp:
            if let url = store.vpnAppURL {
                openURL(url)
            }
        case .openSystemSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        case .requestLocationPermission:
            store.keepAlive.requestLocationPermission()
        case .enableAlerts:
            Task { await store.requestNotificationPermission() }
        case .downloadOfflineSupport:
            store.downloadDdi()
        case .testConnection:
            Task { await store.testTunnelConnection() }
        }
    }
}
