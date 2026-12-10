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
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        }
    }
}

private struct GlassCapsuleModifier: ViewModifier {
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(isInteractive ? .regular.interactive() : .regular, in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.1), radius: 10, y: 4)
        }
    }
}

private struct GlassCircleButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .frame(minWidth: PinLockDesign.Layout.minTouchTarget, minHeight: PinLockDesign.Layout.minTouchTarget)
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .frame(minWidth: PinLockDesign.Layout.minTouchTarget, minHeight: PinLockDesign.Layout.minTouchTarget)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        }
    }
}

extension View {
    func pinLockGlassSurface(cornerRadius: CGFloat = PinLockDesign.Radius.card) -> some View {
        modifier(GlassSurfaceModifier(cornerRadius: cornerRadius))
    }

    func pinLockGlassCapsule(interactive: Bool = false) -> some View {
        modifier(GlassCapsuleModifier(isInteractive: interactive))
    }

    func pinLockGlassCircleButton() -> some View {
        modifier(GlassCircleButtonModifier())
    }
}
