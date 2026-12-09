import SwiftUI
import AppKit
import Observation
import WheelhouseCore

/// Request to create an allowlist rule; only ever built from a live permission request (I7).
public struct AlwaysAllowRequest: Equatable, Identifiable, Sendable {
    public var sessionId: String, command: String   // raw, as matched
    public var failure: String?                     // set when validation or the store refused; the sheet shows it instead of the body
    public var id: String { sessionId }
    public var display: DisplayCommand { CommandDisplay.sanitize(command, flavour: .review) }
}

extension ShellModel {
    /// Any presented sheet/alert: app shortcuts are ignored while one is up.
    public var modalOpen: Bool { hooksSheetOpen || agentPickerOpen || newProjectSheet != nil || archiveConfirm != nil || rulesSheetOpen || alwaysAllow != nil || movePicker != nil }
    // ponytail: the Archive overlay is NOT a key context (⌘W closes it, ⌘K opens the bar over it); only the approve key treats it as covering (selectedPaneApproval).
    public var keyContext: KeyContext { commandBarOpen ? .commandBar : (modalOpen ? .sheet : ((readerHasFocus || readerIsFull) ? .reader : (dockHasFocus ? .dock : .terminal))) }

    var selectedPaneSessionID: String? { if case .session(let id) = center.selected { id } else { nil } }
    /// The focused pane's OWN pending approval; never another session's, never "the next one". nil unless its bar is actually on screen:
    /// no Archive overlay, command bar or sheet over it, and the session is running.
    public var selectedPaneApproval: PendingApproval? {
        guard !archiveViewOpen, !commandBarOpen, !modalOpen, let id = selectedPaneSessionID, manager?.running.contains(id) == true else { return nil }
        return approvals.pending(forSession: id)
    }

    /// Re-arms the approval clock whenever the thing the approve key would act on changes (pane selected, overlay closed, session changed):
    /// the key must never approve text the user has not had `armDelay` to see.
    func trackApprovalVisibility() {
        approvalTrackGen += 1
        let gen = approvalTrackGen
        let key = withObservationTracking { selectedPaneApproval.map { "\($0.sessionId)|\($0.id)" } } onChange: { [weak self] in
            Task { @MainActor in if let self, self.approvalTrackGen == gen { self.trackApprovalVisibility() } }
        }
        if key != approvalVisibleKey { approvalVisibleKey = key; if key != nil { approvals.rearm() } }
    }

    /// ⌥⌘↩. False = nothing was sent (no approval, still arming, expired).
    @discardableResult public func approveSelectedPane() -> Bool {
        guard let p = selectedPaneApproval else { return false }
        return approvals.approve(id: p.id)
    }
    public func reviewSelectedPane() {
        guard let p = selectedPaneApproval else { return }
        approvals.dismiss(id: p.id); focusSelectedTerminal()
    }
    /// Bar clicks act on the bar's own session, then give the terminal its focus back (the click sends no key).
    func approve(approvalID: String, session: String) {
        if !approvals.approve(id: approvalID) { NSSound.beep() }
        manager?.focus(sessionId: session)
    }
    func review(approvalID: String?, session: String) {
        if let approvalID { approvals.dismiss(id: approvalID) }
        manager?.focus(sessionId: session)
    }

    // MARK: Always allow
    func permissionRequest(for session: String) -> PermissionRequestInfo? { permissionRequests[session] }
    /// Full raw command of the selected session's waiting Bash request, if a rule could be created from it.
    var alwaysAllowCandidate: (session: String, command: String)? {
        guard let id = selectedPaneSessionID, needsYouRows.contains(where: { if case .permission = $0.kind { $0.id == id } else { false } }),
              let r = permissionRequests[id], r.tool == "Bash", let c = r.command else { return nil }
        return (id, c)
    }
    public var canAlwaysAllowSelected: Bool { alwaysAllowCandidate.map { ApprovalRules.validate(tool: "Bash", command: $0.command) == nil } ?? false }
    public func requestAlwaysAllow(session: String? = nil) {
        guard let id = session ?? selectedPaneSessionID, needsYouRows.contains(where: { if case .permission = $0.kind { $0.id == id } else { false } }),   // never for `Asked:` waits
              let r = permissionRequests[id], r.tool == "Bash", let c = r.command else { return }
        var req = AlwaysAllowRequest(sessionId: id, command: c)
        req.failure = ApprovalRules.validate(tool: "Bash", command: c)?.message
        alwaysAllow = req
    }
    public func confirmAlwaysAllow() {
        guard var req = alwaysAllow else { return }
        if let e = ApprovalRules.validate(tool: "Bash", command: req.command) { req.failure = e.message; alwaysAllow = req; return }
        guard let store else { req.failure = "Could not save the rule: the database is unavailable."; alwaysAllow = req; return }
        do { try store.addApprovalRule(command: req.command, id: UUID().uuidString, now: Int(Date().timeIntervalSince1970)); alwaysAllow = nil; focusSelectedTerminal() }
        catch { req.failure = "Could not save the rule: \(error.localizedDescription)"; alwaysAllow = req }
    }
    public func cancelAlwaysAllow() { alwaysAllow = nil; focusSelectedTerminal() }

    /// Called from `apply(_:)`: re-reads the full raw command of each waiting session's latest permission request.
    func refreshPermissionRequests() {
        guard let store else { return }
        var out: [String: PermissionRequestInfo] = [:]
        for item in snapshot.needsYou { if let r = (try? store.latestPermissionRequest(sessionId: item.id)) ?? nil { out[item.id] = r } }
        if out != permissionRequests { permissionRequests = out }
    }

    /// Centre callbacks plus the approval bar overlay for each pane.
    var centerActionsWithApprovals: CenterActions {
        var a = centerActions
        a.approvalBar = { [self] id in AnyView(ApprovalBar(model: self, sessionID: id)) }
        return a
    }
}
