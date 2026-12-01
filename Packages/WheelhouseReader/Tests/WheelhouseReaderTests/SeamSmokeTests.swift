import Testing
import Foundation
@testable import WheelhouseReader

// Seam-only smoke tests for the pieces that are real in the seam (grants, bridge codec). Acceptance tests are the test-engineer's.
@Suite struct SeamSmokeTests {
    @Test func grantsRoundTrip() {
        let g = FileGrants()
        let t = g.grant(canonicalPath: "/a/b.md")
        #expect(g.path(for: t) == "/a/b.md" && g.isGranted("/a/b.md") && g.grant(canonicalPath: "/a/b.md") == t)
        g.revoke(canonicalPath: "/a/b.md")   // two grants above, so one revoke leaves it (reference-counted)
        #expect(g.isGranted("/a/b.md"))
        g.revoke(canonicalPath: "/a/b.md")
        #expect(g.path(for: t) == nil && !g.isGranted("/a/b.md"))
    }
    @Test func originHasNoAgentCase() { #expect(OpenOrigin.allCases.count == 3) }

    @Test func hostMessageIsFlatWithEnvelope() throws {
        let m = HostMessage.show(Show(tabId: "t1", render: .markdown, title: "PLAN.md", text: "# Plan", line: 42, measure: 600))
        let data = try #require(BridgeCodec.encode(m))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["v"] as? Int == 1 && obj["ch"] as? String == "reader" && obj["type"] as? String == "show" && obj["tabId"] as? String == "t1")
        #expect(try JSONDecoder().decode(HostMessage.self, from: data) == m)
        let clear = try #require(BridgeCodec.encode(.clear))
        #expect(try JSONDecoder().decode(HostMessage.self, from: clear) == .clear)
    }
    @Test func webMessageRoundTripAndIgnores() throws {
        let m = WebMessage.outline(tabId: "t1", items: [OutlineItem(id: "plan", level: 1, title: "Plan")])
        let json = String(decoding: try JSONEncoder().encode(m), as: UTF8.self)
        #expect(BridgeCodec.decodeWeb(json) == m)
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"nope","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"ext:x","type":"imageFailed","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":2,"ch":"reader","type":"imageFailed","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"imageFailed","tabId":"t","extra":1}"#) == .imageFailed(tabId: "t"))
    }
    @Test func logHashIsStableAndShort() { #expect(ReaderLog.pathHash("/x").count == 8 && ReaderLog.pathHash("/x") == ReaderLog.pathHash("/x")) }
    @Test func resourcesPresent() {
        for n in ["reader.html", "reader.js", "reader.css", "diff.js", "diff.css"] {
            #expect(Bundle.module.url(forResource: n, withExtension: nil, subdirectory: "web") != nil, "\(n)")
        }
    }
}
