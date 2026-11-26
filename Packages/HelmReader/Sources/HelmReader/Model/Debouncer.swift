import Foundation

/// Per-path trailing-quiet + max-wait debounce with an injected clock (contract 4.5). Pure value type.
/// Usage: `note(path, at:)` on each change; ask `fireTime(for:)` when to reload; `fired(path)` after reloading.
public struct Debouncer: Sendable {
    public let quiet: TimeInterval, maxWait: TimeInterval
    private var first: [String: Date] = [:], last: [String: Date] = [:]
    public init(quiet: TimeInterval = 0.08, maxWait: TimeInterval = 0.2) { self.quiet = quiet; self.maxWait = maxWait }
    public mutating func note(_ path: String, at now: Date) { if first[path] == nil { first[path] = now }; last[path] = now }
    /// `quiet` after the last change, but never later than `maxWait` after the first unfired change (a stream still updates).
    public func fireTime(for path: String) -> Date? {
        guard let l = last[path], let f = first[path] else { return nil }
        return min(l.addingTimeInterval(quiet), f.addingTimeInterval(maxWait))
    }
    public mutating func fired(_ path: String) { first[path] = nil; last[path] = nil }
}
