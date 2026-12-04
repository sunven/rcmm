import SwiftUI

struct AppPrimaryButtonStyle: ButtonStyle {
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isEnabled ? RCMMColor.onAccent : RCMMColor.textMuted)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: height)
            .background {
                RoundedRectangle(cornerRadius: RCMMLayout.controlRadius, style: .continuous)
                    .fill(backgroundColor(isPressed: configuration.isPressed))
            }
            .overlay {
                RoundedRectangle(cornerRadius: RCMMLayout.controlRadius + 2, style: .continuous)
                    .strokeBorder(isFocused ? RCMMColor.accent : .clear, lineWidth: 2)
                    .padding(-4)
            }
            .contentShape(RoundedRectangle(cornerRadius: RCMMLayout.controlRadius, style: .continuous))
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : RCMMMotion.feedback, value: configuration.isPressed)
    }

    private var horizontalPadding: CGFloat {
        switch controlSize {
        case .mini: return 8
        case .small: return 12
        case .large, .extraLarge: return 20
        default: return 16
        }
    }

    private var height: CGFloat {
        switch controlSize {
        case .mini: return 24
        case .small: return 28
        case .large, .extraLarge: return 40
        default: return 32
        }
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        guard isEnabled else { return RCMMColor.surfaceSoft }
        return isPressed || isHovered ? RCMMColor.accentPressed : RCMMColor.accent
    }
}
