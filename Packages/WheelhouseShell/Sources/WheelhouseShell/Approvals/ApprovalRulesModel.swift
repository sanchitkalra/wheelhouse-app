import Foundation
import WheelhouseCore

/// Rules list state for the sheet. Store access is injected so it is unit-testable without a database.
@MainActor @Observable
public final class ApprovalRulesModel {
    public private(set) var rules: [ApprovalRule] = []
    public var selectedID: String?
    public private(set) var error: String?
    private let load: () throws -> [ApprovalRule], remove: (String) throws -> Void
    private let now: () -> Int

    public init(load: @escaping () throws -> [ApprovalRule], remove: @escaping (String) throws -> Void, now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) }) {
        self.load = load; self.remove = remove; self.now = now
        reload()
    }
    public convenience init(store: WheelhouseStore?) {
        self.init(load: { try store?.approvalRules() ?? [] }, remove: { try store?.removeApprovalRule(id: $0) })
    }
    public var isEmpty: Bool { rules.isEmpty }

    public func reload() {
        do { rules = try load(); error = nil } catch { rules = []; self.error = "Could not read approval rules." }
        if let s = selectedID, !rules.contains(where: { $0.id == s }) { selectedID = nil }
    }
    /// Immediate (it only makes Wheelhouse safer); wheelhoused reads the table on its next request. An approval already pending is not cancelled.
    public func revoke(id: String) {
        let next = neighbour(of: id)
        var failed = false
        do { try remove(id) } catch { failed = true }
        reload()
        if failed { self.error = "Could not revoke the rule." }   // after reload(): reload clears the error
        if selectedID == nil || selectedID == id { selectedID = next }
    }
    public func revokeSelected() { if let id = selectedID { revoke(id: id) } }
    public func move(_ delta: Int) {
        guard !rules.isEmpty else { return }
        let i = selectedID.flatMap { id in rules.firstIndex { $0.id == id } } ?? (delta > 0 ? -1 : rules.count)
        selectedID = rules[min(max(i + delta, 0), rules.count - 1)].id
    }
    private func neighbour(of id: String) -> String? {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return nil }
        return rules.indices.contains(i + 1) ? rules[i + 1].id : (i > 0 ? rules[i - 1].id : nil)
    }

    /// `Added Nov 20 · last used 2h ago · used 3 times` / `Added Nov 20 · never used`
    public func meta(_ r: ApprovalRule) -> String {
        let added = "Added " + Self.dayFormatter.string(from: Date(timeIntervalSince1970: Double(r.createdAt)))
        guard let used = r.lastUsedAt, r.useCount > 0 else { return added + " · never used" }
        return added + " · last used \(Self.ago(since: used, now: now())) · used \(r.useCount) time\(r.useCount == 1 ? "" : "s")"
    }
    static func ago(since: Int, now: Int) -> String {
        let d = max(0, now - since)
        switch d { case ..<60: return "just now"; case ..<3600: return "\(d / 60)m ago"; case ..<86400: return "\(d / 3600)h ago"; default: return "\(d / 86400)d ago" }
    }
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MMM d"; return f
    }()
}
