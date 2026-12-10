import SwiftUI

struct MapPinView: View {
    enum Variant {
        case selected(isBusy: Bool)
        case locked
    }

    let variant: Variant
    let label: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var pinColor: Color {
        switch variant {
        case .locked:
            return .green
        case .selected(let isBusy):
            return isBusy ? .orange : .blue
        }
    }

    private var symbolName: String {
        switch variant {
        case .locked:
            return "lock.fill"
        case .selected:
            return "mappin"
        }
    }

    var body: some View {
        VStack(spacing: PinLockDesign.Spacing.xxSmall) {
            Text(label)
                .font(.caption.bold())
                .foregroundStyle(.primary)
                .padding(.horizontal, PinLockDesign.Spacing.xSmall)
                .padding(.vertical, 3)
                .pinLockGlassCapsule()

            ZStack {
                if case .locked = variant, !reduceMotion {
                    PhaseAnimator([false, true]) { pulse in
                        Circle()
                            .stroke(Color.green.opacity(pulse ? 0.0 : 0.45), lineWidth: 3)
                            .frame(width: 44, height: 44)
                            .scaleEffect(pulse ? 1.45 : 0.9)
                    } animation: { _ in
                        .easeOut(duration: 1.6)
                    }
                }

                Image(systemName: symbolName)
                    .font(.headline.bold())
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(pinColor.gradient, in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(.white, lineWidth: 2.5)
                    }
                    .shadow(color: pinColor.opacity(0.35), radius: 6, y: 3)
            }
            .scaleEffect(appeared ? 1.0 : 0.72)
        }
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.snappy(duration: 0.18, extraBounce: 0.08)) {
                    appeared = true
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}
