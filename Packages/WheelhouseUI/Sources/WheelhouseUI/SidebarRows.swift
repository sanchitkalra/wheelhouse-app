import SwiftUI
import WheelhouseCore

/// 26px fixed-height project row: name, ONE glyph, count only if 2+ need you, relative time.
public struct ProjectRowView: View {
    @Environment(\.wheelhouseTheme) private var t
    let row: SidebarSnapshot.ProjectRow, isSelected: Bool, now: Int, action: () -> Void, onArchive: (() -> Void)?, onNewThrowaway: (() -> Void)?
    public init(_ row: SidebarSnapshot.ProjectRow, isSelected: Bool = false, now: Int, onArchive: (() -> Void)? = nil, onNewThrowaway: (() -> Void)? = nil, action: @escaping () -> Void = {}) {
        self.row = row; self.isSelected = isSelected; self.now = now; self.action = action; self.onArchive = onArchive; self.onNewThrowaway = onNewThrowaway
    }
    private var isThrowaway: Bool { row.project.isThrowaway }   // id-based only (never the name)
    /// The throwaway is never archivable: no callback, no menu item, no accessibility action.
    private var archive: (() -> Void)? { isThrowaway ? nil : onArchive }
    nonisolated public static func showsCount(_ needsCount: Int) -> Bool { needsCount >= 2 }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isThrowaway { Image(systemName: ThrowawayGlyph.row.symbol).font(Fonts.icon(10)).foregroundStyle(t.muted.color).help(ThrowawayGlyph.row.help) }
                Text(row.project.name).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                StateGlyph(row.state)
                if Self.showsCount(row.needsCount) {
                    Text("\(row.needsCount)").font(Fonts.uiSmall).foregroundStyle(t.accentFg.color)
                }
                Text(RelativeAge.string(since: row.project.lastActiveAt, now: now))
                    .font(Fonts.uiSmall).foregroundStyle(t.muted.color).frame(minWidth: 26, alignment: .trailing)
            }
            .padding(.leading, 26).padding(.trailing, 8).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle(selected: isSelected))
        .contextMenu {
            if let onNewThrowaway { Button("New Throwaway Session", action: onNewThrowaway) }
            if let archive { Button("Archive project", action: archive) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(isThrowaway ? ThrowawayGlyph.row.label : row.project.name), \(row.state.spokenLabel)" + (Self.showsCount(row.needsCount) ? ", \(row.needsCount) waiting" : "") + ", \(RelativeAge.string(since: row.project.lastActiveAt, now: now))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Archive project") { archive?() }
    }
}

public struct RepoHeaderView: View {
    @Environment(\.wheelhouseTheme) private var t
    let name: String, liveCount: Int
    let onNewThrowaway: (() -> Void)?
    @Binding var isExpanded: Bool
    public init(name: String, liveCount: Int, onNewThrowaway: (() -> Void)? = nil, isExpanded: Binding<Bool>) {
        self.name = name; self.liveCount = liveCount; self.onNewThrowaway = onNewThrowaway; self._isExpanded = isExpanded
    }
    public var body: some View {
        Button { isExpanded.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(Fonts.icon(8, weight: .semibold)).foregroundStyle(t.muted.color)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0)).frame(width: 10)
                Text(name).font(Fonts.uiMedium).foregroundStyle(t.secondary.color).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(liveCount) live").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            }
            .padding(.horizontal, 6).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle())
        .contextMenu { if let onNewThrowaway { Button("New Throwaway Session", action: onNewThrowaway) } }
        .accessibilityLabel("\(name), \(liveCount) live")
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
    }
}

public struct ArchiveRow: View {
    @Environment(\.wheelhouseTheme) private var t
    let count: Int, action: () -> Void
    public init(count: Int, action: @escaping () -> Void = {}) { self.count = count; self.action = action }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(Fonts.icon(10)).foregroundStyle(t.muted.color)
                Text("Archive · \(count)").font(Fonts.ui).foregroundStyle(t.muted.color)
                Spacer()
            }
            .padding(.leading, 26).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle())
        .help("Browse archived projects").accessibilityLabel("Archive, \(count) projects")
    }
}

/// "Add todo", "New project ⌘N", "Manager" style footer/list action.
public struct ActionRow: View {
    @Environment(\.wheelhouseTheme) private var t
    let title: String, systemImage: String, hint: String?, action: () -> Void
    public init(_ title: String, systemImage: String, hint: String? = nil, action: @escaping () -> Void = {}) {
        self.title = title; self.systemImage = systemImage; self.hint = hint; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(Fonts.icon(11)).foregroundStyle(t.muted.color)
                Text(title).font(Fonts.ui).foregroundStyle(t.secondary.color)
                if let hint { KeyHint(hint) }
            }
            .padding(.horizontal, 8).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(title)
    }
}

public struct EmptyState: View {
    @Environment(\.wheelhouseTheme) private var t
    let title: String, message: String, systemImage: String
    public init(title: String, message: String, systemImage: String = "tray") { self.title = title; self.message = message; self.systemImage = systemImage }
    public var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage).font(Fonts.icon(18)).foregroundStyle(t.muted.color)
            Text(title).font(Fonts.uiMedium).foregroundStyle(t.secondary.color)
            Text(message).font(Fonts.uiSmall).foregroundStyle(t.muted.color).multilineTextAlignment(.center)
        }
        .padding(16).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
