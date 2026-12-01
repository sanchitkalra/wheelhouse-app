import Foundation
import CryptoKit
import GhosttyKit

// M6 contract 2.1. Decoding of ghostty_action_open_url_s / mouse_over_link_s. Ghostty's own detection is the only detection.

public enum TerminalLinkKind: Sendable { case text, html, osc8, unknown }   // ghostty_action_open_url_kind_e

public struct TerminalLink: Equatable, Sendable {
    public var raw: String
    public var kind: TerminalLinkKind
    public init(raw: String, kind: TerminalLinkKind) { self.raw = raw; self.kind = kind }
}

@MainActor public protocol TerminalLinkHandling: AnyObject {
    /// cmd-click activation (GHOSTTY_ACTION_OPEN_URL). `terminalID` is the id used with TerminalHost.surface(for:).
    func terminalDidActivateLink(_ link: TerminalLink, in terminalID: String)
    /// MOUSE_OVER_LINK. nil = pointer left the link.
    func terminalHoverLinkChanged(_ raw: String?, in terminalID: String)
}

public extension TerminalLinkHandling {
    func terminalHoverLinkChanged(_ raw: String?, in terminalID: String) {}
}

enum TerminalLinkDecode {
    static let maxBytes = 4096
    /// Len-delimited copy (the buffer is not NUL-terminated); invalid UTF-8 is replaced; > 4096 bytes or empty = nil.
    static func string(_ bytes: UnsafeRawBufferPointer) -> String? {
        guard !bytes.isEmpty, bytes.count <= maxBytes else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
    static func string(url: UnsafePointer<CChar>?, len: Int) -> String? {
        guard let url, len > 0 else { return nil }
        return string(UnsafeRawBufferPointer(start: url, count: len))
    }
    static func kind(_ k: ghostty_action_open_url_kind_e) -> TerminalLinkKind {
        switch k {
        case GHOSTTY_ACTION_OPEN_URL_KIND_TEXT: return .text
        case GHOSTTY_ACTION_OPEN_URL_KIND_HTML: return .html
        case GHOSTTY_ACTION_OPEN_URL_KIND_OSC8: return .osc8
        default: return .unknown
        }
    }
}

extension TerminalSurfaceView {
    /// Called on Ghostty's callback; bytes are copied here, only then do we hop to main. True = consumed (Ghostty opens nothing itself).
    func receiveOpenURL(_ a: ghostty_action_open_url_s) -> Bool {
        guard onOpenLink != nil, linkHandlerIsLive?() ?? true else { return false }
        guard let raw = TerminalLinkDecode.string(url: a.url, len: Int(a.len)) else { return true }   // empty / too long: dropped
        let link = TerminalLink(raw: raw, kind: TerminalLinkDecode.kind(a.kind))
        LinkLog.write("open", kind: link.kind, raw: raw)
        DispatchQueue.main.async { [weak self] in self?.onOpenLink?(link) }
        return true
    }

    func receiveHover(_ a: ghostty_action_mouse_over_link_s) {
        let raw = TerminalLinkDecode.string(url: a.url, len: Int(a.len))   // nil = pointer left the link
        LinkLog.write("hover", kind: nil, raw: raw)
        DispatchQueue.main.async { [weak self] in self?.onHoverLink?(raw) }
    }
}

/// DEBUG-only harness: `WHEELHOUSE_LINK_LOG=<file>` appends one JSON line per hover/open with the SHA-256 prefix and length of what Ghostty
/// reported, never the text itself. Absent in release builds.
enum LinkLog {
    static func write(_ t: String, kind: TerminalLinkKind?, raw: String?) {
        #if DEBUG
        guard let file = ProcessInfo.processInfo.environment["WHEELHOUSE_LINK_LOG"], !file.isEmpty else { return }
        let hash = raw.map { SHA256.hash(data: Data($0.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() } ?? ""
        let line = "{\"t\":\"\(t)\",\"kind\":\"\(kind.map { "\($0)" } ?? "")\",\"sha\":\"\(hash)\",\"len\":\(raw?.utf8.count ?? 0)}\n"
        guard let data = line.data(using: .utf8) else { return }
        if let h = FileHandle(forWritingAtPath: file) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: data) }
        else { try? data.write(to: URL(fileURLWithPath: file)) }
        #endif
    }
}
