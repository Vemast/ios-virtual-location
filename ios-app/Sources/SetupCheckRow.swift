import SwiftUI

/// One check in Setup Check: status icon, title, explanation, and an optional fix button.
struct SetupCheckRow: View {
    let check: SetupCheck
    let onAction: (SetupCheck.Action) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: PinLockDesign.Spacing.small) {
            Image(systemName: iconName)
                .font(.title3)
                .foregroundStyle(iconColor)
                .frame(minWidth: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                    .font(.headline)
                Text(check.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(check.title), \(statusDescription). \(check.detail)")

            Spacer(minLength: PinLockDesign.Spacing.xSmall)

            if let action = check.action, let actionTitle = check.actionTitle {
                Button(actionTitle) {
                    onAction(action)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .accessibilityHint(check.title)
            }
        }
        .padding(.vertical, 2)
    }

    private var iconName: String {
        switch check.status {
        case .ready: "checkmark.circle.fill"
        case .attention: "exclamationmark.circle.fill"
        case .problem: "xmark.octagon.fill"
        case .info: "info.circle"
        }
    }

    private var iconColor: Color {
        switch check.status {
        case .ready: .green
        case .attention: .orange
        case .problem: .red
        case .info: .secondary
        }
    }

    private var statusDescription: String {
        switch check.status {
        case .ready: "ready"
        case .attention: "needs attention"
        case .problem: "problem"
        case .info: "information"
        }
    }
}
