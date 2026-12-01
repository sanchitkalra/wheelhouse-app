import Testing
import AppKit
import Foundation
import GhosttyKit
@testable import WheelhouseTerminal

// docs/contracts/m6.md 2.1 (`OpenURLDecodeTests`, openUrlActionDeliversLinkWithTerminalID, noHandlerReturnsFalse, hoverClearsOnLenZero).
// The decode rules are pure; the action tests call the same entry points `action_cb` calls, on a real surface (as the M3 key tests do).
// No agent, no network. The Ghostty link-DETECTION suite of 2.3 (needs a synthesised cmd-held mouse path) is NOT here: see M6-test-notes.md.

@Suite struct OpenURLDecodeTests {
    /// A buffer of exactly `bytes` followed by `guard` junk bytes and NO terminating NUL after the payload.
    static func withBuffer<T>(_ bytes: [UInt8], junk: UInt8 = 0x58, _ body: (UnsafePointer<CChar>, Int) -> T) -> T {
        var all = bytes + [UInt8](repeating: junk, count: 16)
        return all.withUnsafeMutableBytes { raw in
            body(raw.baseAddress!.assumingMemoryBound(to: CChar.self), bytes.count)
        }
    }
    @Test func lenDelimitedNotNULTerminated() {
        let s = Self.withBuffer(Array("src/Foo.swift".utf8)) { p, n in TerminalLinkDecode.string(url: p, len: n) }
        #expect(s == "src/Foo.swift", "the trailing junk bytes must not leak in (use len, not String(cString:))")
        let short = Self.withBuffer(Array("abcdef".utf8)) { p, _ in TerminalLinkDecode.string(url: p, len: 3) }
        #expect(short == "abc")
    }
    @Test func embeddedNULDoesNotTruncateOrCrash() {
        let s = Self.withBuffer([0x61, 0x00, 0x62]) { p, n in TerminalLinkDecode.string(url: p, len: n) }
        #expect(s == "a\u{0}b" || s == nil, "either kept verbatim or dropped; never read past len")
    }
    @Test func invalidUTF8IsReplacedNeverCrashes() {
        let s = Self.withBuffer([0x61, 0xFF, 0xFE, 0x62, 0xC3]) { p, n in TerminalLinkDecode.string(url: p, len: n) }
        #expect(s == "a\u{FFFD}\u{FFFD}b\u{FFFD}", "got \(String(describing: s))")
        let allBad = Self.withBuffer([0x80, 0x80, 0x80]) { p, n in TerminalLinkDecode.string(url: p, len: n) }
        #expect(allBad?.isEmpty == false)
    }
    @Test func emptyAndNilAreNoLink() {
        #expect(Self.withBuffer([]) { p, _ in TerminalLinkDecode.string(url: p, len: 0) } == nil)
        #expect(TerminalLinkDecode.string(url: nil, len: 5) == nil, "null url")
        #expect(TerminalLinkDecode.string(url: nil, len: 0) == nil)
    }
    @Test func capIs4096Bytes() {
        let ok = Self.withBuffer([UInt8](repeating: 0x61, count: 4096)) { p, n in TerminalLinkDecode.string(url: p, len: n) }
        #expect(ok?.utf8.count == 4096, "exactly 4096 is kept")
        let tooLong = Self.withBuffer([UInt8](repeating: 0x61, count: 4097)) { p, n in TerminalLinkDecode.string(url: p, len: n) }
        #expect(tooLong == nil, "longer is dropped (not an error)")
        let huge = Self.withBuffer([UInt8](repeating: 0x61, count: 1_000_000)) { p, n in TerminalLinkDecode.string(url: p, len: n) }
        #expect(huge == nil)
    }
    @Test func decodedStringDoesNotAliasTheBuffer() {
        // copy-before-hop: Ghostty's pointer is valid only during the callback
        var bytes = Array("/work/a.md".utf8)
        let s: String? = bytes.withUnsafeMutableBytes { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: CChar.self)
            let r = TerminalLinkDecode.string(url: p, len: raw.count)
            for i in 0..<raw.count { raw[i] = 0x5A }   // the callback returns and Ghostty reuses the memory
            _ = p
            return r
        }
        #expect(s == "/work/a.md")
    }
    @Test func kindMapping() {
        #expect(TerminalLinkDecode.kind(GHOSTTY_ACTION_OPEN_URL_KIND_TEXT) == .text)
        #expect(TerminalLinkDecode.kind(GHOSTTY_ACTION_OPEN_URL_KIND_HTML) == .html)
        #expect(TerminalLinkDecode.kind(GHOSTTY_ACTION_OPEN_URL_KIND_OSC8) == .osc8)
        #expect(TerminalLinkDecode.kind(ghostty_action_open_url_kind_e(rawValue: 99)) == .unknown)
    }
}

@MainActor final class RecordingLinkHandler: TerminalLinkHandling {
    var opened: [(TerminalLink, String)] = [], hovered: [(String?, String)] = []
    func terminalDidActivateLink(_ link: TerminalLink, in terminalID: String) { opened.append((link, terminalID)) }
    func terminalHoverLinkChanged(_ raw: String?, in terminalID: String) { hovered.append((raw, terminalID)) }
}
/// Handler that implements only the required method: the hover default must be a no-op.
@MainActor final class OpenOnlyHandler: TerminalLinkHandling {
    var count = 0
    func terminalDidActivateLink(_ link: TerminalLink, in terminalID: String) { count += 1 }
}

@MainActor @Suite(.serialized) struct TerminalLinkActionTests {
    static func surface(_ host: TerminalHost, _ id: String) -> TerminalSurfaceView {
        _ = NSApplication.shared
        return host.surface(for: id) { TerminalLaunch(command: "cat", cwd: "/tmp") }
    }
    static func open(_ v: TerminalSurfaceView, _ bytes: [UInt8], kind: ghostty_action_open_url_kind_e = GHOSTTY_ACTION_OPEN_URL_KIND_TEXT) -> Bool {
        OpenURLDecodeTests.withBuffer(bytes) { p, n in v.receiveOpenURL(ghostty_action_open_url_s(kind: kind, url: p, len: UInt(n))) }
    }
    static func hover(_ v: TerminalSurfaceView, _ bytes: [UInt8], len: Int? = nil) {
        OpenURLDecodeTests.withBuffer(bytes) { p, n in v.receiveHover(ghostty_action_mouse_over_link_s(url: p, len: len ?? n)) }
    }
    static func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    @Test func openUrlActionDeliversLinkWithTerminalID() async {
        let host = TerminalHost(), h = RecordingLinkHandler()
        host.linkHandler = h
        let agent = Self.surface(host, "s1"), dock = Self.surface(host, "dock:p1:1")
        #expect(Self.open(agent, Array("src/Foo.swift:42".utf8)) == true, "consumed: Ghostty must not open anything itself")
        #expect(Self.open(dock, Array("https://example.com/a?b=c".utf8), kind: GHOSTTY_ACTION_OPEN_URL_KIND_OSC8))
        await Self.settle()
        #expect(h.opened.count == 2)
        #expect(h.opened.first?.0 == TerminalLink(raw: "src/Foo.swift:42", kind: .text) && h.opened.first?.1 == "s1")
        #expect(h.opened.last?.0 == TerminalLink(raw: "https://example.com/a?b=c", kind: .osc8) && h.opened.last?.1 == "dock:p1:1", "the id used with TerminalHost.surface(for:)")
        host.release("s1"); host.release("dock:p1:1")
    }
    @Test func handlerIsSetOnceAndAppliesToSurfacesCreatedEarlier() async {
        let host = TerminalHost()
        let early = Self.surface(host, "early")
        let h = RecordingLinkHandler(); host.linkHandler = h   // installed after the surface exists
        #expect(Self.open(early, Array("/a.md".utf8)))
        await Self.settle()
        #expect(h.opened.map(\.1) == ["early"])
        host.release("early")
    }
    @Test func noHandlerReturnsFalse() {
        let host = TerminalHost()
        let v = Self.surface(host, "s1")
        #expect(Self.open(v, Array("src/Foo.swift".utf8)) == false, "no handler installed: Ghostty may handle it (contract 2.1)")
        let bare = TerminalSurfaceView(TerminalLaunch(command: "cat", cwd: "/tmp"))
        #expect(Self.open(bare, Array("src/Foo.swift".utf8)) == false, "a bare surface has no onOpenLink")
        host.release("s1")
    }
    @Test func handlerDeallocatedFallsBackToFalse() async {
        let host = TerminalHost()
        let v = Self.surface(host, "s1")
        do { let h = RecordingLinkHandler(); host.linkHandler = h }   // weak: gone after this scope
        #expect(host.linkHandler == nil)
        #expect(Self.open(v, Array("a.md".utf8)) == false, "linkHandler is weak; a dead handler is no handler")
        host.release("s1")
    }
    @Test func oversizeAndEmptyOpenAreDroppedWithoutDelivery() async {
        let host = TerminalHost(), h = RecordingLinkHandler(); host.linkHandler = h
        let v = Self.surface(host, "s1")
        _ = Self.open(v, [UInt8](repeating: 0x61, count: 4097))
        _ = Self.open(v, [])
        await Self.settle()
        #expect(h.opened.isEmpty, "dropped, not delivered, not an error")
        _ = Self.open(v, [UInt8](repeating: 0x61, count: 4096))
        await Self.settle()
        #expect(h.opened.count == 1)
        host.release("s1")
    }
    @Test func hoverDeliversTextAndClearsOnLenZero() async {
        let host = TerminalHost(), h = RecordingLinkHandler(); host.linkHandler = h
        let v = Self.surface(host, "s1")
        Self.hover(v, Array("src/Foo.swift".utf8))
        Self.hover(v, Array("abcdef".utf8), len: 0)    // pointer present, len 0 = left the link
        await Self.settle()
        #expect(h.hovered.count == 2)
        #expect(h.hovered[0].0 == "src/Foo.swift" && h.hovered[0].1 == "s1")
        #expect(h.hovered[1].0 == nil, "len == 0 means no link")
        host.release("s1")
    }
    @Test func hoverUsesLenNotNUL() async {
        let host = TerminalHost(), h = RecordingLinkHandler(); host.linkHandler = h
        let v = Self.surface(host, "s1")
        Self.hover(v, Array("abcdef".utf8), len: 3)
        await Self.settle()
        #expect(h.hovered.first?.0 == "abc")
        host.release("s1")
    }
    @Test func hoverDefaultIsANoOpAndOpenStillWorks() async {
        let host = TerminalHost(), h = OpenOnlyHandler(); host.linkHandler = h
        let v = Self.surface(host, "s1")
        Self.hover(v, Array("a.md".utf8))
        #expect(Self.open(v, Array("a.md".utf8)))
        await Self.settle()
        #expect(h.count == 1)
        host.release("s1")
    }
    @Test func eventsAfterReleaseAreHarmless() async {
        let host = TerminalHost(), h = RecordingLinkHandler(); host.linkHandler = h
        let v = Self.surface(host, "s1")
        host.release("s1")
        _ = Self.open(v, Array("a.md".utf8))
        await Self.settle()   // must not crash; delivery after release is not specified
    }
    @Test func invalidUTF8OpenIsDeliveredReplaced() async {
        let host = TerminalHost(), h = RecordingLinkHandler(); host.linkHandler = h
        let v = Self.surface(host, "s1")
        _ = Self.open(v, [0x61, 0xFF, 0x62])
        await Self.settle()
        #expect(h.opened.first?.0.raw == "a\u{FFFD}b")
        host.release("s1")
    }
}
