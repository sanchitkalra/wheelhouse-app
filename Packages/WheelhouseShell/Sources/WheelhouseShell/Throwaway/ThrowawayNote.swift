import Foundation
import WheelhouseCore

/// Pure model of the main-checkout chip (docs/contracts/mt.md section 4). Never blocks anything.
public struct ThrowawayNote: Equatable, Sendable {
    public var location: String        // "Runs in your main checkout: ~/code/payments-service"
    public var branch: String          // "On main" | "Detached HEAD" | "" when status unknown
    public var dirty: Bool
    public var warningText: String?    // "Uncommitted changes" (nil when clean)
    public var accessibilityLabel: String
    public init(path: String, status: WorktreeStatus?) {
        let shown = ProjectFormat.tilde(path)
        location = "Runs in your main checkout: \(shown)"
        let known = status?.health == .ok
        if known, let b = status?.branch, !b.isEmpty { branch = "On \(b)" } else { branch = known ? "Detached HEAD" : "" }
        dirty = known && status?.isDirty == true
        warningText = dirty ? "Uncommitted changes" : nil
        var parts = ["Runs in your main checkout \(shown)"]
        if !branch.isEmpty { parts.append(branch) }
        if dirty { parts.append("Warning: uncommitted changes") }
        if status != nil { parts.append("This session will work in it") }
        accessibilityLabel = parts.joined(separator: ". ") + "."
    }
}
