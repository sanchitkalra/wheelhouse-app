import SwiftUI
import WheelhouseCore
import WheelhouseUI

struct ApprovalBarActions {
    var showsShortcut = true   // the ⌥⌘↩ hint belongs to the focused pane's bar only
    var approve: (PendingApproval) -> Void = { _ in }
    var review: () -> Void = {}
    var alwaysAllow: () -> Void = {}
    var rules: () -> Void = {}
}

/// Model-bound wrapper: finds the session's content and ticks the clock (arming one-shot, then 1 Hz countdown).
struct ApprovalBar: View {
    let model: ShellModel, sessionID: String
    var body: some View {
        let pending = model.approvals.pending(forSession: sessionID).map(model.approvals.effective)
        if let schedule = Self.schedule(pending) { TimelineView(.explicit(schedule)) { ctx in bar(now: ctx.date) } }
        else { bar(now: Date()) }
    }
    @ViewBuilder private func bar(now: Date) -> some View {
        let s = model.manager?.sessions[sessionID]
        let pending = model.approvals.pending(forSession: sessionID).map(model.approvals.effective)
        if let c = ApprovalBarContent.make(sessionId: sessionID, running: model.manager?.running.contains(sessionID) == true, waiting: s?.state == .waiting,
                                           pending: pending, request: model.permissionRequest(for: sessionID),
                                           timedOut: model.approvals.timedOutSessions.contains(sessionID), now: now) {
            ApprovalBarView(content: c, now: now, sessionTitle: s?.title ?? "session", actions: ApprovalBarActions(
                showsShortcut: model.selectedPaneSessionID == sessionID,
                approve: { model.approve(approvalID: $0.id, session: sessionID) },
                review: { model.review(approvalID: pending?.id, session: sessionID) },
                alwaysAllow: { model.requestAlwaysAllow(session: sessionID) },
                rules: { model.rulesSheetOpen = true }))
        }
    }
    /// Arming edge, then every second until expiry (a finite list: no timer outlives the approval).
    static func schedule(_ p: PendingApproval?) -> [Date]? {
        guard let p else { return nil }
        let end = Date(timeIntervalSince1970: Double(p.expiresAt))
        var d = [p.shownAt.addingTimeInterval(ApprovalCenter.armDelay)], t = d[0]
        while t < end && d.count < 64 { t = t.addingTimeInterval(1); d.append(t) }
        return d
    }
}

/// Overlay at the top of the terminal area; never resizes the terminal. Approve mode has the only Approve control (I4).
struct ApprovalBarView: View {
    @Environment(\.wheelhouseTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.wheelhouseFreezeMotion) private var staticRender   // ImageRenderer cannot draw a ScrollView
    let content: ApprovalBarContent, now: Date, sessionTitle: String, actions: ApprovalBarActions
    @State private var menuOpen = false
    @State private var commandHeight: CGFloat = 0
    static let commandCap: CGFloat = 96

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            commandBlock
            if let cwd = content.cwd { cwdLine(cwd) }
            footer
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.panel.color)
        .background(t.accentBg.color)
        .overlay(Rectangle().stroke(t.accentLine.color, lineWidth: Metrics.hairline))
        .transition(reduceMotion ? .identity : .opacity)
        .accessibilityElement(children: .contain).accessibilityLabel("Approval bar").accessibilityIdentifier("approvalBar")
        .onAppear { AccessibilityNotification.Announcement(content.announcement(sessionTitle: sessionTitle)).post() }
    }

    private var header: some View {
        HStack {
            Text(content.title).font(Fonts.uiMedium).foregroundStyle(t.text.color)
            Spacer(minLength: 8)
            if let p = content.approvable { Text(ApprovalBarContent.countdown(expiresAt: p.expiresAt, now: now)).font(Fonts.uiSmall).foregroundStyle(t.secondary.color) }
        }
    }

    @ViewBuilder private var commandBlock: some View {
        if let raw = content.rawCommand {
            let d = CommandDisplay.sanitize(raw, flavour: content.approvable == nil ? .review : .approve)
            VStack(alignment: .leading, spacing: 4) {
                if staticRender { commandText(d.text) }   // ponytail: static render shows the full text; the 96 pt cap is only exercised live
                else {   // never truncated: grows to content, then scrolls (about 5 lines visible)
                    ScrollView { commandText(d.text).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { commandHeight = $0 } }
                        .scrollIndicators(.visible).frame(maxHeight: Self.commandCap).fixedSize(horizontal: false, vertical: true)
                    if commandHeight > Self.commandCap { Text(d.lineCount > 1 ? "\(d.lineCount) lines — scroll to read all" : "Scroll to read all")
                        .font(Fonts.uiSmall).foregroundStyle(t.secondary.color) }
                }
                if d.clippedScalars > 0 { Text("… \(d.clippedScalars) more characters not shown").font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
                if d.nonASCIICount > 0 { Text("Contains \(d.nonASCIICount) non-ASCII characters. Check them carefully.").font(Fonts.uiSmall).foregroundStyle(t.secondary.color) }
            }
        } else {
            Text("Claude is asking for permission.").font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
        }
    }
    private func commandText(_ s: String) -> some View {
        Text(s).font(Fonts.mono(12)).foregroundStyle(t.text.color).textSelection(.disabled)   // a click must not take first responder from the terminal
            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.terminal.color))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.border.color, lineWidth: Metrics.hairline))   // light: terminal == panel
            .accessibilityLabel("Command").accessibilityValue(s)   // the sanitised text, never raw hidden characters
            .accessibilityIdentifier("approvalCommand")
    }
    static func cwdText(_ cwd: String) -> String { CommandDisplay.sanitizeCwd(cwd) }
    private func cwdLine(_ cwd: String) -> some View {
        Text("in " + Self.cwdText(cwd)).font(Fonts.monoSmall).foregroundStyle(t.muted.color)
            .lineLimit(1).truncationMode(.middle).help(Self.cwdText(cwd)).accessibilityLabel("Working folder \(Self.cwdText(cwd))")
    }

    @ViewBuilder private var footer: some View {
        if let p = content.approvable {
            let ready = ApprovalCenter.controlState(p, now: now) == .ready
            HStack(spacing: 8) {
                Button("Review", action: actions.review).buttonStyle(SheetButtonStyle()).focusable(false)
                    .accessibilityLabel("Review in terminal. Claude's own prompt decides; Wheelhouse never denies").accessibilityIdentifier("reviewButton")
                Button { actions.approve(p) } label: { HStack(spacing: 6) { Text("Approve"); if actions.showsShortcut { Text("⌥⌘↩").font(Fonts.icon(11)) } } }
                    .buttonStyle(SheetButtonStyle(primary: true)).focusable(false).disabled(!ready)
                    .accessibilityLabel(actions.showsShortcut ? "Approve command, allowlisted. Shortcut option command return" : "Approve command, allowlisted").accessibilityIdentifier("approveButton")
                Spacer(minLength: 0)
            }
            Text("Review hands this to Claude's own prompt. Wheelhouse never denies.").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
        } else {
            HStack(spacing: 8) {
                Button("Review", action: actions.review).buttonStyle(SheetButtonStyle()).focusable(false)
                    .accessibilityLabel("Review in terminal").accessibilityIdentifier("reviewButton")
                Button { menuOpen = true } label: { Image(systemName: "ellipsis").font(Fonts.icon(13)).foregroundStyle(t.secondary.color).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).focusable(false).help("More: always allow, approval rules").accessibilityLabel("More actions")
                    .popover(isPresented: $menuOpen, arrowEdge: .bottom) { overflow }
                Spacer(minLength: 0)
            }
        }
    }
    private var overflow: some View {
        VStack(alignment: .leading, spacing: 2) {
            if content.canAlwaysAllow { overflowItem("Always allow this exact command…") { actions.alwaysAllow() } }
            overflowItem("Approval rules…") { actions.rules() }
        }.padding(6)
    }
    private func overflowItem(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button { menuOpen = false; run() } label: { Text(title).font(Fonts.ui).foregroundStyle(t.text.color).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain)
    }
}
