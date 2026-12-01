import Foundation
import WheelhouseCore
import WheelhouseReader

/// Pure view data for the reader chrome (no SwiftUI), so every state has a plain unit test.
struct ReaderTabItem: Identifiable, Equatable {
    var id: String, title: String, icon: String
    var editing: Bool, deleted: Bool, active: Bool
    /// "PLAN.md, editing": state is spoken, never colour alone.
    var label: String { title + (editing ? ", editing" : "") + (deleted ? ", deleted" : "") }

    static func items(_ tabs: [ReaderTab], activeID: String?) -> [ReaderTabItem] {
        tabs.map { t in
            var editing = false
            if case .editing = t.freshness { editing = true }
            return ReaderTabItem(id: t.id, title: (t.path as NSString).lastPathComponent, icon: icon(t.kind), editing: editing && t.load != .deleted,
                                 deleted: t.load == .deleted, active: t.id == activeID)
        }
    }
    static func icon(_ k: ContentKind) -> String {
        switch k {
        case .markdown: "doc.text"
        case .html: "globe"
        case .image: "photo"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .binary, .tooLarge: "doc"
        }
    }
}

enum ReaderPathLine {
    /// Relative to the worktree when inside it, else `~`-abbreviated.
    static func displayPath(_ path: String, worktree: String?, home: String) -> String {
        if let w = worktree, path.hasPrefix(w + "/") { return String(path.dropFirst(w.count + 1)) }
        if path == home || path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
    static func age(since: Date, now: Date) -> String {
        let d = max(0, Int(now.timeIntervalSince(since)))
        switch d { case ..<60: return "\(d)s ago"; case ..<3600: return "\(d / 60)m ago"; case ..<86400: return "\(d / 3600)h ago"; default: return "\(d / 86400)d ago" }
    }
    /// `path · updated 4s ago`, `· editing` while editing, `· vs main` in diff mode.
    static func text(for tab: ReaderTab, worktree: String?, home: String, now: Date) -> String {
        var parts = [displayPath(tab.path, worktree: worktree, home: home)]
        if let u = tab.updatedAt { parts.append("updated " + age(since: u, now: now)) }
        if case .editing = tab.freshness, tab.load != .deleted { parts.append("editing") }
        if tab.mode == .diff, case .changes(let base) = tab.hasDiff { parts.append("vs \(base)") }
        return parts.joined(separator: " · ")
    }
}

/// What replaces the content when it cannot be drawn (m6 7.1). nil = draw the content.
enum ReaderNotice: Equatable {
    case cantPreview, tooLarge(bytes: Int), deleted, notUTF8, unreadable, diffUnavailable

    static func make(_ tab: ReaderTab) -> ReaderNotice? {
        switch tab.load {
        case .deleted: return .deleted
        case .failed(let f):
            switch f {
            case .binary: return .cantPreview
            case .tooLarge: if case .tooLarge(let b) = tab.kind { return .tooLarge(bytes: b) } else { return .tooLarge(bytes: 0) }
            case .notUTF8: return .notUTF8
            case .unreadable: return .unreadable
            case .diffUnavailable: return .diffUnavailable
            }
        case .loading, .ready: return nil
        }
    }
    var title: String {
        switch self {
        case .cantPreview: "Can't preview this file"
        case .tooLarge: "This file is too large to preview"
        case .deleted: "File deleted"
        case .notUTF8: "Can't preview this file"
        case .unreadable: "Can't read this file"
        case .diffUnavailable: "Can't show the diff"
        }
    }
    var message: String {
        switch self {
        case .cantPreview: "It isn't text or an image Wheelhouse can show."
        case .tooLarge(let b): "\(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)) is over the preview limit."
        case .deleted: "File deleted. It will reappear here if it comes back."
        case .notUTF8: "The file isn't valid UTF-8 text."
        case .unreadable: "Wheelhouse couldn't read it. It may have moved or lost its permissions."
        case .diffUnavailable: "Git couldn't compare this file. Switch back to the file."
        }
    }
    /// Deleted and diff failures have nothing to hand to another app.
    var offersExternalOpen: Bool { switch self { case .deleted, .diffUnavailable: false; default: true } }
}

/// The HTML notice bar (m6 6.4): exact copy.
enum HTMLNotice {
    static let text = "This page uses scripts or external files that Wheelhouse blocks, so it may look different."
}

/// Mode control titles: `Preview | Source` for markdown/HTML, `File | Diff` for code; Diff is added when the file has a diff.
enum ReaderModeLabels {
    static func title(_ mode: ReaderViewMode, kind: ContentKind) -> String {
        switch (mode, kind) {
        case (.content, .markdown), (.content, .html): "Preview"
        case (.content, _): "File"
        case (.source, _): "Source"
        case (.diff, _): "Diff"
        }
    }
    /// Modes shown: always the Diff segment for text kinds (disabled with a tooltip when there is nothing to compare).
    static func modes(for kind: ContentKind) -> [ReaderViewMode] { ReaderTab.availableModes(kind: kind, hasDiff: true) }
    static func diffHelp(_ a: DiffAvailability) -> String {
        switch a { case .unknown: "Checking for changes"; case .none: "No changes against main"; case .changes(let b): "Show changes against \(b)" }
    }
}
