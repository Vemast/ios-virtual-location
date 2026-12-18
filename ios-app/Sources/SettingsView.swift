import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showPairingImporter = false
    @State private var activeSettingsSheet: ActiveSettingsSheet?
    @State private var sharePayload: VpnSharePayload?
    @State private var pendingConfirmation: SettingsConfirmation?

    private enum ActiveSettingsSheet: String, Identifiable {
        case onboarding
        case disclaimers

        var id: String { rawValue }
    }

    private enum SettingsConfirmation: Identifiable {
        case replacePairingFile
        case switchVpnApp(VpnAppChoice)
        case forceResetGPS

        var id: String {
            switch self {
            case .replacePairingFile: return "replace_pairing"
            case .switchVpnApp(let choice): return "switch_vpn_\(choice.rawValue)"
            case .forceResetGPS: return "force_reset_gps"
            }
        }

        var title: String {
            switch self {
            case .replacePairingFile:
                return "Replace Working Pairing File?"
            case .switchVpnApp(let choice):
                return "Switch Loopback VPN to \(choice.shortName)?"
            case .forceResetGPS:
                return "Force Reset to Real GPS?"
            }
        }

        var message: String {
            switch self {
            case .replacePairingFile:
                return "Caution: Importing the wrong file stops PinLock from connecting until a valid PinLock.rppairing is restored."
            case .switchVpnApp(let choice):
                return "Caution: Locking won't work until you turn OFF the old VPN tunnel, send the new config to \(choice.shortName), and turn PinLock ON there."
            case .forceResetGPS:
                return "Immediately clears your active virtual pin and returns your iPhone to its real GPS location."
            }
        }
    }

    private var isConfirmationPresented: Binding<Bool> {
        Binding(
            get: { pendingConfirmation != nil },
            set: { if !$0 { pendingConfirmation = nil } }
        )
    }

    private var alwaysLocationGranted: Bool {
        store.locationAuthStatus == .authorizedAlways
    }

    var body: some View {
        NavigationStack {
            Form {
                statusBannerSection
                connectionSection
                toolsAndGuidesSection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showPairingImporter,
                allowedContentTypes: [.data, .propertyList, .item],
                allowsMultipleSelection: false
            ) { result in
                if case let .success(urls) = result, let first = urls.first {
                    store.importPairingFile(from: first)
                }
            }
            .sheet(item: $activeSettingsSheet) { sheet in
                switch sheet {
                case .onboarding:
                    OnboardingView()
                case .disclaimers:
                    DisclaimersSheetView()
                }
            }
            .pinLockSharePresenter(payload: $sharePayload) { completedPayload, completed in
                if completed {
                    store.markVpnConfigSent(for: completedPayload.choice)
                }
            }
            .alert(pendingConfirmation?.title ?? "", isPresented: isConfirmationPresented, presenting: pendingConfirmation) { confirmation in
                switch confirmation {
                case .replacePairingFile:
                    Button("Choose New File", role: .destructive) {
                        showPairingImporter = true
                    }
                    Button("Cancel", role: .cancel) {}
                case .switchVpnApp(let choice):
                    Button("Switch to \(choice.shortName)") {
                        store.selectVpnApp(choice)
                    }
                    Button("Cancel", role: .cancel) {}
                case .forceResetGPS:
                    Button("Reset GPS Now", role: .destructive) {
                        store.forceResetGPS()
                    }
                    Button("Cancel", role: .cancel) {}
                }
            } message: { confirmation in
                Text(confirmation.message)
            }
        }
    }

    private var statusBannerSection: some View {
        Section {
            HStack(spacing: PinLockDesign.Spacing.small) {
                Image(systemName: store.isReadyToLock ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(store.isReadyToLock ? .green : .orange)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.isReadyToLock ? "Ready to Lock" : "Setup Needed")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(
                        store.isReadyToLock
                            ? "\(store.vpnAppChoice.shortName) selected · Keep tunnel ON when locking"
                            : "Import PinLock.rppairing to enable locking"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                if !store.isReadyToLock {
                    Spacer(minLength: PinLockDesign.Spacing.xSmall)
                    Button("Setup") {
                        store.selectionHaptic += 1
                        activeSettingsSheet = .onboarding
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(.vertical, 2)

            NavigationLink {
                SetupChecklistView(onSendVpnConfig: sendVpnConfig)
            } label: {
                LabeledContent {
                    let issues = store.setupIssueCount
                    Text(issues == 0 ? "All Good" : "\(issues) to Fix")
                        .font(.subheadline.bold())
                        .foregroundStyle(issues == 0 ? .green : .orange)
                } label: {
                    Label("Setup Check", systemImage: "checklist")
                }
            }
        }
    }

    private func sendVpnConfig() {
        if store.vpnAppChoice == .clashMi {
            launchClashMiImport()
        } else {
            presentConfigShareSheet()
        }
    }

    private var connectionSection: some View {
        let vpnChoiceBinding = Binding<VpnAppChoice>(
            get: { store.vpnAppChoice },
            set: { newChoice in
                guard newChoice != store.vpnAppChoice else { return }
                if store.isReadyToLock || store.hasSentCurrentVpnConfig || store.isLockActive {
                    pendingConfirmation = .switchVpnApp(newChoice)
                } else {
                    store.selectVpnApp(newChoice)
                }
            }
        )

        return Section("Connection") {
            Button {
                if store.isReadyToLock {
                    pendingConfirmation = .replacePairingFile
                } else {
                    showPairingImporter = true
                }
            } label: {
                LabeledContent {
                    Text(store.isReadyToLock ? "Paired" : "Import File")
                        .font(.subheadline.bold())
                        .foregroundStyle(store.isReadyToLock ? .green : .orange)
                } label: {
                    Label("Pairing File (.rppairing)", systemImage: "doc.badge.plus")
                        .foregroundStyle(.primary)
                }
            }

            Picker(selection: vpnChoiceBinding) {
                ForEach(VpnAppChoice.allCases) { choice in
                    Text(choice.displayName).tag(choice)
                }
            } label: {
                Label("VPN App", systemImage: "network.badge.shield.half.filled")
            }

            Button {
                if store.vpnAppChoice == .clashMi {
                    launchClashMiImport()
                } else {
                    presentConfigShareSheet()
                }
            } label: {
                LabeledContent {
                    if store.hasSentCurrentVpnConfig {
                        Text("Sent")
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.tertiary)
                    }
                } label: {
                    Label(
                        store.vpnAppChoice == .clashMi ? "Import Directly into Clash Mi" : "Send Config to WireGuard",
                        systemImage: store.vpnAppChoice == .clashMi ? "arrow.up.forward.app.fill" : "square.and.arrow.up"
                    )
                }
            }

            if store.vpnAppChoice == .clashMi {
                Button {
                    presentConfigShareSheet()
                } label: {
                    Label("Save .yaml to Files (Fallback)", systemImage: "square.and.arrow.up")
                }
            }

            if alwaysLocationGranted {
                LabeledContent {
                    Text("Always")
                        .font(.subheadline.bold())
                        .foregroundStyle(.green)
                } label: {
                    Label("Background Location", systemImage: "location.fill")
                }
            } else {
                Button {
                    store.selectionHaptic += 1
                    if store.locationAuthStatus == .notDetermined {
                        store.keepAlive.requestLocationPermission()
                    } else if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    LabeledContent {
                        Text(backgroundPermissionLabel)
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                    } label: {
                        Label("Background Location", systemImage: "location.fill")
                            .foregroundStyle(.primary)
                    }
                }
            }

            if store.status.has_cached_ddi {
                LabeledContent {
                    Text("Cached")
                        .font(.subheadline.bold())
                        .foregroundStyle(.green)
                } label: {
                    Label("Offline Support (~70 MB)", systemImage: "internaldrive")
                }
            } else {
                Button {
                    store.downloadDdi()
                } label: {
                    HStack {
                        Label(
                            store.status.ddi_status == "downloading"
                                ? "Downloading Offline Support…"
                                : "Download Offline Support (~70 MB)",
                            systemImage: "icloud.and.arrow.down"
                        )
                        Spacer()
                        if store.status.ddi_status == "downloading" {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Get")
                                .font(.subheadline.bold())
                        }
                    }
                }
                .disabled(store.status.ddi_status == "downloading")
            }
        }
    }

    private var toolsAndGuidesSection: some View {
        Section("Tools & Guides") {
            Button {
                store.selectionHaptic += 1
                activeSettingsSheet = .onboarding
            } label: {
                Label("3-Step Quick Setup", systemImage: "sparkles")
            }

            Button(role: .destructive) {
                if store.isLockActive {
                    pendingConfirmation = .forceResetGPS
                } else {
                    store.forceResetGPS()
                }
            } label: {
                HStack {
                    Label(
                        store.status.state == "resetting"
                            ? "Resetting to Real GPS…"
                            : "Force Reset GPS",
                        systemImage: "location.slash"
                    )
                    if store.status.state == "resetting" {
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(store.status.state == "resetting")

            NavigationLink {
                DisclaimersSettingsView(onPreviewLaunchPopup: {
                    activeSettingsSheet = .disclaimers
                })
            } label: {
                Label("Disclaimers & Reminders", systemImage: "bell.badge")
            }

            NavigationLink {
                HelpFaqView()
            } label: {
                Label("Help & FAQ", systemImage: "questionmark.circle")
            }

            NavigationLink {
                AdvancedSettingsView()
            } label: {
                Label("Advanced & Diagnostics", systemImage: "wrench.and.screwdriver")
            }
        }
    }

    private var backgroundPermissionLabel: String {
        switch store.locationAuthStatus {
        case .authorizedAlways:
            return "Always"
        case .authorizedWhenInUse:
            return "When In Use → Set Always"
        case .denied, .restricted:
            return "Blocked → Open Settings"
        default:
            return "Allow"
        }
    }

    private func launchClashMiImport() {
        store.selectionHaptic += 1
        Task {
            let opened = await store.importIntoClashMiDirectly()
            if !opened {
                store.showToast("Save YAML to Files", subtitle: "Then import via Clash Mi → Profiles → +", icon: "folder.badge.plus", style: .info)
                presentConfigShareSheet()
            }
        }
    }

    private func presentConfigShareSheet() {
        let choice = store.vpnAppChoice
        let url = choice == .clashMi ? store.exportClashMiConfigURL() : store.exportWgConfigURL()
        guard let url else {
            store.errorHaptic += 1
            store.showToast("Could Not Create Config", subtitle: "Try restarting PinLock", icon: "xmark.circle.fill", style: .error)
            return
        }
        store.selectionHaptic += 1
        sharePayload = VpnSharePayload(url: url, choice: choice)
    }
}

private struct DisclaimersSettingsView: View {
    @Environment(PinLockStore.self) private var store
    @State private var showLaunchReminders = true
    @State private var didAppear = false

    let onPreviewLaunchPopup: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle("Show Reminders on Launch", isOn: $showLaunchReminders)
                    .onChange(of: showLaunchReminders) { _, newValue in
                        guard didAppear, newValue != !store.hideStartupDisclaimers else { return }
                        store.setShowDisclaimersOnLaunch(newValue)
                    }

                Button {
                    store.selectionHaptic += 1
                    onPreviewLaunchPopup()
                } label: {
                    Label("Preview Launch Pop-Up", systemImage: "rectangle.stack.badge.person.crop")
                }
            } footer: {
                Text("Launch reminders reappear after a full app restart unless disabled above.")
            }

            Section("Limitations & Tips") {
                ForEach(PinLockDisclaimer.all) { item in
                    DisclosureGroup {
                        Text(item.detailedDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, PinLockDesign.Spacing.xxSmall)
                    } label: {
                        Label(item.title, systemImage: item.icon)
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .navigationTitle("Disclaimers")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            didAppear = false
            showLaunchReminders = !store.hideStartupDisclaimers
            didAppear = true
        }
        .onChange(of: store.hideStartupDisclaimers) { _, hidden in
            showLaunchReminders = !hidden
        }
    }
}

private struct HelpFaqView: View {
    var body: some View {
        Form {
            Section("Common Questions") {
                DisclosureGroup("Why won't PinLock lock or reset on cellular-only?") {
                    Text("iOS blocks local loopback connections to port 49152 (Connection refused / os error 61) whenever Wi-Fi is off and only cellular data is active.\n\nQuick 3-second fix (with Clash Mi ON):\n1. Turn Airplane Mode ON.\n2. Tap Lock Location Here, move your pin, or tap Reset (~1s).\n3. Turn Airplane Mode OFF — your cellular data returns and your lock or reset holds.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, PinLockDesign.Spacing.xxSmall)
                }

                DisclosureGroup("How do Clash Mi & offline mode work?") {
                    Text("Clash Mi (free on the App Store) uses a native loopback TUN so it starts even offline in Airplane Mode or SOS.\n\nSetup: Import PinLock-ClashMi.yaml with No Overwrite and switch PinLock ON. After a full iPhone reboot, brief internet (Wi-Fi or cellular) is needed once so iOS can verify Apple's Developer Disk Image (pre-caching the ~70 MB image saves re-downloading it). Afterward, Clash Mi works offline until the next reboot.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, PinLockDesign.Spacing.xxSmall)
                }

                DisclosureGroup("When does my pinned location reset?") {
                    Text("Only when you tap Reset, swipe PinLock closed in the App Switcher, turn Clash Mi (or WireGuard) off, or restart your iPhone. You can unplug USB, switch apps, and lock your screen normally.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, PinLockDesign.Spacing.xxSmall)
                }

                DisclosureGroup("How do I refresh after 7 days?") {
                    Text("Apps signed with a free Apple ID expire every 7 days (paid Developer accounts last 1 year). Plug your iPhone into your computer and re-import PinLock.ipa with your sideloader (e.g. iLoader). Your pairing file, VPN config, and saved places remain intact.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, PinLockDesign.Spacing.xxSmall)
                }

                DisclosureGroup("How do I completely turn off PinLock?") {
                    Text("1. Open PinLock and tap Reset (wait for Real GPS to appear; if on cellular-only, flip Airplane Mode ON for 3s while resetting).\n2. Swipe PinLock closed in the iOS App Switcher.\n3. Open Clash Mi (or WireGuard) and switch PinLock OFF.\n\nIf Apple Maps or Find My takes a moment indoors to lock below 100 m accuracy, tap Refresh, step near a window, or toggle Airplane Mode ON for 5 seconds then OFF.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, PinLockDesign.Spacing.xxSmall)
                }

                DisclosureGroup("How do I uninstall PinLock?") {
                    Text("On iPhone: First reset your location in PinLock while Clash Mi (or WireGuard) is ON. Delete the PinLock profile in Clash Mi (or WireGuard), then delete the PinLock app from your Home Screen. Remove the signing certificate in Settings → General → VPN & Device Management.\n\nOn Windows/macOS: Delete PinLock.ipa, PinLock-Setup, and any backup PinLock.rppairing file.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, PinLockDesign.Spacing.xxSmall)
                }
            }
        }
        .navigationTitle("Help & FAQ")
        .navigationBarTitleDisplayMode(.inline)
    }
}
