import Foundation

/// Per-path trailing-quiet + max-wait debounce with an injected clock (contract 4.5). Pure value type.
/// Usage: `note(path, at:)` on each change; ask `fireTime(for:)` when to reload; `fired(path)` after reloading.
public struct Debouncer: Sendable {
    public let quiet: TimeInterval, maxWait: TimeInterval
    private var first: [String: Date] = [:], last: [String: Date] = [:]
    public init(quiet: TimeInterval = 0.08, maxWait: TimeInterval = 0.2) { self.quiet = quiet; self.maxWait = maxWait }
    /// TODO(owner C): the stub fires `quiet` after the last change only (no max-wait yet).
    public mutating func note(_ path: String, at now: Date) { if first[path] == nil { first[path] = now }; last[path] = now }
    public func fireTime(for path: String) -> Date? { last[path].map { $0.addingTimeInterval(quiet) } }
    public mutating func fired(_ path: String) { first[path] = nil; last[path] = nil }
}
