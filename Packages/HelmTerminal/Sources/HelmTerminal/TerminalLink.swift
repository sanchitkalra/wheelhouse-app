import Foundation

// M6 contract 2.1. Decoding of ghostty_action_open_url_s / mouse_over_link_s lands here (owner A).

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
    /// TODO(owner A): table-test it (OpenURLDecodeTests).
    static func string(_ bytes: UnsafeRawBufferPointer) -> String? {
        guard !bytes.isEmpty, bytes.count <= maxBytes else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
}
