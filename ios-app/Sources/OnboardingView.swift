import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct OnboardingView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showPairingImporter = false
    @State private var copiedConfig = false
    @State private var resetCopiedTask: Task<Void, Never>?

    private var alwaysLocationGranted: Bool {
        store.locationAuthStatus == .authorizedAlways
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PinLockDesign.Spacing.large) {
                    headerBanner
                    stepOneCard
                    stepTwoCard
                    stepThreeCard
                }
                .padding(PinLockDesign.Spacing.medium)
            }
            .safeAreaInset(edge: .bottom) {
                bottomContinueBar
            }
            .navigationTitle("Quick Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") {
                        store.markOnboardingSeen()
                        dismiss()
                    }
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
        }
    }

    private var headerBanner: some View {
        VStack(alignment: .leading, spacing: PinLockDesign.Spacing.xSmall) {
            Label("Pin Your Location Anywhere", systemImage: "lock.shield.fill")
                .font(.title2.bold())
                .foregroundStyle(.primary)

            Text("Set up these 3 items once and your iPhone can stay pinned anywhere—even offline or underground—until you tap Reset.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PinLockDesign.Spacing.medium)
        .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.card))
    }

    private var stepOneCard: some View {
        OnboardingStepCard(
            number: 1,
            title: "Add Pairing File",
            subtitle: "Import the PinLock.rppairing file sent from your PC.",
            isComplete: store.isReadyToLock,
            statusLabel: store.isReadyToLock ? "Paired" : "Required"
        ) {
            Button {
                showPairingImporter = true
            } label: {
                Label(
                    store.isReadyToLock ? "Replace Pairing File" : "Choose PinLock.rppairing",
                    systemImage: "doc.badge.plus"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(store.isReadyToLock ? .green : .blue)
            .frame(minHeight: PinLockDesign.Layout.minTouchTarget)
        }
    }

    private var stepTwoCard: some View {
        OnboardingStepCard(
            number: 2,
            title: "Turn On WireGuard",
            subtitle: "Export PinLock.conf to the WireGuard app and switch it ON. No data ever leaves your phone.",
            isComplete: nil,
            statusLabel: "On-Device VPN"
        ) {
            VStack(spacing: PinLockDesign.Spacing.xSmall) {
                if let url = store.exportWgConfigURL() {
                    ShareLink(item: url) {
                        Label("Send Config to WireGuard", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: PinLockDesign.Layout.minTouchTarget)
                }

                Button {
                    resetCopiedTask?.cancel()
                    store.copyWgConfig()
                    copiedConfig = true
                    resetCopiedTask = Task {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled else { return }
                        copiedConfig = false
                    }
                } label: {
                    Label(
                        copiedConfig ? "Config Copied" : "Copy Config Instead",
                        systemImage: copiedConfig ? "checkmark" : "doc.on.doc"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(copiedConfig ? .green : .secondary)
                .frame(minHeight: PinLockDesign.Layout.minTouchTarget)
            }
        }
    }

    private var stepThreeCard: some View {
        OnboardingStepCard(
            number: 3,
            title: "Allow 'Always' Location",
            subtitle: "Stops iOS from dropping your pin when you lock the screen or switch apps.",
            isComplete: alwaysLocationGranted,
            statusLabel: alwaysLocationGranted ? "Always On" : "Recommended"
        ) {
            if alwaysLocationGranted {
                Label("Background permission enabled", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.green)
            } else if store.locationAuthStatus == .notDetermined {
                Button("Allow Location Access", systemImage: "location.fill") {
                    store.selectionHaptic += 1
                    store.keepAlive.requestLocationPermission()
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, minHeight: PinLockDesign.Layout.minTouchTarget)
            } else {
                Button("Open Settings → Set to Always", systemImage: "gear") {
                    store.selectionHaptic += 1
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, minHeight: PinLockDesign.Layout.minTouchTarget)
            }
        }
    }

    private var bottomContinueBar: some View {
        VStack(spacing: PinLockDesign.Spacing.xSmall) {
            Button {
                store.markOnboardingSeen()
                store.selectionHaptic += 1
                dismiss()
            } label: {
                Text(store.isReadyToLock ? "Start Using PinLock" : "Done for Now")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .tint(store.isReadyToLock ? .green : .blue)
        }
        .padding(PinLockDesign.Spacing.medium)
        .background(.regularMaterial)
    }
}

private struct OnboardingStepCard<Actions: View>: View {
    let number: Int
    let title: String
    let subtitle: String
    let isComplete: Bool?
    let statusLabel: String
    @ViewBuilder let actions: Actions

    private var badgeColor: Color {
        switch isComplete {
        case .some(true): return .green
        case .some(false): return .orange
        case .none: return .blue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PinLockDesign.Spacing.small) {
            HStack(spacing: PinLockDesign.Spacing.small) {
                Text("\(number)")
                    .font(.headline.bold())
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(badgeColor, in: Circle())

                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)

                Spacer()

                Text(statusLabel)
                    .font(.caption.bold())
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(badgeColor.opacity(0.14), in: Capsule())
            }

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            actions
        }
        .padding(PinLockDesign.Spacing.medium)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
    }
}
