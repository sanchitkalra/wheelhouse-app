import Foundation

/// SF Symbol names, labels and help text for the reader header (M6 contract 7.1). Exactly one of expand/collapse is shown.
public enum ReaderGlyph: CaseIterable, Sendable {
    case expand, collapse

    public var symbol: String {
        switch self {
        case .expand: "arrow.up.left.and.arrow.down.right"
        case .collapse: "arrow.down.right.and.arrow.up.left"
        }
    }
    public var label: String {
        switch self {
        case .expand: "Expand reader to full window"
        case .collapse: "Return reader to side panel"
        }
    }
    public var help: String {
        switch self {
        case .expand: "Expand reader  ⇧⌘↩ cycles size"
        case .collapse: "Return reader to side panel"
        }
    }
    /// Expand when the reader is not full, collapse when it is.
    public static func shown(isFull: Bool) -> ReaderGlyph { isFull ? .collapse : .expand }
}
