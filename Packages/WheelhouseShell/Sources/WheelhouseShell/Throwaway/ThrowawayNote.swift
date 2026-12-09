import Foundation
import WheelhouseCore

/// Pure model of the main-checkout chip (docs/contracts/mt.md section 4). TODO(C): implement.
public struct ThrowawayNote: Equatable, Sendable {
    public var location: String
    public var branch: String
    public var dirty: Bool
    public var warningText: String?
    public var accessibilityLabel: String
    public init(path: String, status: WorktreeStatus?) {
        location = path; branch = ""; dirty = false; warningText = nil; accessibilityLabel = path   // TODO(C)
    }
}
