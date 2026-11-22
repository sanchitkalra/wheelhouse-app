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
        VStack(spacing: 0) {
            TitleBarView(model: model)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    if model.layout.sidebarCollapsed {
                        RailView(model: model)
                        Rectangle().fill(t.border.color).frame(width: Metrics.hairline)
                    } else {
                        SidebarView(model: model, scrolls: !fixtureContent).frame(width: model.layout.sidebarWidth)
                        PaneDivider(width: $model.layout.sidebarWidth, range: ShellLayout.sidebarRange, grows: 1, label: "Sidebar width")
                    }
                    CenterView(model: model, fixtureContent: fixtureContent).frame(minWidth: 320, maxWidth: .infinity)
                    if model.readerVisible {
                        if model.readerFocused { Rectangle().fill(t.border.color).frame(width: Metrics.hairline) }
                        else { PaneDivider(width: $model.layout.readerWidth, range: ShellLayout.readerRange, grows: -1, label: "Reader width") }
                        ReaderView(model: model, fixtureContent: fixtureContent)
                            .frame(width: model.readerFocused ? geo.size.width * 0.5 : model.layout.readerWidth)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: Metrics.motion),
                           value: [model.layout.sidebarCollapsed, model.readerVisible, model.readerFocused, model.layout.dockOpen])
            }
            StatusBarView(model.statusInfo)
        }
        .background(t.chrome.color)
    }
}

extension ShellModel {
    /// Static placeholder status (live data arrives with sessions); repo follows the selection.
    var statusInfo: StatusBarInfo {
        StatusBarInfo(repo: selectedProject?.repo.name, branch: "kyc-retry-backoff", ahead: 2, agent: .claude, model: "opus",
                      sessionTitle: "Implement retry", state: .waiting, stateText: "permission", tokens: "48.2k tokens", cost: "$0.61")
    }
}
