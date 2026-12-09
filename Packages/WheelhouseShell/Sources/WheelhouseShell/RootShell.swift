import SwiftUI
import WheelhouseCore
import WheelhouseUI
import WheelhouseReader

/// Static themed shell: title bar, sidebar/rail | center | reader, status bar.
public struct RootShell: View {
    @Environment(\.wheelhouseTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: ShellModel
    let fixtureContent: Bool   // static transcript/PLAN.md sample text (snapshots/previews only)
    public init(model: ShellModel, fixtureContent: Bool = false) { self.model = model; self.fixtureContent = fixtureContent }

    public var body: some View {
        content
            .onAppear { if !fixtureContent { model.applyTerminalTheme(t) } }
            .onChange(of: t) { _, new in if !fixtureContent { model.applyTerminalTheme(new) } }
    }

    private var archiveAlert: Binding<Bool> {
        Binding(get: { model.archiveConfirm != nil }, set: { if !$0 { model.archiveConfirm = nil } })
    }

    /// Sidebar | centre | an empty slot the width of the reader (the reader itself is the overlay in `content`).
    private func mainRow(reserved: CGFloat) -> some View {
        HStack(spacing: 0) {
            if model.layout.sidebarCollapsed {
                RailView(model: model).accessibilityIdentifier("rail")
                Rectangle().fill(t.border.color).frame(width: Metrics.hairline)
            } else {
                SidebarView(model: model, scrolls: !fixtureContent).frame(width: model.layout.sidebarWidth).accessibilityIdentifier("sidebar")
                PaneDivider(model: model, width: $model.layout.sidebarWidth, range: ShellLayout.sidebarRange, grows: 1, label: "Sidebar width")
            }
            CenterView(model: model, fixtureContent: fixtureContent, sessions: fixtureContent ? nil : model.paneSessions, actions: model.centerActionsWithApprovals).frame(minWidth: 320, maxWidth: .infinity)
                .overlay { if model.archiveViewOpen { ArchiveView(model: model).accessibilityAddTraits(.isModal) } }   // covers the tabs; CenterView (docks, terminals) stays alive underneath
            Color.clear.frame(width: reserved)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            TitleBarView(model: model)
            GeometryReader { geo in
                let sidebarW = model.layout.sidebarCollapsed ? Metrics.rail : model.layout.sidebarWidth
                let frames = ReaderGeometry.frames(window: geo.size.width, sidebar: sidebarW, preferredSide: model.layout.readerWidth,
                                                   size: model.readerSize, coveredFrom: model.readerCoveredFrom)
                // The reader is an overlay pinned to the trailing edge: in full it covers everything while the row beneath keeps the frames
                // of the previous non-full size (still mounted, so no terminal is resized or loses its PTY: R6).
                let reserved = frames.readerCoversCenter ? ReaderGeometry.frames(window: geo.size.width, sidebar: sidebarW, preferredSide: model.layout.readerWidth,
                                                                                 size: model.readerCoveredFrom, coveredFrom: .side).reader : frames.reader
                ZStack(alignment: .trailing) {
                    mainRow(reserved: reserved)
                        .opacity(frames.readerCoversCenter ? 0 : 1).allowsHitTesting(!frames.readerCoversCenter).accessibilityHidden(frames.readerCoversCenter)
                    if model.readerVisible {
                        HStack(spacing: 0) {
                            if model.readerSize == .side { PaneDivider(model: model, width: $model.layout.readerWidth, range: ShellLayout.readerRange, grows: -1, label: "Reader width") }
                            else if model.readerSize == .focus { Rectangle().fill(t.border.color).frame(width: Metrics.hairline) }
                            ReaderView(model: model, fixtureContent: fixtureContent)
                        }
                        .frame(width: frames.reader).frame(maxHeight: .infinity).accessibilityIdentifier("reader")
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: Metrics.motion),
                           value: [model.layout.sidebarCollapsed, model.readerSize != .hidden, model.readerSize == .focus, model.readerSize == .full, model.layout.dockOpen])
            }
            StatusBarView(model.statusInfo(fixture: fixtureContent))
        }
        .background(t.chrome.color)
        .sheet(isPresented: $model.hooksSheetOpen) { HooksSheet(manager: model.manager) { model.hooksSheetOpen = false } }
        .sheet(isPresented: $model.rulesSheetOpen, onDismiss: { model.focusSelectedTerminal() }) {
            ApprovalRulesSheetHost(store: model.store) { model.rulesSheetOpen = false }
        }
        .sheet(item: $model.alwaysAllow) { r in
            AlwaysAllowSheet(request: r, onCancel: { model.cancelAlwaysAllow() }, onConfirm: { model.confirmAlwaysAllow() })
        }
        .sheet(isPresented: $model.agentPickerOpen, onDismiss: { model.focusSelectedTerminal() }) {
            AgentPickerSheet(agents: model.pickerAgents, looking: model.agentsStillLooking, project: model.pickerProjectLabel,
                             throwawayNote: model.pickerThrowawayNote, firstPrompt: model.agentPickerPrompt,
                             onChoose: { model.chooseAgent($0, bypass: $1) }, onCancel: { model.agentPickerOpen = false })
        }
        .sheet(item: $model.movePicker) { r in
            MoveSessionSheet(model: MoveSessionModel(request: r, snapshot: model.snapshot),
                             onMove: { model.move(sessionID: r.id, toProject: $0); model.movePicker = nil }, onCancel: { model.movePicker = nil })
        }
        .sheet(item: $model.newProjectSheet) { m in
            NewProjectSheet(model: m, onCancel: { model.newProjectSheet = nil }, onCreated: { model.finishNewProject($0) })
        }
        .sheet(isPresented: archiveAlert) {
            if let c = model.archiveConfirm {
                ConfirmSheet(title: "Archive \(c.name)?", message: "\(c.openCount) open session\(c.openCount == 1 ? "" : "s") will be closed. The worktree stays on disk.",
                             confirmTitle: "Archive", destructive: false, onCancel: { model.archiveConfirm = nil },
                             onConfirm: { model.archiveShownProject(confirmed: true) })
            }
        }
        .onChange(of: scenePhase) { _, p in if p == .active && !fixtureContent { model.loadInspection() } }
    }
}

extension ShellModel {
    /// A throwaway has no stored branch: show the checkout's current one from inspection.
    var statusBarBranch: String? {
        guard let p = shownProject else { return nil }
        return p.project.isThrowaway ? inspection?.status.branch : p.project.branch
    }
    var pickerThrowawayRepo: Repo? {
        pickerThrowawayRepoID.flatMap { id in snapshot.groups.first { $0.repo.id == id }?.repo }
    }
    var pickerProjectLabel: String? { pickerThrowawayRepo?.name ?? selectedProject?.row.project.name }
    /// Chip for the picker: the loaded checkout status when it is for this repo, else location only.
    var pickerThrowawayNote: ThrowawayNote? {
        guard let repo = pickerThrowawayRepo else { return nil }
        let status = throwawayCheckout.flatMap { $0.repoID == repo.id ? $0.status : nil }
        return ThrowawayNote(path: repo.path, status: status)
    }
    /// Fixture (snapshots) shows the canvas sample; live shows only what the selected project really has.
    func statusInfo(fixture: Bool) -> StatusBarInfo {
        let p = shownProject
        guard fixture else {   // repo · branch · agent · session·state (model/tokens/cost: no source yet)
            var info = StatusBarInfo(repo: p?.repo.name, branch: statusBarBranch)
            if case .session(let id) = center.selected, let s = manager?.sessions[id] {
                info.agent = s.agent; info.sessionTitle = s.title; info.state = s.state; info.stateText = s.state.rawValue
            }
            return info
        }
        return StatusBarInfo(repo: p?.repo.name, branch: "kyc-retry-backoff", ahead: 2, agent: .claude, model: "opus",
                      sessionTitle: "Implement retry", state: .waiting, stateText: "permission", tokens: "48.2k tokens", cost: "$0.61")
    }
}
