import SwiftUI

/// A filled button that keeps its colour while MoShot is not the active app.
/// MoShot's panels never activate the app, and the system's prominent style turns grey there.
struct ProminentButtonStyle: ButtonStyle {
    var color: Color

    func makeBody(configuration: Configuration) -> some View {
        ProminentButton(configuration: configuration, color: color)
    }

    private struct ProminentButton: View {
        let configuration: Configuration
        let color: Color
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize

        var body: some View {
            configuration.label
                .font(controlSize == .large ? .body.weight(.medium) : .callout.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, controlSize == .large ? 14 : 10)
                .frame(minHeight: controlSize == .large ? 28 : 22)
                .background(
                    color.opacity(configuration.isPressed ? 0.75 : 1),
                    in: RoundedRectangle(cornerRadius: controlSize == .large ? 7 : 6)
                )
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
        }
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static func prominent(_ color: Color) -> ProminentButtonStyle {
        ProminentButtonStyle(color: color)
    }
}
