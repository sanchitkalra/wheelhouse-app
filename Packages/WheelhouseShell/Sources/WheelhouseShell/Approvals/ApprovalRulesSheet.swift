import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// 480 x 420 sheet listing the exact-command allowlist. ↑↓ select, ⌫ revokes, esc or Done closes.
struct ApprovalRulesSheet: View {
    @Environment(\.wheelhouseTheme) private var t
    @Environment(\.wheelhouseFreezeMotion) private var staticRender   // ImageRenderer cannot draw a ScrollView
    @Bindable var model: ApprovalRulesModel
    let onDone: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Approval rules").font(Fonts.uiMedium).foregroundStyle(t.text.color).accessibilityAddTraits(.isHeader)
            Text("Wheelhouse can approve these exact commands for you. Anything else stays with Claude's own prompt. Matching is exact: a different space, quote or argument is a different command.")
                .font(Fonts.uiSmall).foregroundStyle(t.secondary.color).fixedSize(horizontal: false, vertical: true)
            if let e = model.error { Text(e).font(Fonts.uiSmall).foregroundStyle(t.error.color) }
            if model.isEmpty {
                EmptyState(title: "No approval rules", message: "Use “Always allow this exact command” on a permission request to add one.", systemImage: "checkmark.shield")
                    .frame(maxHeight: .infinity)
            } else {
                list
                    .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.border.color, lineWidth: Metrics.hairline))
                    .frame(maxHeight: .infinity)
            }
            HStack { Spacer(); Button("Done", action: onDone).keyboardShortcut(.cancelAction).buttonStyle(SheetButtonStyle(primary: true)) }
        }
        .padding(20).frame(width: 480, height: 420).background(t.panel.color)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.upArrow) { model.move(-1); return .handled }
        .onKeyPress(.downArrow) { model.move(1); return .handled }
        .onKeyPress(.delete) { model.revokeSelected(); return .handled }
        .onAppear { focused = true; model.reload() }
        .accessibilityElement(children: .contain).accessibilityLabel("Approval rules").accessibilityIdentifier("rulesSheet")
    }

    @ViewBuilder private var list: some View {
        if staticRender { VStack(spacing: 0) { ForEach(model.rules) { row($0) }; Spacer(minLength: 0) }.clipped() }
        else { ScrollView { LazyVStack(spacing: 0) { ForEach(model.rules) { row($0) } } } }
    }

    private func row(_ r: ApprovalRule) -> some View {
        let d = CommandDisplay.sanitize(r.pattern, flavour: .review)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(d.text).font(Fonts.mono(12)).foregroundStyle(t.text.color).lineLimit(3).help(d.text).frame(maxWidth: .infinity, alignment: .leading)
                Text(model.meta(r)).font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            }
            Button("Revoke") { model.revoke(id: r.id) }.buttonStyle(SheetButtonStyle()).help("Revoke this rule")
                .accessibilityLabel("Revoke rule for \(d.oneLine)")
        }
        .padding(10).background(r.id == model.selectedID ? t.selected.color : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
        .contentShape(Rectangle()).onTapGesture { model.selectedID = r.id }
        .accessibilityElement(children: .combine).accessibilityAddTraits(r.id == model.selectedID ? .isSelected : [])
    }
}

/// Owns the sheet's model for the lifetime of the presentation (the sheet closure re-runs on every parent update).
struct ApprovalRulesSheetHost: View {
    @State private var model: ApprovalRulesModel
    let onDone: () -> Void
    init(store: WheelhouseStore?, onDone: @escaping () -> Void) { _model = State(initialValue: ApprovalRulesModel(store: store)); self.onDone = onDone }
    var body: some View { ApprovalRulesSheet(model: model, onDone: onDone) }
}
