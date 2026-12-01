import Foundation
import AppKit
import WheelhouseCore
import WheelhouseReader
import WheelhouseTerminal

/// Reader size slots, focus rules for full mode (R6, R7), opening files, and the reader-only shortcuts (m6 4.6, 7.3, 7.5).
extension ShellModel {
    // MARK: slots. Full spans both: whichever slot is full stays the active one until it ends.
    var readerSlotIsProject: Bool {
        if readerSessionSlot.size == .full { return false }
        if readerProjectSlot.size == .full { return true }
        return selectedTab == .project
    }
    public var readerSlot: ReaderSizeState { readerSlotIsProject ? readerProjectSlot : readerSessionSlot }
    public var readerSize: ReaderSize { readerSlot.size }
    public var readerVisible: Bool { readerSize != .hidden }
    public var readerFocused: Bool { readerSize == .focus }
    public var readerIsFull: Bool { readerSessionSlot.size == .full || readerProjectSlot.size == .full }

    /// Applies one state-machine move to the active slot, then fixes keyboard focus for the transition.
    func mutateReader(_ f: (inout ReaderSizeState) -> Void) {
        let old = readerSize
        if readerSlotIsProject { var s = readerProjectSlot; f(&s); readerProjectSlot = s } else { var s = readerSessionSlot; f(&s); readerSessionSlot = s }
        if readerSize == .full, old != .full { readerCoveredFrom = old }   // the geometry the overlay keeps beneath it (R6)
        readerFocusTransition(from: old, to: readerSize)
    }
    public func toggleReader() { mutateReader { $0.toggle() } }          // ⌥⌘B
    public func cycleReaderSize() { mutateReader { $0.cycle() } }        // ⇧⌘↩ (from hidden: opens at focus)
    public func toggleReaderFull() { mutateReader { $0.toggleFull() } }  // header icon
    public func escapeReader() { mutateReader { $0.escape() } }          // Esc, full only
    func revealReader() { mutateReader { $0.reveal() } }
    /// Any selection / focus change in the centre ends full mode.
    public func leaveFull() { if readerIsFull { mutateReader { $0.leaveFull() } } }

    func readerSlotChanged(from old: ReaderSizeState, session: Bool) {
        let new = session ? readerSessionSlot : readerProjectSlot
        if session, (new.size != .hidden) != layout.readerOpen { layout.readerOpen = new.size != .hidden }
    }
    func syncSessionSlotFromLayout() {   // layout.readerOpen written directly (restore, tests)
        guard (readerSessionSlot.size != .hidden) != layout.readerOpen else { return }
        readerSessionSlot = ReaderSizeState(size: layout.readerOpen ? .side : .hidden, restore: readerSessionSlot.restore)
    }

    // MARK: focus (R7). While full no terminal has the keyboard; leaving full gives it back.
    func readerFocusTransition(from old: ReaderSize, to new: ReaderSize) {
        if new == .full, old != .full {
            readerReturnFocus = manager?.focusedTerminalID()
            focusReaderWebView()
        } else if old == .full, new != .full {
            let id = readerReturnFocus; readerReturnFocus = nil
            if let id, let m = manager { m.backend.focus(id: id) } else { focusTerminalUnlessFull() }
        } else if new == .hidden, readerHasFocus { readerHasFocus = false; focusTerminalUnlessFull() }
    }
    func focusReaderWebView() {
        guard let w = readerWebHost?.webView else { return }
        w.window?.makeFirstResponder(w)
    }
    /// Called by the focus probe when the window's first responder moves into / out of the reader web view.
    public func readerFocusChanged(_ focused: Bool) { if readerHasFocus != focused { readerHasFocus = focused } }

    // MARK: models and the single web view
    public func readerModel(forProject id: String) -> ReaderModel {
        if let m = readerModels[id] { return m }
        let m = readerServices.makeModel()
        m.onEmpty = { [weak self] in   // closing the last tab closes the pane (only the selected project's pane is on screen)
            guard let self, self.selectedProjectID == id, self.readerVisible else { return }
            self.toggleReader()
        }
        readerModels[id] = m
        return m
    }
    public var activeReaderModel: ReaderModel? { selectedProjectID.map { readerModel(forProject: $0) } }

    /// Makes the web view show the selected project's tabs. A no-op when it already does (a size change never re-sends `show`, R6).
    public func bindReader() {
        guard let host = readerWebHost, let pid = selectedProjectID, readerBound != pid else { return }
        if let old = readerBound { readerModels[old]?.detach(host) }
        readerBound = pid
        readerModel(forProject: pid).attach(host)
    }
    public func ensureReaderHost() -> WebReaderHost {
        if let h = readerWebHost { return h }
        let h = WebReaderHost(grants: readerServices.grants); readerWebHost = h
        h.webView.escapeHandler = { [weak self] in
            guard let self, self.readerSize == .full else { return false }
            self.escapeReader(); return true
        }
        return h
    }

    // MARK: opening
    /// The only way a file reaches a tab. Origins are all user-originated; agent events never call this (R3).
    @discardableResult
    func openInReader(_ target: LinkTarget, origin: OpenOrigin, project: String? = nil, worktree: String? = nil) -> Bool {
        guard case .file = target, let pid = project ?? selectedProjectID else { return false }
        if pid == selectedProjectID { bindReader() }
        guard readerModel(forProject: pid).open(target, origin: origin, worktree: worktree ?? selectedCwd) != nil else { return false }
        revealReader()   // hidden -> its restore size; any other size (including full) stays
        return true
    }

    // MARK: terminal links (m6 2.2)
    /// Where a relative link resolves: the session's cwd for an agent pane, the dock's start cwd for a dock shell.
    func linkContext(for terminalID: String) -> (cwd: String, project: String)? {
        if let s = manager?.sessions[terminalID] { return (s.cwd, s.projectId) }
        let parts = terminalID.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count >= 2, parts[0] == "dock" else { return nil }
        for g in snapshot.groups { for r in g.live where r.id == parts[1] { return (r.project.worktreePath ?? g.repo.path, r.id) } }
        return nil
    }
    func linkCwd(for terminalID: String) -> String? { linkContext(for: terminalID)?.cwd }

    // MARK: reader-only shortcuts (disabled outside their context by KeyRouting)
    public var readerKeyState: ReaderKeyState {
        let m = activeReaderModel, t = m?.activeTab
        var diff = false
        if let t, case .changes = t.hasDiff { diff = true }
        return ReaderKeyState(full: readerIsFull, visible: readerVisible, tabCount: m?.tabs.count ?? 0,
                              markdownContent: t.map { $0.kind == .markdown && $0.mode == .content && $0.load == .ready } ?? false, hasDiff: diff)
    }
    func performReader(_ s: AppShortcut) {
        guard let m = activeReaderModel else { return }
        switch s {
        case .readerOutline:
            readerOutlineOpen.toggle()
            if readerOutlineOpen, !readerHasFocus { focusReaderWebView() }
        case .readerNextTab: m.next()
        case .readerPreviousTab: m.previous()
        case .readerToggleDiff:
            if let t = m.activeTab { m.setMode(t.mode == .diff ? .content : .diff, for: t.id) }
        default: break
        }
    }
    /// ⌘W with the reader focused: closes the active reader tab (no tab: nothing).
    func closeReaderTab() { if let m = activeReaderModel, let id = m.activeID { m.close(id) } }
}

extension ShellModel: TerminalLinkHandling {
    public func terminalDidActivateLink(_ link: TerminalLink, in terminalID: String) {
        guard let ctx = linkContext(for: terminalID) else { return }
        let target = LinkResolver.resolve(link.raw, cwd: ctx.cwd, home: NSHomeDirectory(), files: readerServices.probe)
        switch target {
        case .web(let url): readerServices.urls.openInBrowser(url)
        case .file: openInReader(target, origin: .terminalLink, project: ctx.project, worktree: ctx.cwd)
        case .ignored: break
        }
    }
    public func terminalHoverLinkChanged(_ raw: String?, in terminalID: String) {}
}
