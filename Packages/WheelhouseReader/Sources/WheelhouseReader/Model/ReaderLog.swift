import Foundation
import CryptoKit
import OSLog

/// R10: records tab id, kind, byte count, durations and a SHA-256 prefix of the path. Never text, diffs or the path itself.
public struct ReaderLog: Sendable {
    private let sink: (@Sendable (String) -> Void)?
    private static let logger = Logger(subsystem: "app.wheelhouse", category: "reader")
    /// `sink` receives every line (tests capture it); lines also go to os_log.
    public init(sink: (@Sendable (String) -> Void)? = nil) { self.sink = sink }

    public static func pathHash(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
    /// TODO(owner C): call sites.
    public func event(_ name: String, tabID: String, kind: String? = nil, bytes: Int? = nil, ms: Double? = nil, path: String? = nil) {
        var parts = ["reader.\(name)", "tab=\(tabID)"]
        if let kind { parts.append("kind=\(kind)") }
        if let bytes { parts.append("bytes=\(bytes)") }
        if let ms { parts.append(String(format: "ms=%.1f", ms)) }
        if let path { parts.append("path#=\(Self.pathHash(path))") }
        let line = parts.joined(separator: " ")
        Self.logger.debug("\(line, privacy: .public)")
        sink?(line)
    }
}
