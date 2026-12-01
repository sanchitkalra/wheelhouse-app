import SwiftUI
import WheelhouseUI

/// Token-styled replacement for system alerts. Destructive: Cancel is the keyboard default (↩), the confirm button is
/// error-filled and needs a click or ⌘↩. Non-destructive: confirm is the default (↩) in the primary style.
struct ConfirmSheet<Extra: View>: View {
    @Environment(\.wheelhouseTheme) private var t
    let title: String, message: String, confirmTitle: String, destructive: Bool
    var cancelTitle = "Cancel"
    var showsConfirm = true
    let onCancel: () -> Void, onConfirm: () -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Fonts.uiMedium).foregroundStyle(t.text.color).accessibilityAddTraits(.isHeader)
            Text(message).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).fixedSize(horizontal: false, vertical: true)
            extra
            ConfirmButtons(confirmTitle: confirmTitle, destructive: destructive, cancelTitle: cancelTitle, showsConfirm: showsConfirm,
                           onCancel: onCancel, onConfirm: onConfirm)
        }
        .padding(20).frame(width: 400).background(t.panel.color)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

extension ConfirmSheet where Extra == EmptyView {
    init(title: String, message: String, confirmTitle: String, destructive: Bool, cancelTitle: String = "Cancel", showsConfirm: Bool = true,
         onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.init(title: title, message: message, confirmTitle: confirmTitle, destructive: destructive, cancelTitle: cancelTitle,
                  showsConfirm: showsConfirm, onCancel: onCancel, onConfirm: onConfirm) { EmptyView() }
    }
}

/// Cancel + confirm row shared by every confirmation sheet.
struct ConfirmButtons: View {
    let confirmTitle: String, destructive: Bool
    var cancelTitle = "Cancel"
    var showsConfirm = true
    let onCancel: () -> Void, onConfirm: () -> Void
    var body: some View {
        HStack {
            Spacer()
            if destructive {
                Button(cancelTitle, action: onCancel).keyboardShortcut(.defaultAction).buttonStyle(SheetButtonStyle())
                if showsConfirm {
                    Button(confirmTitle, action: onConfirm).keyboardShortcut(.return, modifiers: .command).buttonStyle(DestructiveButtonStyle())
                }
            } else {
                Button(cancelTitle, action: onCancel).keyboardShortcut(.cancelAction).buttonStyle(SheetButtonStyle())
                if showsConfirm { Button(confirmTitle, action: onConfirm).keyboardShortcut(.defaultAction).buttonStyle(SheetButtonStyle(primary: true)) }
            }
        }
    }
}

/// error-filled with `terminal` text: 6.70:1 dark, 4.74:1 light (Tok.contrast; asserted in tests).
struct DestructiveButtonStyle: ButtonStyle {
    @Environment(\.wheelhouseTheme) private var t
    static func contrast(_ t: Theme) -> Double { t.terminal.contrast(on: t.error) }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Fonts.ui).foregroundStyle(t.terminal.color).padding(.horizontal, 12).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.error.color.opacity(configuration.isPressed ? 0.85 : 1)))
            .contentShape(Rectangle())
    }
}
