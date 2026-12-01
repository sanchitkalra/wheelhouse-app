import SwiftUI
import WheelhouseUI

/// "Always allow this exact command?" Cancel is the ↩ default; the confirm button needs a click or ⌘↩. A validation failure replaces the body (no confirm).
struct AlwaysAllowSheet: View {
    @Environment(\.wheelhouseTheme) private var t
    @Environment(\.wheelhouseFreezeMotion) private var staticRender   // ImageRenderer cannot draw a ScrollView
    let request: AlwaysAllowRequest, onCancel: () -> Void, onConfirm: () -> Void
    static let cap: CGFloat = 320   // the whole command is what gets allowlisted: show all of it, scroll only past this
    static let body = "Wheelhouse will offer one-key approval whenever Claude asks to run exactly this command, in any folder. Anything that differs, even by a space, still goes to Claude's own prompt. This request still needs your answer in the terminal."

    var body: some View {
        let d = request.display
        ConfirmSheet(title: "Always allow this exact command?", message: request.failure ?? Self.body, confirmTitle: "Always allow", destructive: true,
                     showsConfirm: request.failure == nil, onCancel: onCancel, onConfirm: onConfirm) {
            VStack(alignment: .leading, spacing: 6) {
                commandBody(d.text)
                    .frame(maxHeight: Self.cap)
                    .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.terminal.color))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.border.color, lineWidth: Metrics.hairline))   // light: terminal == panel
                    .accessibilityLabel("Command").accessibilityValue(d.text)
                if d.nonASCIICount > 0 { Text("Contains \(d.nonASCIICount) non-ASCII characters. Check them carefully.").font(Fonts.uiSmall).foregroundStyle(t.secondary.color) }
            }
        }
        .accessibilityIdentifier("alwaysAllowSheet")
    }

    @ViewBuilder private func commandBody(_ text: String) -> some View {
        let label = Text(text).font(Fonts.mono(12)).foregroundStyle(t.text.color).frame(maxWidth: .infinity, alignment: .leading).padding(8)
        if staticRender { label.frame(maxHeight: Self.cap, alignment: .top).clipped() }
        else { ScrollView { label.textSelection(.enabled) }.scrollIndicators(.visible) }
    }
}
