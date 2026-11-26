import Foundation

public typealias AssetToken = String

/// No `.agent` case on purpose: R3 is a type-level property.
public enum OpenOrigin: Sendable, CaseIterable { case terminalLink, readerLink, userAction }

/// The only registry the web layer consults (contract 3.3). Lock-guarded.
public final class FileGrants: @unchecked Sendable {
    private let lock = NSLock()
    private var byPath: [String: AssetToken] = [:], byToken: [AssetToken: String] = [:]
    public init() {}

    /// Idempotent per path. Token = random 128-bit hex.
    public func grant(canonicalPath: String) -> AssetToken {
        lock.lock(); defer { lock.unlock() }
        if let t = byPath[canonicalPath] { return t }
        let t = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        byPath[canonicalPath] = t; byToken[t] = canonicalPath
        return t
    }
    public func path(for token: AssetToken) -> String? { lock.lock(); defer { lock.unlock() }; return byToken[token] }
    public func revoke(canonicalPath: String) {
        lock.lock(); defer { lock.unlock() }
        if let t = byPath.removeValue(forKey: canonicalPath) { byToken[t] = nil }
    }
    public func isGranted(_ canonicalPath: String) -> Bool { lock.lock(); defer { lock.unlock() }; return byPath[canonicalPath] != nil }
}
