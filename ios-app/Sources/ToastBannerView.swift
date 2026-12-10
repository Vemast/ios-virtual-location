import SwiftUI

struct ToastBannerView: View {
    let toast: ToastMessage
    let onDismiss: () -> Void

    private var accentColor: Color {
        switch toast.style {
        case .success: return .green
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }

    var body: some View {
        Button("Dismiss notification", action: onDismiss)
            .buttonStyle(ToastButtonStyle(toast: toast, accentColor: accentColor))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(toast.title). \(toast.subtitle ?? "")")
            .accessibilityHint("Tap to dismiss")
    }
}

private struct ToastButtonStyle: ButtonStyle {
    let toast: ToastMessage
    let accentColor: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: PinLockDesign.Spacing.small) {
            Image(systemName: toast.icon)
                .font(.headline)
                .foregroundStyle(accentColor)
                .frame(width: 28, height: 28)
                .background(accentColor.opacity(0.15), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                if let subtitle = toast.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: PinLockDesign.Spacing.xSmall)

            Image(systemName: "xmark")
                .font(.footnote.bold())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, PinLockDesign.Spacing.medium)
        .padding(.vertical, PinLockDesign.Spacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Capsule())
        .pinLockGlassCapsule(interactive: true)
        .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
        .animation(PinLockDesign.snappyAnimation, value: configuration.isPressed)
    }
}
