import SwiftUI
import HelmUI

/// Static themed shell: title bar, sidebar/rail | center | reader, status bar.
public struct RootShell: View {
    @Environment(\.helmTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: ShellModel
    let fixtureContent: Bool   // static transcript/PLAN.md sample text (snapshots/previews only)
    public init(model: ShellModel, fixtureContent: Bool = false) { self.model = model; self.fixtureContent = fixtureContent }

    public var body: some View {
        content
            .onAppear { if !fixtureContent { model.applyTerminalTheme(t) } }
            .onChange(of: t) { _, new in if !fixtureContent { model.applyTerminalTheme(new) } }
    }

    private var content: some View {
        VStack(spacing: 0) {
            TitleBarView(model: model)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    if model.layout.sidebarCollapsed {
                        RailView(model: model)
                        Rectangle().fill(t.border.color).frame(width: Metrics.hairline)
                    } else {
                        SidebarView(model: model, scrolls: !fixtureContent).frame(width: model.layout.sidebarWidth)
                        PaneDivider(model: model, width: $model.layout.sidebarWidth, range: ShellLayout.sidebarRange, grows: 1, label: "Sidebar width")
                    }
                    CenterView(model: model, fixtureContent: fixtureContent, sessions: fixtureContent ? nil : model.paneSessions, actions: model.centerActions).frame(minWidth: 320, maxWidth: .infinity)
                    if model.readerVisible {
                        if model.readerFocused { Rectangle().fill(t.border.color).frame(width: Metrics.hairline) }
                        else { PaneDivider(model: model, width: $model.layout.readerWidth, range: ShellLayout.readerRange, grows: -1, label: "Reader width") }
                        ReaderView(model: model, fixtureContent: fixtureContent)
                            .frame(width: model.readerFocused ? geo.size.width * 0.5 : model.layout.readerWidth)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: Metrics.motion),
                           value: [model.layout.sidebarCollapsed, model.readerVisible, model.readerFocused, model.layout.dockOpen])
            }
            StatusBarView(model.statusInfo(fixture: fixtureContent))
        }
        .background(t.chrome.color)
        .sheet(isPresented: $model.hooksSheetOpen) { HooksSheet(manager: model.manager) { model.hooksSheetOpen = false } }
    }
}

extension ShellModel {
    /// Fixture (snapshots) shows the canvas sample; live shows only what the selected project really has.
    func statusInfo(fixture: Bool) -> StatusBarInfo {
        let p = selectedProject
        guard fixture else {   // repo · branch · agent · session·state (model/tokens/cost: no source yet)
            var info = StatusBarInfo(repo: p?.repo.name, branch: p?.row.project.branch)
            if case .session(let id) = center.selected, let s = manager?.sessions[id] {
                info.agent = s.agent; info.sessionTitle = s.title; info.state = s.state; info.stateText = s.state.rawValue
            }
            return info
        }
        return StatusBarInfo(repo: p?.repo.name, branch: "kyc-retry-backoff", ahead: 2, agent: .claude, model: "opus",
                      sessionTitle: "Implement retry", state: .waiting, stateText: "permission", tokens: "48.2k tokens", cost: "$0.61")
    }
}
