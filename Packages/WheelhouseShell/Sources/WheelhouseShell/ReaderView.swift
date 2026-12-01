import SwiftUI
import WheelhouseUI
import WheelhouseReader

/// The reader pane: header, path row, then the single web view (always mounted, R6) with notices / the HTML preview laid over it.
struct ReaderView: View {
    @Environment(\.wheelhouseTheme) private var t
    let model: ShellModel
    let fixtureContent: Bool

    var body: some View {
        let reader = fixtureContent ? nil : model.activeReaderModel
        VStack(spacing: 0) {
            ReaderHeaderView(model: model, reader: reader, fixture: fixtureContent)
            if let reader, let tab = reader.activeTab { ReaderPathRow(model: model, reader: reader, tab: tab) }
            if fixtureContent { PlanFixture() }
            else if let reader { ReaderContent(model: model, reader: reader) }
        }
        .background(t.reader.color)
        .background(ReaderFocusProbe(webView: model.readerWebHost?.webView) { model.readerFocusChanged($0) })
        .onAppear { if !fixtureContent { _ = model.ensureReaderHost(); model.bindReader(); sendTheme() } }
        .onChange(of: model.selectedProjectID) { _, _ in if !fixtureContent { model.bindReader() } }
        .onChange(of: t) { _, _ in sendTheme() }
        .onChange(of: model.readerSize) { _, _ in sendTheme() }   // the 600 px measure follows the size; `show` is never re-sent
    }

    /// Theme and measure travel as CSS variables on the `theme` message (markdown measure: 600 px in focus and full, free in side).
    private func sendTheme() {
        guard !fixtureContent, let host = model.readerWebHost else { return }
        var p = ReaderTheme.make(t)
        p.vars["--measure"] = model.readerSize == .focus || model.readerSize == .full ? "600px" : "none"
        host.send(.theme(p))
    }
}

private struct ReaderContent: View {
    @Environment(\.wheelhouseTheme) private var t
    let model: ShellModel
    let reader: ReaderModel

    var body: some View {
        ZStack {
            if let host = model.readerWebHost { ReaderWebContainer(host: host) }
            if reader.tabs.isEmpty {
                EmptyState(title: "No file open", message: "Cmd-click a path or link in the terminal to read it here.", systemImage: "doc.text")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(t.reader.color)
            } else if let tab = reader.activeTab {
                if let notice = ReaderNotice.make(tab) {
                    ReaderNoticeView(notice: notice, path: tab.path, onOpen: { model.readerServices.urls.openInDefaultApp($0) },
                                     onReveal: { model.readerServices.urls.reveal($0) })
                } else if tab.kind == .html, tab.mode == .content, tab.load == .ready { htmlPreview(tab) }
            }
        }
    }

    private func htmlPreview(_ tab: ReaderTab) -> some View {
        VStack(spacing: 0) {
            if let r = reader.htmlReport, !r.isClean {
                HTMLNoticeBar(onViewSource: { reader.setMode(.source, for: tab.id) },
                              onOpenInBrowser: { model.readerServices.urls.openInBrowser(URL(fileURLWithPath: tab.path)) })
            }
            HTMLPreviewView(token: reader.token(for: tab.id), theme: ReaderTheme.make(t), grants: model.readerServices.grants, generation: reader.revision,
                            onOpenLink: { reader.openLink($0, inTab: tab.id) })
        }
        .background(t.reader.color)
    }
}
