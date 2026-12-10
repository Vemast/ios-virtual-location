import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SetupView: View {
    @EnvironmentObject private var store: PinLockStore
    @Environment(\.dismiss) private var dismiss

    @State private var showPairingImporter = false
    @State private var deviceIPInput = "10.7.0.1"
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
                useInternalWG = store.status.use_internal_wg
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

    private var pairingSection: some View {
        Section {
            HStack {
                Label(
                    store.status.has_pairing_file ? "Pairing File Imported" : "Pairing File Missing",
                    systemImage: store.status.has_pairing_file ? "checkmark.seal.fill" : "xmark.circle.fill"
                )
                .foregroundStyle(store.status.has_pairing_file ? .green : .red)
            }

            Button {
                showPairingImporter = true
            } label: {
                Label("Import .mobiledevicepairing File", systemImage: "doc.badge.plus")
            }
        } header: {
            Text("Step 1 · Pairing File")
        } footer: {
            Text("Generate this once on your PC using iLoader (Manage Pairing File) and copy it into the iPhone's Files app.")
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
                Text("Tap 'Export PinLock.conf to WireGuard', choose the WireGuard app, and switch the PinLock tunnel ON in WireGuard before locking a location.")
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
            Text("Step 3 · iOS 17+ Developer Image")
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
