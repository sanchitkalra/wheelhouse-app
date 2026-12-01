import SwiftUI
import WheelhouseCore
import WheelhouseUI

struct FieldBackground: View {
    @Environment(\.wheelhouseTheme) private var t
    var body: some View {
        RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.bg.color)
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.border.color, lineWidth: Metrics.hairline))
    }
}

/// Inline error under a field: `error` token, `uiSmall`, never an alert.
struct FieldError: View {
    @Environment(\.wheelhouseTheme) private var t
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Fonts.uiSmall).foregroundStyle(t.error.color).fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Error: \(text)")
    }
}

/// A typed git error; `gitFailed` gets a "Show details" disclosure with the full stderr.
struct ErrorDetails: View {
    let error: GitWorktreeError
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FieldError(error.message)
            if case .gitFailed(let stderr) = error {
                DisclosureGroup("Show details", isExpanded: $open) { Text(stderr).font(Fonts.mono(11)).textSelection(.enabled) }
                    .font(Fonts.uiSmall)
            }
        }
    }
}

struct SheetButtonStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, primary: primary)
    }
    private struct Label: View {
        @Environment(\.wheelhouseTheme) private var t
        @Environment(\.isEnabled) private var enabled
        let configuration: ButtonStyleConfiguration, primary: Bool
        var body: some View {
            configuration.label.font(Fonts.ui).foregroundStyle((primary ? t.terminal : t.secondary).color).padding(.horizontal, 12).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(primary ? t.text.color : (configuration.isPressed ? t.selected.color : .clear)))
                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.borderStrong.color, lineWidth: primary ? 0 : Metrics.hairline))
                .opacity(enabled ? 1 : 0.45).contentShape(Rectangle())
        }
    }
}
