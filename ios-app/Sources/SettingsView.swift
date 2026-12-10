import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showPairingImporter = false
    @State private var showOnboarding = false
    @State private var copiedConfig = false
    @State private var resetCopyTask: Task<Void, Never>?

    private var alwaysLocationGranted: Bool {
        store.locationAuthStatus == .authorizedAlways
    }

    var body: some View {
        NavigationStack {
            Form {
                readinessSummarySection
                connectionSetupSection
                offlineSubwaySection
                helpFaqSection
                advancedSection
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
            .sheet(isPresented: $showOnboarding) {
                OnboardingView()
            }
        }
    }

    private var readinessSummarySection: some View {
        Section {
            HStack(spacing: PinLockDesign.Spacing.small) {
                Image(systemName: store.isReadyToLock ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(store.isReadyToLock ? .green : .orange)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.isReadyToLock ? "Ready to Lock Anywhere" : "Setup Almost Done")
                        .font(.headline)
                    Text(
                        store.isReadyToLock
                            ? "Pairing file installed. Keep PinLock ON in WireGuard when locking."
                            : "Import PinLock.rppairing below, then turn PinLock ON in WireGuard."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, PinLockDesign.Spacing.xxSmall)
        }
    }

    private var connectionSetupSection: some View {
        Section {
            LabeledContent("Device Pairing") {
                HStack(spacing: PinLockDesign.Spacing.xSmall) {
                    Image(systemName: store.isReadyToLock ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(store.isReadyToLock ? .green : .orange)
                    Text(store.isReadyToLock ? "Ready" : "Missing")
                        .foregroundStyle(store.isReadyToLock ? .green : .orange)
                }
                .font(.subheadline.bold())
            }

            Button {
                showPairingImporter = true
            } label: {
                Label(
                    store.isReadyToLock ? "Replace Pairing File (.rppairing)" : "Import Pairing File (.rppairing)",
                    systemImage: "doc.badge.plus"
                )
            }

            if let url = store.exportWgConfigURL() {
                ShareLink(item: url) {
                    Label("Send Config to WireGuard", systemImage: "square.and.arrow.up")
                }
            }

            Button {
                resetCopyTask?.cancel()
                store.copyWgConfig()
                copiedConfig = true
                resetCopyTask = Task {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    copiedConfig = false
                }
            } label: {
                Label(
                    copiedConfig ? "Copied WireGuard Config" : "Copy WireGuard Config",
                    systemImage: copiedConfig ? "checkmark.circle.fill" : "doc.on.doc"
                )
                .foregroundStyle(copiedConfig ? .green : .accentColor)
            }

            LabeledContent("Background Location") {
                Text(backgroundPermissionLabel)
                    .font(.subheadline.bold())
                    .foregroundStyle(alwaysLocationGranted ? .green : .orange)
            }

            if !alwaysLocationGranted {
                Button {
                    store.selectionHaptic += 1
                    if store.locationAuthStatus == .notDetermined {
                        store.keepAlive.requestLocationPermission()
                    } else if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label(
                        store.locationAuthStatus == .notDetermined
                            ? "Allow Background Location"
                            : "Open iOS Settings → Set to Always",
                        systemImage: "location.fill"
                    )
                }
            }

            Button(role: .destructive) {
                store.forceResetGPS()
            } label: {
                HStack {
                    Label(
                        store.status.state == "resetting"
                            ? "Resetting to Real GPS…"
                            : "Force Reset GPS to Real Location",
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
        } header: {
            Text("Connection Essentials")
        } footer: {
            Text("Set Location to 'Always' and keep the PinLock switch ON in the WireGuard app so your pin does not drop when you lock your screen.")
        }
    }

    private var backgroundPermissionLabel: String {
        switch store.locationAuthStatus {
        case .authorizedAlways:
            return "Always"
        case .authorizedWhenInUse:
            return "When In Use"
        case .denied, .restricted:
            return "Blocked"
        default:
            return "Not Set"
        }
    }

    private var offlineSubwaySection: some View {
        Section {
            HStack(spacing: PinLockDesign.Spacing.small) {
                if store.status.ddi_status == "downloading" {
                    ProgressView()
                } else {
                    Image(systemName: store.status.has_cached_ddi ? "checkmark.circle.fill" : "icloud.and.arrow.down")
                        .foregroundStyle(store.status.has_cached_ddi ? .green : .orange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.status.has_cached_ddi ? "Ready for Offline Mode" : "Offline Support Needed Once")
                        .font(.subheadline.bold())
                    Text(store.status.ddi_message)
                        .font(.caption)
                        .foregroundStyle(store.status.ddi_status == "error" ? .red : .secondary)
                }
            }

            if !store.status.has_cached_ddi {
                Button {
                    store.downloadDdi()
                } label: {
                    HStack {
                        Label(
                            store.status.ddi_status == "downloading"
                                ? "Downloading Offline Support…"
                                : "Download Offline Support (~70 MB)",
                            systemImage: "arrow.down.circle.fill"
                        )
                        if store.status.ddi_status == "downloading" {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(store.status.ddi_status == "downloading")
            }
        } header: {
            Text("Offline Mode")
        } footer: {
            Text("Once cached and locked, your pin works completely offline—even underground in subways, tunnels, or Airplane Mode. If signal flickers, PinLock automatically reconnects. You only need internet once after restarting your iPhone.")
        }
    }

    private var helpFaqSection: some View {
        Section {
            Button {
                store.selectionHaptic += 1
                showOnboarding = true
            } label: {
                Label("Open 3-Step Setup Guide", systemImage: "book.pages")
            }

            DisclosureGroup("Will it work offline or underground?") {
                Text("Yes. Everything runs directly on your iPhone over a local WireGuard loopback (127.0.0.1), so no Wi-Fi or cell service is required while underground, on flights, or in poor reception. PinLock also monitors signal changes and reconnects within seconds if iOS pauses the tunnel.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, PinLockDesign.Spacing.xxSmall)
            }

            DisclosureGroup("When does my pinned location reset?") {
                Text("Only when you tap Reset, swipe PinLock closed in the App Switcher, turn WireGuard off, or restart your phone. You can unplug USB, switch apps, and lock your screen normally.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, PinLockDesign.Spacing.xxSmall)
            }

            DisclosureGroup("How do I refresh after 7 days?") {
                Text("Free Apple ID apps expire every 7 days. Plug your iPhone into your PC, open iloader, and import PinLock.ipa again. Your pairing file, WireGuard tunnel, and saved places remain intact.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, PinLockDesign.Spacing.xxSmall)
            }

            DisclosureGroup("How do I completely turn off PinLock?") {
                Text("1. Open PinLock and tap Reset (wait for Real GPS to appear).\n2. Swipe PinLock closed in the iOS App Switcher.\n3. Open the WireGuard app and switch PinLock OFF.\n\nIf you jumped across countries and Apple Maps looks slow to update indoors, step near a window or toggle Airplane Mode ON for 5 seconds, then back OFF. If needed, turn WireGuard back ON and tap Force Reset GPS to Real Location above.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, PinLockDesign.Spacing.xxSmall)
            }

            DisclosureGroup("How do I uninstall PinLock from iPhone & PC?") {
                Text("On iPhone: First reset your location in PinLock while WireGuard is ON. Next, open WireGuard and swipe left to delete the PinLock tunnel (and delete WireGuard if you no longer use it). Then delete the PinLock app from your Home Screen (this also removes its pairing file and cached offline image), remove your burner Apple ID profile in Settings → General → VPN & Device Management, and optionally turn Developer Mode OFF in Settings → Privacy & Security.\n\nOn PC (Windows/Mac): Delete PinLock.ipa, PinLock-Setup, and any backup PinLock.rppairing file, then optionally sign out of and uninstall iLoader (and Apple Devices on Windows).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, PinLockDesign.Spacing.xxSmall)
            }
        } header: {
            Text("Help & FAQ")
        }
    }

    private var advancedSection: some View {
        Section {
            NavigationLink {
                AdvancedSettingsView()
            } label: {
                Label("Advanced & Diagnostics", systemImage: "wrench.and.screwdriver")
            }
        } footer: {
            Text("On-device pairing, port configuration, WireGuard server controls, and troubleshooting logs.")
        }
    }
}
