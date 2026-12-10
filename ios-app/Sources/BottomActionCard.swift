import CoreLocation
import SwiftUI

struct BottomActionCard: View {
    @Environment(PinLockStore.self) private var store

    let selectedCoord: CLLocationCoordinate2D?
    let onUIInteraction: () -> Void
    let onRequestSaveFavorite: () -> Void
    let onSelectCurrentLocation: () -> Void
    let onOpenFavorites: () -> Void
    let onOpenCoordinates: () -> Void
    let onOpenSetup: () -> Void
    let onOpenSettings: () -> Void

    @State private var copiedRecently = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    private var alreadySaved: Bool {
        guard let selectedCoord else { return false }
        return store.isCoordinateSaved(selectedCoord)
    }

    private var matchesLocked: Bool {
        guard let selectedCoord else { return false }
        return store.isCoordinateAlreadyLocked(selectedCoord)
    }

    private var primaryButtonTitle: String {
        switch store.status.state {
        case "starting_vpn":
            return "Starting Tunnel…"
        case "connecting":
            return "Connecting…"
        case "mounting_ddi":
            return "Preparing Offline Mode…"
        case "reconnecting":
            return "Reconnecting…"
        case "resetting":
            return "Resetting…"
        case "error":
            return "Retry Lock Here"
        case "locked":
            return matchesLocked ? "Locked Here" : "Move Lock Here"
        default:
            return "Lock Location Here"
        }
    }

    private var primaryButtonIcon: String {
        switch store.status.state {
        case "locked":
            return matchesLocked ? "checkmark.shield.fill" : "arrow.triangle.turn.up.right.circle.fill"
        case "error":
            return "arrow.clockwise"
        default:
            return "lock.fill"
        }
    }

    var body: some View {
        VStack(spacing: PinLockDesign.Spacing.small) {
            if let coord = selectedCoord {
                pinHeaderRow(for: coord)
            } else {
                emptySelectionHeader
            }

            if !store.isReadyToLock {
                setupCallout
            } else if store.status.state == "error" {
                errorCallout
            } else if store.status.state == "reconnecting" {
                reconnectingCallout
            }

            if let coord = selectedCoord {
                actionButtonsRow(for: coord)
            } else {
                emptySelectionActions
            }
        }
        .padding(PinLockDesign.Spacing.medium)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.card)
    }

    private var emptySelectionHeader: some View {
        HStack(spacing: PinLockDesign.Spacing.small) {
            Image(systemName: "hand.tap.fill")
                .font(.title3)
                .foregroundStyle(.blue)
                .frame(width: 36, height: 36)
                .background(.blue.opacity(0.12), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Tap the Map to Drop a Pin")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Or search above, paste coordinates, or pick a saved place.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var emptySelectionActions: some View {
        HStack(spacing: PinLockDesign.Spacing.xSmall) {
            if store.liveCoordinate != nil {
                Button {
                    onUIInteraction()
                    onSelectCurrentLocation()
                } label: {
                    Label("Here", systemImage: "location.fill")
                        .frame(minHeight: 30)
                        .contentShape(Capsule())
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            Button {
                onUIInteraction()
                onOpenFavorites()
            } label: {
                Label("Saved", systemImage: "star.fill")
                    .frame(minHeight: 30)
                    .contentShape(Capsule())
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button {
                onUIInteraction()
                onOpenCoordinates()
            } label: {
                Label("Coords", systemImage: "number")
                    .frame(minHeight: 30)
                    .contentShape(Capsule())
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            if store.isLockActive {
                Spacer()
                resetActionButton
            }
        }
    }

    private func pinHeaderRow(for coord: CLLocationCoordinate2D) -> some View {
        HStack(alignment: .center, spacing: PinLockDesign.Spacing.xSmall) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: PinLockDesign.Spacing.xxSmall) {
                    Text(store.selectedPlaceName ?? "Selected Pin")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if matchesLocked {
                        Image(systemName: "lock.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                            .accessibilityLabel("Currently locked")
                    }
                }

                Text(String(format: "%.6f, %.6f", coord.latitude, coord.longitude))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                onUIInteraction()
                onRequestSaveFavorite()
            } label: {
                Label(alreadySaved ? "Saved" : "Save Place", systemImage: alreadySaved ? "star.fill" : "star")
                    .frame(minHeight: 30)
                    .contentShape(Capsule())
            }
            .buttonStyle(.bordered)
            .tint(alreadySaved ? .yellow : .blue)
            .controlSize(.small)
            .accessibilityLabel(alreadySaved ? "Already saved, tap to save again" : "Save location to favorites")

            Button {
                onUIInteraction()
                copyFeedbackTask?.cancel()
                store.copyCoordinates(coord)
                copiedRecently = true
                copyFeedbackTask = Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    guard !Task.isCancelled else { return }
                    copiedRecently = false
                }
            } label: {
                Image(systemName: copiedRecently ? "checkmark" : "doc.on.doc")
                    .frame(minWidth: 32, minHeight: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .tint(copiedRecently ? .green : .secondary)
            .controlSize(.small)
            .accessibilityLabel(copiedRecently ? "Coordinates copied" : "Copy coordinates")
        }
    }

    private var setupCallout: some View {
        Button {
            onUIInteraction()
            onOpenSetup()
        } label: {
            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("2-Step Setup Needed")
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    Text("Import your pairing file & turn WireGuard ON to enable locking.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Text("Start Setup")
                    .font(.subheadline.bold())
                    .foregroundStyle(.blue)
            }
            .padding(PinLockDesign.Spacing.small)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
            .contentShape(RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
        }
        .buttonStyle(.plain)
    }

    private var errorCallout: some View {
        HStack(spacing: PinLockDesign.Spacing.xSmall) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(store.friendlyErrorAdvice)
                .font(.footnote)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Settings") {
                onUIInteraction()
                onOpenSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(PinLockDesign.Spacing.small)
        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
    }

    private var reconnectingCallout: some View {
        HStack(spacing: PinLockDesign.Spacing.xSmall) {
            ProgressView()
                .controlSize(.small)
                .tint(.orange)
            Text("Signal flickered — reconnecting automatically…")
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(PinLockDesign.Spacing.small)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
    }

    private func actionButtonsRow(for coord: CLLocationCoordinate2D) -> some View {
        HStack(spacing: PinLockDesign.Spacing.small) {
            if !store.isReadyToLock {
                primaryActionButton(
                    title: "Open 2-Step Setup",
                    icon: "checkmark.shield",
                    tint: .blue,
                    isDisabled: false,
                    showsSpinner: false,
                    action: onOpenSetup
                )
            } else {
                primaryActionButton(
                    title: primaryButtonTitle,
                    icon: primaryButtonIcon,
                    tint: matchesLocked ? .green : .blue,
                    isDisabled: store.isBusy,
                    showsSpinner: store.isBusy,
                    action: { store.lockLocation(coord) }
                )
            }

            if store.isLockActive {
                resetActionButton
            }
        }
    }

    @ViewBuilder
    private func primaryActionButton(
        title: String,
        icon: String,
        tint: Color,
        isDisabled: Bool,
        showsSpinner: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let label = HStack(spacing: PinLockDesign.Spacing.xSmall) {
            if showsSpinner {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            } else {
                Image(systemName: icon)
            }
            Text(title)
        }
        .font(.headline)
        .frame(maxWidth: .infinity, minHeight: 36)

        let wrappedAction = {
            onUIInteraction()
            action()
        }

        if #available(iOS 26, *) {
            Button(action: wrappedAction) { label }
                .buttonStyle(.glassProminent)
                .tint(tint)
                .disabled(isDisabled)
        } else {
            Button(action: wrappedAction) { label }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .disabled(isDisabled)
        }
    }

    @ViewBuilder
    private var resetActionButton: some View {
        let label = Label("Reset", systemImage: "location.slash.fill")
            .font(.headline)
            .frame(minHeight: 36)
        let isResetting = store.status.state == "resetting"
        let resetAction = {
            onUIInteraction()
            store.resetLocation()
        }

        if #available(iOS 26, *) {
            Button(role: .destructive, action: resetAction) { label }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .disabled(isResetting)
                .accessibilityLabel("Reset to real GPS")
        } else {
            Button(role: .destructive, action: resetAction) { label }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(isResetting)
                .accessibilityLabel("Reset to real GPS")
        }
    }
}
