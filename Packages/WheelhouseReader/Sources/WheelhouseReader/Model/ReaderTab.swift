import Foundation
import WheelhouseCore

public enum TabSource: Equatable, Sendable { case file(path: String) }   // SEAM: a future extension host adds `.virtual(id)`

public enum ReaderViewMode: String, Codable, Sendable { case content, source, diff }
public enum TabFailure: Equatable, Sendable { case tooLarge, binary, unreadable, notUTF8, diffUnavailable }
public enum TabLoad: Equatable, Sendable { case loading, ready, deleted, failed(TabFailure) }
public enum Freshness: Equatable, Sendable { case settled, editing(since: Date) }

/// Tabs hold NO file content; only the active tab's content is in memory.
public struct ReaderTab: Identifiable, Equatable, Sendable {
    public var id: String
    public var source: TabSource
    public var kind: ContentKind
    public var mode: ReaderViewMode = .content
    public var load: TabLoad = .loading
    public var freshness: Freshness = .settled
    public var scrollY: Double = 0, scrollFraction: Double = 0
    public var pendingLine: Int?
    public var hasDiff: DiffAvailability = .unknown
    public var openedAt: Date
    public var updatedAt: Date?

    public init(id: String, source: TabSource, kind: ContentKind, openedAt: Date) {
        self.id = id; self.source = source; self.kind = kind; self.openedAt = openedAt
    }
    public var path: String { switch source { case .file(let p): p } }

    /// markdown/html: [content, source, diff?]  code: [content, diff?]  others: [content].
    public static func availableModes(kind: ContentKind, hasDiff: Bool) -> [ReaderViewMode] {
        switch kind {
        case .markdown, .html: [.content, .source] + (hasDiff ? [.diff] : [])
        case .code: [.content] + (hasDiff ? [.diff] : [])
        case .image, .binary, .tooLarge: [.content]
        }
    }
}

public struct OutlineItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var level: Int
    public var title: String
    public init(id: String, level: Int, title: String) { self.id = id; self.level = level; self.title = title }
}
