import SwiftUI

struct StatusPillView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let action: () -> Void

    private var indicatorColor: Color {
        switch store.status.state {
        case "locked":
            return .green
        case "reconnecting", "starting_vpn", "connecting", "mounting_ddi", "pairing", "resetting":
            return .orange
        case "error":
            return .red
        default:
            return .secondary
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                statusIndicator

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: PinLockDesign.Spacing.xxSmall) {
                        Text(store.friendlyStatusTitle)
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if store.isLocked && !store.isOnline {
                            Text("OFFLINE")
                                .font(.caption.bold())
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.green.opacity(0.16), in: Capsule())
                        }
                    }

                    Text(store.friendlyStatusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, PinLockDesign.Spacing.medium)
            .padding(.vertical, PinLockDesign.Spacing.xSmall)
            .frame(minHeight: PinLockDesign.Layout.minTouchTarget)
            .contentShape(Capsule())
            .pinLockGlassCapsule(interactive: true)
        }
        .buttonStyle(PinLockPressButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(store.friendlyStatusTitle), \(store.friendlyStatusSubtitle)")
        .accessibilityHint("Opens PinLock setup and status")
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if store.isBusy {
            ProgressView()
                .controlSize(.small)
                .tint(indicatorColor)
        } else if store.isLocked && !reduceMotion {
            PhaseAnimator([false, true]) { isExpanded in
                ZStack {
                    Circle()
                        .fill(indicatorColor.opacity(isExpanded ? 0.18 : 0.38))
                        .frame(width: 18, height: 18)
                        .scaleEffect(isExpanded ? 1.25 : 0.9)
                    Circle()
                        .fill(indicatorColor)
                        .frame(width: 10, height: 10)
                }
            } animation: { _ in
                .easeInOut(duration: 1.2)
            }
        } else {
            Circle()
                .fill(indicatorColor)
                .frame(width: 10, height: 10)
        }
    }
}
