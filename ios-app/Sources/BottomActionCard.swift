import CoreLocation
import SwiftUI

struct BottomActionCard: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.openURL) private var openURL

    let selectedCoord: CLLocationCoordinate2D?
    let onUIInteraction: () -> Void
    let onClearSelection: () -> Void
    let onRequestSaveFavorite: () -> Void
    let onSelectCurrentLocation: () -> Void
    let onOpenFavorites: () -> Void
    let onOpenSetup: () -> Void
    let onOpenSettings: () -> Void
    let onOpenDisclaimers: () -> Void
    let onSelectLastPin: (LastPin) -> Void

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
            return "Mounting Image…"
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
                if let lastPin = store.lastPin, !store.isLockActive {
                    lastPinRow(lastPin)
                }
            }

            if !store.isReadyToLock {
                setupCallout
            } else if store.lockBlockedByTunnelOff && !store.isLockActive {
                tunnelOffCallout
            } else if store.status.state == "error" {
                errorCallout
            } else if store.status.state == "reconnecting" {
                reconnectingCallout
            } else if store.status.state == "idle" && store.showRealFixRecoveryHint {
                realFixRecoveryCallout
            } else if store.status.state == "locked" {
                lockedReminderBanner
            }

            if let coord = selectedCoord {
                actionButtonsRow(for: coord)
            } else {
                emptySelectionActions
            }
        }
        .padding(PinLockDesign.Spacing.medium)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.card)
        .onDisappear {
            copyFeedbackTask?.cancel()
        }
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
                    .fixedSize(horizontal: false, vertical: true)
                Text("Or search above or pick a saved place.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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

            if store.isLockActive {
                Spacer()
                resetActionButton
            }
        }
    }

    private func pinHeaderRow(for coord: CLLocationCoordinate2D) -> some View {
        VStack(alignment: .leading, spacing: PinLockDesign.Spacing.xSmall) {
            HStack(alignment: .top, spacing: PinLockDesign.Spacing.xSmall) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: PinLockDesign.Spacing.xxSmall) {
                        Text(store.selectedPlaceName ?? "Selected Pin")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)

                        if matchesLocked {
                            Image(systemName: "lock.fill")
                                .font(.caption.bold())
                                .foregroundStyle(.green)
                                .accessibilityLabel("Currently locked")
                        }
                    }

                    Text(String(format: "%.6f, %.6f", coord.latitude, coord.longitude))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: PinLockDesign.Spacing.xSmall)

                Button {
                    onUIInteraction()
                    onClearSelection()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PinLockPressButtonStyle())
                .accessibilityLabel("Dismiss selected pin")
                .accessibilityHint("Clears the selected pin and collapses this panel")
            }

            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                Button {
                    onUIInteraction()
                    onRequestSaveFavorite()
                } label: {
                    Label(alreadySaved ? "Saved" : "Save Place", systemImage: alreadySaved ? "star.fill" : "star")
                        .frame(minHeight: 28)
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
                    Label(copiedRecently ? "Copied" : "Copy Coords", systemImage: copiedRecently ? "checkmark" : "doc.on.doc")
                        .frame(minHeight: 28)
                        .contentShape(Capsule())
                }
                .buttonStyle(.bordered)
                .tint(copiedRecently ? .green : .secondary)
                .controlSize(.small)
                .accessibilityLabel(copiedRecently ? "Coordinates copied" : "Copy coordinates")

                Spacer(minLength: 0)
            }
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
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Import your pairing file & turn \(store.vpnAppChoice.shortName) ON to enable locking.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: PinLockDesign.Spacing.xSmall)
                Text("Start Setup")
                    .font(.subheadline.bold())
                    .foregroundStyle(.blue)
                    .fixedSize()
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
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Settings") {
                onUIInteraction()
                onOpenSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(PinLockDesign.Spacing.small)
        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
    }

    private var reconnectingCallout: some View {
        HStack(spacing: PinLockDesign.Spacing.xSmall) {
            ProgressView()
                .controlSize(.small)
                .tint(.orange)
            Text(
                store.tunnelRoute.vpnIsOff
                    ? "\(store.vpnAppChoice.shortName) is off. Turn it back on to restore your pin."
                    : "Tunnel interrupted — retrying connection…"
            )
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if store.tunnelRoute.vpnIsOff, let vpnAppURL = store.vpnAppURL {
                Button("Open") {
                    onUIInteraction()
                    openURL(vpnAppURL)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Open \(store.vpnAppChoice.shortName)")
            }
        }
        .padding(PinLockDesign.Spacing.small)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
    }

    /// Shown when Lock was tapped while the loopback VPN is off.
    private var tunnelOffCallout: some View {
        let vpnName = store.vpnAppChoice.shortName
        return VStack(alignment: .leading, spacing: PinLockDesign.Spacing.xSmall) {
            HStack(alignment: .top, spacing: PinLockDesign.Spacing.xSmall) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text("\(vpnName) is off. Turn on the PinLock profile in \(vpnName), then lock again.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                if let vpnAppURL = store.vpnAppURL {
                    Button("Open \(vpnName)", systemImage: "arrow.up.forward.app") {
                        onUIInteraction()
                        openURL(vpnAppURL)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                if let selectedCoord {
                    Button("Try Anyway") {
                        onUIInteraction()
                        store.lockLocation(selectedCoord, skipTunnelCheck: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityHint("Locks without checking for \(vpnName)")
                }
            }
        }
        .padding(PinLockDesign.Spacing.small)
        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
    }

    /// The last locked place. Tapping moves the pin there; the user then chooses whether to lock it.
    private func lastPinRow(_ pin: LastPin) -> some View {
        Button {
            onUIInteraction()
            onSelectLastPin(pin)
        } label: {
            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last Pin: \(pin.displayName)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("Locked \(pin.lockedAt, format: .relative(presentation: .named))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, PinLockDesign.Spacing.small)
            .padding(.vertical, PinLockDesign.Spacing.xSmall)
            .frame(maxWidth: .infinity, minHeight: PinLockDesign.Layout.minTouchTarget, alignment: .leading)
            .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
            .contentShape(RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Moves the pin here so you can lock it again")
        .accessibilityAction(named: "Forget Last Pin") {
            store.forgetLastPin()
        }
        .contextMenu {
            Button("Forget Last Pin", systemImage: "trash", role: .destructive) {
                store.forgetLastPin()
            }
        }
    }

    private var realFixRecoveryCallout: some View {
        HStack(spacing: PinLockDesign.Spacing.xSmall) {
            Image(systemName: "location.magnifyingglass")
                .foregroundStyle(.orange)
            Text(store.realFixRecoveryMessage)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Refresh") {
                onUIInteraction()
                store.refreshRealLocation()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(PinLockDesign.Spacing.small)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.control))
    }

    private var lockedReminderBanner: some View {
        Button {
            onUIInteraction()
            onOpenDisclaimers()
        } label: {
            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                Image(systemName: "bolt.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Text(
                    store.vpnAppChoice == .clashMi
                        ? "Keep PinLock open & Clash Mi ON · On cellular-only, flip Airplane Mode ON for 3s to lock/reset"
                        : "Keep PinLock open & WireGuard ON · Switch to Clash Mi for offline"
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, PinLockDesign.Spacing.small)
            .padding(.vertical, 6)
            .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: PinLockDesign.Radius.small))
            .contentShape(RoundedRectangle(cornerRadius: PinLockDesign.Radius.small))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Lock reminders. Tap to view full disclaimers.")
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
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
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
