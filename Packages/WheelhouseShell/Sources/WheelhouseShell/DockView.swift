import SwiftUI
import WheelhouseUI

struct DockTab: Identifiable, Equatable { var id: String, title: String }

/// Shell tabs of the terminal dock (pure; shells are created lazily by the caller).
struct DockState: Equatable {
    private(set) var tabs: [DockTab] = []
    var selected: String?
    private(set) var closedTitles: [String] = []   // ⇧⌘T brings these back (a fresh shell with the same name)
    private var counter = 0   // ids never repeat after closes
    init(tabs: [DockTab] = []) { self.tabs = tabs; selected = tabs.first?.id }
    @discardableResult mutating func add(title: String = "zsh") -> DockTab {
        counter += 1
        let t = DockTab(id: "shell-\(counter)", title: title)
        tabs.append(t); selected = t.id
        return t
    }
    @discardableResult mutating func reopen() -> DockTab { add(title: closedTitles.popLast() ?? "zsh") }
    mutating func close(_ id: String) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        closedTitles.append(tabs[i].title)
        tabs.remove(at: i)
        if selected == id { selected = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id }
    }
}

/// Dock header: 28px shell tabs, `+`, scoped path and ⌘J hint. Collapsed = the same 28px bar, click to open.
struct DockHeader: View {
    @Environment(\.wheelhouseTheme) private var t
    @Binding var dock: DockState
    let open: Bool, path: String?, onToggle: () -> Void, onNewShell: () -> Void, onCloseShell: (String) -> Void
    static let height: CGFloat = 28
    var body: some View {
        HStack(spacing: 0) {
            if open {
                ForEach(dock.tabs) { tab in
                    let on = dock.selected == tab.id
                    Button { dock.selected = tab.id } label: {
                        HStack(spacing: 6) {
                            if on { Image(systemName: "terminal").font(Fonts.icon(11)) }
                            Text(tab.title).font(Fonts.ui)
                        }
                        .foregroundStyle((on ? t.text : t.muted).color).padding(.leading, 12).padding(.trailing, 28).frame(height: Self.height)
                        .background(on ? t.terminal.color : .clear)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Shell \(tab.title)").accessibilityAddTraits(on ? .isSelected : [])
                    .overlay(alignment: .trailing) { CloseButton(label: "Close shell \(tab.title)") { onCloseShell(tab.id) }.padding(.trailing, 6) }
                }
                Button(action: onNewShell) {
                    Image(systemName: "plus").font(Fonts.icon(11)).foregroundStyle(t.muted.color).frame(width: 28, height: Self.height)
                }
                .buttonStyle(.plain).help("New shell").accessibilityLabel("New shell")
            } else {
                Image(systemName: "terminal").font(Fonts.icon(11)).foregroundStyle(t.muted.color).padding(.horizontal, 12)
                Text("Terminal").font(Fonts.ui).foregroundStyle(t.secondary.color)
                if let path { Text(path).font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.head) }
            }
            Spacer(minLength: 0)
            if open, let path { Text(path).font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.head).padding(.trailing, 8) }
            Button(action: onToggle) { KeyHint("⌘J").padding(.trailing, 12) }
                .buttonStyle(.plain).help("Toggle terminal dock  ⌘J").accessibilityLabel(open ? "Close terminal dock" : "Open terminal dock")
        }
        .frame(height: Self.height).background(t.chrome.color)
    }
}

/// Terminal dock: header + the selected shell's terminal (hosted via `actions.dockTerminal`).
struct DockView: View {
    @Environment(\.wheelhouseTheme) private var t
    @Binding var dock: DockState
    let open: Bool, path: String?, fixtureContent: Bool, actions: CenterActions, onToggle: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            DockHeader(dock: $dock, open: open, path: path, onToggle: onToggle, onNewShell: actions.onNewShell,
                       onCloseShell: { id in dock.close(id); actions.onCloseShell(id); if dock.selected == nil { actions.onDockEmpty() } })
            if open {
                Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
                Group {
                    if fixtureContent { DockFixture() }
                    else if let id = dock.selected { actions.dockTerminal(id, path) }
                    else { PanePlaceholder(text: "No shell", onResume: nil) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(t.terminal.color)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
    }
}

struct DockFixture: View {
    @Environment(\.wheelhouseTheme) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("payments-service kyc-retry-backoff $ git status -sb\n## kyc-retry-backoff...origin/kyc-retry-backoff [ahead 2]\n M payments/src/main/java/com/example/payments/kyc/BioKycCallbackHandler.java\n?? payments/src/main/java/com/example/payments/kyc/KycRetryScheduler.java\n?? payments/src/main/resources/db/migration/V87__kyc_callback_attempts.sql\npayments-service kyc-retry-backoff $ docker compose ps postgres\nNAME          STATUS        PORTS\npg-payments   Up 3 hours    0.0.0.0:5433->5432/tcp\npayments-service kyc-retry-backoff $ ▌")
        }
        .font(Fonts.mono).foregroundStyle(t.text.color).lineSpacing(2).padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.bottom, 4).clipped()
    }
}
