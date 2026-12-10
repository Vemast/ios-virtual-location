import SwiftUI

enum PinLockDesign {
    enum Spacing {
        static let xxSmall: CGFloat = 4
        static let xSmall: CGFloat = 8
        static let small: CGFloat = 12
        static let medium: CGFloat = 16
        static let mediumLarge: CGFloat = 20
        static let large: CGFloat = 24
    }

    enum Radius {
        static let card: CGFloat = 22
        static let control: CGFloat = 14
        static let small: CGFloat = 10
    }

    enum Layout {
        static let minTouchTarget: CGFloat = 44
        static let glassContainerSpacing: CGFloat = 10
    }

    static let snappyAnimation: Animation = .snappy(duration: 0.28, extraBounce: 0.08)
    static let smoothAnimation: Animation = .smooth(duration: 0.25)
}

private struct GlassSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        let shielded = content
            .background {
                Color.clear
                    .contentShape(shape)
                    .onTapGesture {}
            }

        if #available(iOS 26, *) {
            shielded
                .glassEffect(.regular, in: shape)
        } else {
            shielded
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        }
    }
}

private struct GlassCapsuleModifier: ViewModifier {
    let isInteractive: Bool

    func body(content: Content) -> some View {
        let surfaced = content.contentShape(Capsule())
        if #available(iOS 26, *) {
            surfaced
                .glassEffect(isInteractive ? .regular.interactive() : .regular, in: Capsule())
        } else {
            surfaced
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.1), radius: 10, y: 4)
        }
    }
}

private struct PinLockCircleSurfaceModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        }
    }
}

struct PinLockPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(PinLockDesign.snappyAnimation, value: configuration.isPressed)
    }
}

struct PinLockCircleIconButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.headline)
                .foregroundStyle(tint)
                .frame(
                    width: PinLockDesign.Layout.minTouchTarget,
                    height: PinLockDesign.Layout.minTouchTarget
                )
                .contentShape(Circle())
                .pinLockGlassCircleSurface()
        }
        .buttonStyle(PinLockPressButtonStyle())
        .accessibilityLabel(title)
    }
}

extension View {
    func pinLockGlassSurface(cornerRadius: CGFloat = PinLockDesign.Radius.card) -> some View {
        modifier(GlassSurfaceModifier(cornerRadius: cornerRadius))
    }

    func pinLockGlassCapsule(interactive: Bool = false) -> some View {
        modifier(GlassCapsuleModifier(isInteractive: interactive))
    }

    func pinLockGlassCircleSurface() -> some View {
        modifier(PinLockCircleSurfaceModifier())
    }
}
