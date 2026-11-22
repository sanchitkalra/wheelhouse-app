import SwiftUI

/// Sidebar "Add todo" row; becomes an inline field (label "New todo"). ↩ saves and keeps the field, esc cancels, blank is ignored.
public struct TodoAddRow: View {
    @Environment(\.helmTheme) private var t
    @State private var text = ""
    @FocusState private var focused: Bool
    let isAdding: Bool, onBegin: () -> Void, onSubmit: (String) -> Void, onCancel: () -> Void
    public init(isAdding: Bool, onBegin: @escaping () -> Void, onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.isAdding = isAdding; self.onBegin = onBegin; self.onSubmit = onSubmit; self.onCancel = onCancel
    }
    /// Trimmed text to save, nil when blank.
    nonisolated public static func cleaned(_ s: String) -> String? {
        let c = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }
    public var body: some View {
        if isAdding {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(Fonts.icon(11)).foregroundStyle(t.muted.color)
                TextField("New todo", text: $text).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                    .focused($focused).accessibilityLabel("New todo")
                    .onSubmit { if let c = Self.cleaned(text) { onSubmit(c); text = "" }; focused = true }
                    .onExitCommand { text = ""; onCancel() }
            }
            .padding(.horizontal, 8).frame(height: Metrics.row).frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { focused = true }
        } else {
            ActionRow("Add todo", systemImage: "plus", action: onBegin).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
