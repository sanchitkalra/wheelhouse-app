import Testing
import AppKit
import WebKit
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 6.3: JS -> Swift messages are untrusted. Unknown type/ch ignored, payload > 64 KiB dropped, tabId must be the active tab,
// href <= 4096 bytes; `ready` carries the library versions, asserted against vendor.lock.
@MainActor @Suite(.serialized) struct BridgeHostTests {
    func post(_ h: ReaderHarness, _ obj: String) async { _ = await h.js("webkit.messageHandlers.wheelhouse.postMessage(\(obj))") }
    func frame(_ type: String, _ tab: String, _ extra: String = "") -> String {
        "JSON.stringify({v:1,ch:'reader',type:'\(type)',tabId:'\(tab)'\(extra)})"
    }
    func ready() async throws -> ReaderHarness? {
        guard await WebKitGate.available() else { return nil }
        let h = ReaderHarness()
        guard await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: "# a\n")) else { return nil }
        return h
    }
    @Test func readyVersionsMatchVendorLock() async throws {
        guard let h = try await ready() else { return }
        let lock = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WheelhouseReader/Resources/web/vendor/vendor.lock")
        let rows = try String(contentsOf: lock, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map { $0.split(separator: " ").map(String.init) }
        let md = try #require(rows.first { $0[0] == "markdown-it.min.js" })[1], hl = try #require(rows.first { $0[0] == "highlight.min.js" })[1]
        #expect(h.got.contains(.ready(proto: 1, markdownIt: md, highlightJS: hl)), "the page reports the pinned versions: \(h.got.first ?? .imageFailed(tabId: ""))")
    }
    @Test func messagesForTheActiveTabArrive() async throws {
        guard let h = try await ready() else { return }
        await post(h, frame("openLink", "t1", ",href:'other.md'"))
        #expect(await until(3) { h.openLinks("t1") == ["other.md"] })
    }
    @Test func wrongTabMessagesAreDropped() async throws {
        guard let h = try await ready() else { return }
        await post(h, frame("openLink", "OTHER", ",href:'evil.md'"))
        await post(h, frame("scroll", "OTHER", ",y:5,fraction:0.1"))
        await post(h, frame("imageFailed", "OTHER"))
        await post(h, frame("outline", "OTHER", ",items:[]"))
        await post(h, frame("error", "OTHER", ",code:'renderFailed'"))
        try await Task.sleep(for: .milliseconds(500))
        #expect(!h.got.contains { m in switch m { case .openLink(let t, _), .scroll(let t, _, _), .imageFailed(let t), .error(let t, _): t == "OTHER"; case .outline(let t, _): t == "OTHER"; default: false } },
                "tabId must be the active tab")
        await post(h, frame("openLink", "t1", ",href:'ok.md'"))
        #expect(await until(3) { h.openLinks("t1") == ["ok.md"] }, "and the right tab still works")
    }
    @Test func theActiveTabFollowsTheLastShow() async throws {
        guard let h = try await ready() else { return }
        #expect(await h.show(Show(tabId: "t2", render: .markdown, title: "b.md", text: "# b\n")))
        await post(h, frame("openLink", "t1", ",href:'stale.md'"))
        await post(h, frame("openLink", "t2", ",href:'fresh.md'"))
        #expect(await until(3) { h.openLinks("t2") == ["fresh.md"] })
        #expect(h.openLinks("t1").isEmpty, "t1 is no longer active")
    }
    @Test func unknownTypeChannelVersionAreIgnored() async throws {
        guard let h = try await ready() else { return }
        let n = h.got.count
        await post(h, "JSON.stringify({v:1,ch:'reader',type:'nope',tabId:'t1'})")
        await post(h, "JSON.stringify({v:1,ch:'ext:foo',type:'openLink',tabId:'t1',href:'x'})")
        await post(h, "JSON.stringify({v:2,ch:'reader',type:'openLink',tabId:'t1',href:'x'})")
        await post(h, "'not json at all'"); await post(h, "42"); await post(h, "null"); await post(h, "({})")
        await post(h, "{v:1,ch:'reader',type:'openLink',tabId:'t1',href:'object-not-string'}")   // an object, not the JSON string the contract requires
        try await Task.sleep(for: .milliseconds(500))
        #expect(h.got.count == n, "nothing delivered: \(h.got.dropFirst(n))")
    }
    @Test func oversizePayloadsAndHrefsAreDropped() async throws {
        guard let h = try await ready() else { return }
        await post(h, frame("openLink", "t1", ",href:'a'.repeat(4097)"))
        await post(h, frame("outline", "t1", ",items:[{id:'x',level:1,title:'a'.repeat(70*1024)}]"))
        try await Task.sleep(for: .milliseconds(500))
        #expect(h.openLinks("t1").isEmpty, "href > 4096 bytes dropped")
        #expect(h.outline("t1")?.contains { $0.title.count == 70 * 1024 } != true, "payload > 64 KiB dropped")
        await post(h, frame("openLink", "t1", ",href:'a'.repeat(4096)"))
        #expect(await until(3) { h.openLinks("t1").count == 1 }, "4096 bytes is fine")
    }
    @Test func pageErrorsCarryACodeNeverSourceText() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        // an unknown render kind / broken payload must not leak the text back
        _ = await h.js("window.wheelhouse && window.wheelhouse.receive({v:1,ch:'reader',type:'show',tabId:'tx',render:'bogus',title:'x',text:'SECRET-TEXT-123'})")
        try await Task.sleep(for: .milliseconds(500))
        for m in h.got { if case .error(_, let code) = m { #expect(!code.contains("SECRET") && code.count < 40, "code only: \(code)") } }
    }
    @Test func hostMessagesBeforeReadyAreQueuedNotLost() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        h.host.send(.show(Show(tabId: "early", render: .markdown, title: "a.md", text: "# early\n")))   // before the page is ready
        #expect(await until(15) { h.rendered("early") != nil }, "send queues until ready")
        #expect(h.host.isReady)
    }
    @Test func clearEmptiesTheView() async throws {
        guard let h = try await ready() else { return }
        h.host.send(.clear)
        try await Task.sleep(for: .milliseconds(400))
        #expect((await h.js("document.getElementById('app').textContent") as? String ?? "x").isEmpty)
        await post(h, frame("openLink", "t1", ",href:'after-clear.md'"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(h.openLinks("t1").isEmpty, "no active tab after clear")
    }
}
