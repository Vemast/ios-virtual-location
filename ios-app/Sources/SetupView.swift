import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SetupView: View {
    @EnvironmentObject private var store: PinLockStore
    @Environment(\.dismiss) private var dismiss

    @State private var showPairingImporter = false
    @State private var deviceIPInput = "10.7.0.1"
    @State private var rpPortInput = "49152"
    @State private var useInternalWG = true
    @State private var copiedConfig = false
    @State private var copiedLogs = false

    var body: some View {
        NavigationStack {
            Form {
                pairingSection
                vpnSection
                ddiSection
                logsSection
            }
            .navigationTitle("PinLock Setup")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                deviceIPInput = store.status.device_ip
                rpPortInput = String(store.status.rp_port)
                useInternalWG = store.status.use_internal_wg
            }
            .onChange(of: store.status.rp_port) { _, newPort in
                rpPortInput = String(newPort)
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
        }
    }

    private var pairingBadgeTitle: String {
        switch store.status.pairing_mode {
        case "remote_pairing":
            return "Remote Pairing Ready (iOS 26/27)"
        case "legacy_lockdown":
            return "Legacy Lockdown File (Use Remote Pairing for iOS 27)"
        default:
            return "Pairing File Missing"
        }
    }

    private var pairingBadgeIcon: String {
        switch store.status.pairing_mode {
        case "remote_pairing":
            return "checkmark.seal.fill"
        case "legacy_lockdown":
            return "exclamationmark.triangle.fill"
        default:
            return "xmark.circle.fill"
        }
    }

    private var pairingBadgeColor: Color {
        switch store.status.pairing_mode {
        case "remote_pairing":
            return .green
        case "legacy_lockdown":
            return .orange
        default:
            return .red
        }
    }

    private var pairingSection: some View {
        Section {
            HStack {
                Label(pairingBadgeTitle, systemImage: pairingBadgeIcon)
                    .foregroundStyle(pairingBadgeColor)
            }

            Button {
                showPairingImporter = true
            } label: {
                Label("Import Remote Pairing (.rppairing / .plist)", systemImage: "doc.badge.plus")
            }

            Button {
                store.pairOnDevice()
            } label: {
                Label(
                    store.status.state == "pairing"
                        ? "Pairing (check iOS prompt)..."
                        : "Pair Directly On-Device (WireGuard ON)",
                    systemImage: "link.badge.plus"
                )
            }
            .disabled(store.status.state == "pairing")

            HStack {
                Text("RemotePairing Port")
                Spacer()
                TextField("49152", text: $rpPortInput)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                Button("Set") {
                    if let p = UInt16(rpPortInput.trimmingCharacters(in: .whitespaces)), p > 0 {
                        store.setRpPort(p)
                    }
                }
                .buttonStyle(.bordered)
            }

            HStack {
                Text(store.bonjour.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Rescan") {
                    store.bonjour.start()
                }
                .font(.caption)
            }
        } header: {
            Text("Step 1 · Remote Pairing (iOS 26/27)")
        } footer: {
            Text("iOS 26.4+/27 requires a Remote Pairing (.rppairing) file instead of a legacy Lockdown file. Generate one with pinlock-cli.exe on your PC or tap 'Pair Directly On-Device' while WireGuard is ON.")
        }
    }

    private var vpnSection: some View {
        Section {
            Picker("Loopback VPN Mode", selection: $useInternalWG) {
                Text("Built-in WireGuard (App Store)").tag(true)
                Text("External VPN (LocalDevVPN)").tag(false)
            }
            .onChange(of: useInternalWG) { _, newValue in
                store.setTunnelConfig(deviceIP: deviceIPInput, useInternalWG: newValue)
            }

            if useInternalWG {
                HStack {
                    Text("Local WireGuard Server")
                    Spacer()
                    Text(store.status.wg_running ? "Listening :\(store.status.wg_port)" : "Stopped")
                        .foregroundStyle(store.status.wg_running ? .green : .secondary)
                }

                Button {
                    store.toggleWgListener(!store.status.wg_running)
                } label: {
                    Text(store.status.wg_running ? "Stop Local WireGuard Listener" : "Start Local WireGuard Listener")
                }

                if let url = store.exportWgConfigURL() {
                    ShareLink(item: url) {
                        Label("Export PinLock.conf to WireGuard", systemImage: "square.and.arrow.up")
                    }
                }

                Button {
                    UIPasteboard.general.string = store.wgConfigText()
                    copiedConfig = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        copiedConfig = false
                    }
                } label: {
                    Label(copiedConfig ? "Copied Config" : "Copy WireGuard Config", systemImage: "doc.on.doc")
                }
            } else {
                HStack {
                    Text("Device Tunnel IP")
                    Spacer()
                    TextField("10.7.0.1", text: $deviceIPInput)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 140)
                }
                Button("Save Tunnel IP") {
                    store.setTunnelConfig(deviceIP: deviceIPInput, useInternalWG: false)
                }
            }
        } header: {
            Text("Step 2 · Loopback VPN")
        } footer: {
            if useInternalWG {
                Text("PinLock.conf uses 10.7.0.2/30 for iOS 27 compatibility. If upgrading from an earlier build, delete the old PinLock tunnel in WireGuard, re-export PinLock.conf, and switch it ON.")
            } else {
                Text("Turn on LocalDevVPN (or StosVPN) before locking a location.")
            }
        }
    }

    private var ddiSection: some View {
        Section {
            HStack {
                Label(
                    store.status.has_cached_ddi ? "Developer Disk Image Cached" : "Not Downloaded Yet",
                    systemImage: store.status.has_cached_ddi ? "checkmark.circle.fill" : "arrow.down.circle"
                )
                .foregroundStyle(store.status.has_cached_ddi ? .green : .secondary)
            }

            Button {
                store.downloadDdi()
            } label: {
                Label("Pre-download Personalized DDI (~70 MB)", systemImage: "icloud.and.arrow.down")
            }
        } header: {
            Text("Step 3 · iOS 17–27 Developer Image")
        } footer: {
            Text("Downloaded automatically on your first lock if not cached yet. Requires internet on first mount after a phone reboot.")
        }
    }

    private var logsSection: some View {
        Section {
            if store.logs.isEmpty {
                Text("No logs yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(store.logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxHeight: 200)
            }

            Button {
                UIPasteboard.general.string = store.logs.joined(separator: "\n")
                copiedLogs = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    copiedLogs = false
                }
            } label: {
                Label(copiedLogs ? "Copied Logs" : "Copy Diagnostic Logs", systemImage: "doc.on.doc")
            }
        } header: {
            Text("Diagnostics")
        }
    }
}
