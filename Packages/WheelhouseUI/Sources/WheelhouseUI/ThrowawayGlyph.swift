import Foundation

/// SF Symbol names, labels and help text for throwaway surfaces (docs/contracts/mt.md section 5).
public enum ThrowawayGlyph: CaseIterable, Sendable {
    case row, warning, move

    public var symbol: String {
        switch self {
        case .row: "bolt"
        case .warning: "exclamationmark.triangle"
        case .move: "arrow.right.square"
        }
    }
    public var label: String {
        switch self {
        case .row: "Throwaway"
        case .warning: "Warning"
        case .move: "Move to project"
        }
    }
    public var help: String { 
        switch self {
        case .row: "Throwaway session in the main checkout"
        case .warning: "Uncommitted changes in the main checkout"
        case .move: "Move to project…"
        }
    }
}
