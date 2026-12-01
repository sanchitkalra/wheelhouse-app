import SwiftUI
import WheelhouseUI
import WheelhouseReader

/// Failure / notice panel that replaces the content (m6 7.1). Buttons never launch anything runnable: executables are revealed (R11).
struct ReaderNoticeView: View {
    @Environment(\.wheelhouseTheme) private var t
    let notice: ReaderNotice
    let path: String
    var onOpen: (String) -> Void = { _ in }
    var onReveal: (String) -> Void = { _ in }

    static func action(forPath path: String) -> DefaultAppPolicy.Action { DefaultAppPolicy.action(forPath: path, uti: nil) }

    var body: some View {
        let reveal = Self.action(forPath: path) == .reveal
        VStack(spacing: 10) {
            EmptyState(title: notice.title, message: notice.message, systemImage: "doc.questionmark")
            if notice.offersExternalOpen {
                Button(reveal ? "Reveal in Finder" : "Open in default app") { reveal ? onReveal(path) : onOpen(path) }
                    .buttonStyle(.bordered).accessibilityHint(reveal ? "Shows the file in Finder without opening it" : "Opens the file in its default app")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(t.reader.color)
        .accessibilityElement(children: .contain).accessibilityLabel("\(notice.title). \(notice.message)")
    }
}

/// Bar above an HTML preview that uses scripts or external files (m6 6.4).
struct HTMLNoticeBar: View {
    @Environment(\.wheelhouseTheme) private var t
    var onViewSource: () -> Void, onOpenInBrowser: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(Fonts.icon(11)).foregroundStyle(t.secondary.color)
            Text(HTMLNotice.text).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("View source", action: onViewSource)
            Button("Open in browser", action: onOpenInBrowser)
        }
        .buttonStyle(.bordered).controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6).background(t.panel.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
        .accessibilityElement(children: .contain).accessibilityLabel(HTMLNotice.text)
    }
}
