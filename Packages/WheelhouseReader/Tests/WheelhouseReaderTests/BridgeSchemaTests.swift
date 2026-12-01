import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

// docs/contracts/m6.md 6.3. Flat JSON, envelope {v:1, ch:"reader", type}; unknown things are ignored.
@Suite struct BridgeSchemaTests {
    static let diff = FileDiff(path: "/w/Foo.swift", oldPath: nil, status: .modified, baseLabel: "main", binary: false, truncated: true,
                               hunks: [DiffHunk(header: "@@ -1 +1 @@", oldStart: 1, newStart: 1,
                                                lines: [DiffLine(k: .del, o: 1, t: "a"), DiffLine(k: .add, n: 1, t: "b"), DiffLine(k: .context, o: 2, n: 2, t: "c"), DiffLine(k: .meta, t: "\\ No newline")])])
    static let hostMessages: [HostMessage] = [
        .show(Show(tabId: "t1", render: .markdown, title: "PLAN.md", text: "# Plan\n", lang: nil, diff: nil, assetURL: nil, line: 42, scrollY: nil, measure: 600)),
        .show(Show(tabId: "t2", render: .code, title: "a.swift", text: "let a = 1", lang: "swift", scrollY: 120.5)),
        .show(Show(tabId: "t3", render: .diff, title: "Foo.swift", diff: diff)),
        .show(Show(tabId: "t4", render: .image, title: "a.png", assetURL: "wheelhouse-reader://file/TOKEN")),
        .update(Update(tabId: "t1", text: "new")), .update(Update(tabId: "t3", diff: diff)),
        .scrollTo(ScrollTo(tabId: "t1", line: 7)), .scrollTo(ScrollTo(tabId: "t1", headingId: "plan")),
        .theme(ThemePayload(scheme: "dark", vars: ["--bg": "#000000", "--measure": "600px"])),
        .clear,
    ]
    static let webMessages: [WebMessage] = [
        .ready(proto: 1, markdownIt: "14.1.0", highlightJS: "11.12.0"),
        .rendered(tabId: "t1", ms: 12.5, lines: 500),
        .outline(tabId: "t1", items: [OutlineItem(id: "plan", level: 1, title: "Plan"), OutlineItem(id: "a-b", level: 2, title: "Ünïcode \"quoted\" ✓")]),
        .scroll(tabId: "t1", y: 321.5, fraction: 0.25),
        .openLink(tabId: "t1", href: "docs/contracts/ipc.md#wire"),
        .imageFailed(tabId: "t4"), .error(tabId: "t1", code: "renderFailed"),
    ]
    static func obj(_ d: Data) throws -> NSDictionary { try #require(try JSONSerialization.jsonObject(with: d) as? NSDictionary) }
    static func obj(_ s: String) throws -> NSDictionary { try obj(Data(s.utf8)) }

    @Test func everyHostMessageRoundTrips() throws {
        for m in Self.hostMessages {
            let data = try #require(BridgeCodec.encode(m), "\(m)")
            #expect(try JSONDecoder().decode(HostMessage.self, from: data) == m, "\(m)")
            let o = try Self.obj(data)
            #expect(o["v"] as? Int == 1 && o["ch"] as? String == "reader" && o["type"] as? String == m.type, "envelope of \(m.type)")
        }
    }
    @Test func everyWebMessageRoundTrips() throws {
        for m in Self.webMessages {
            let json = String(decoding: try JSONEncoder().encode(m), as: UTF8.self)
            #expect(BridgeCodec.decodeWeb(json) == m, "\(json)")
            let o = try Self.obj(json)
            #expect(o["v"] as? Int == 1 && o["ch"] as? String == "reader" && o["type"] as? String == m.type)
        }
    }
    @Test func hostTypeNamesAreTheContractNames() {
        #expect(Self.hostMessages.map(\.type) == ["show", "show", "show", "show", "update", "update", "scrollTo", "scrollTo", "theme", "clear"])
        #expect(Self.webMessages.map(\.type) == ["ready", "rendered", "outline", "scroll", "openLink", "imageFailed", "error"])
    }
    @Test func goldenShowFrame() throws {
        let golden = ##"{"v":1,"ch":"reader","type":"show","tabId":"t1","render":"markdown","title":"PLAN.md","text":"# Plan\n...","line":42,"measure":600}"##
        let m = HostMessage.show(Show(tabId: "t1", render: .markdown, title: "PLAN.md", text: "# Plan\n...", line: 42, measure: 600))
        let got = try Self.obj(try #require(BridgeCodec.encode(m)))
        #expect(got.isEqual(try Self.obj(golden)), "flat frame, absent optionals omitted: \(got)")
        #expect(try JSONDecoder().decode(HostMessage.self, from: Data(golden.utf8)) == m)
    }
    @Test func goldenOpenLinkFrame() throws {
        let golden = #"{"v":1,"ch":"reader","type":"openLink","tabId":"t1","href":"docs/contracts/ipc.md#wire"}"#
        #expect(BridgeCodec.decodeWeb(golden) == .openLink(tabId: "t1", href: "docs/contracts/ipc.md#wire"))
        let enc = String(decoding: try JSONEncoder().encode(WebMessage.openLink(tabId: "t1", href: "docs/contracts/ipc.md#wire")), as: UTF8.self)
        #expect(try Self.obj(enc).isEqual(try Self.obj(golden)))
    }
    @Test func goldenOutlineFrame() throws {
        let golden = #"{"v":1,"ch":"reader","type":"outline","tabId":"t1","items":[{"id":"plan","level":1,"title":"Plan"}]}"#
        #expect(BridgeCodec.decodeWeb(golden) == .outline(tabId: "t1", items: [OutlineItem(id: "plan", level: 1, title: "Plan")]))
        let enc = String(decoding: try JSONEncoder().encode(WebMessage.outline(tabId: "t1", items: [OutlineItem(id: "plan", level: 1, title: "Plan")])), as: UTF8.self)
        #expect(try Self.obj(enc).isEqual(try Self.obj(golden)))
    }
    @Test func unknownTypeIsIgnored() {
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"nope","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"anchorActivated","tabId":"t","side":"new","line":3}"#) == nil, "RESERVED, not implemented")
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","tabId":"t"}"#) == nil, "no type")
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"IMAGEFAILED","tabId":"t"}"#) == nil, "type names are exact")
        // host direction too: an unknown frame must not decode to anything
        #expect((try? JSONDecoder().decode(HostMessage.self, from: Data(#"{"v":1,"ch":"reader","type":"decorate","tabId":"t"}"#.utf8))) == nil)
    }
    @Test func unknownChannelIsIgnored() {
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"ext:foo","type":"imageFailed","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"Reader","type":"imageFailed","tabId":"t"}"#) == nil, "channel names are exact")
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"type":"imageFailed","tabId":"t"}"#) == nil, "no channel")
        #expect((try? JSONDecoder().decode(HostMessage.self, from: Data(#"{"v":1,"ch":"ext:x","type":"clear"}"#.utf8))) == nil)
    }
    @Test func newerVersionIsIgnored() {
        #expect(BridgeCodec.decodeWeb(#"{"v":2,"ch":"reader","type":"imageFailed","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":99,"ch":"reader","type":"imageFailed","tabId":"t"}"#) == nil)
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"imageFailed","tabId":"t"}"#) == .imageFailed(tabId: "t"))
    }
    @Test func extraFieldsAreIgnored() throws {
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"imageFailed","tabId":"t","extra":1,"more":{"a":[1,2]}}"#) == .imageFailed(tabId: "t"))
        #expect(BridgeCodec.decodeWeb(#"{"v":1,"ch":"reader","type":"scroll","tabId":"t","y":1,"fraction":0.5,"future":"x"}"#) == .scroll(tabId: "t", y: 1, fraction: 0.5))
        let f = Data(#"{"v":1,"ch":"reader","type":"scrollTo","tabId":"t","line":3,"future":true}"#.utf8)
        #expect(try JSONDecoder().decode(HostMessage.self, from: f) == .scrollTo(ScrollTo(tabId: "t", line: 3)))
    }
    @Test func malformedFramesAreDroppedNotCrashes() {
        for s in ["", "{", "[]", "null", "42", #""string""#, #"{"v":"1","ch":"reader","type":"imageFailed","tabId":"t"}"#,
                  #"{"v":1,"ch":"reader","type":"scroll","tabId":"t","y":"high","fraction":0}"#,
                  #"{"v":1,"ch":"reader","type":"outline","tabId":"t","items":"no"}"#,
                  #"{"v":1,"ch":"reader","type":"openLink","tabId":"t"}"#,
                  #"{"v":1,"ch":"reader","type":"openLink","tabId":5,"href":"x"}"#, "\u{0}\u{1}"] {
            #expect(BridgeCodec.decodeWeb(s) == nil, "\(s.debugDescription)")
        }
    }
    @Test func oversizeFramesAreDropped() throws {
        let big = WebMessage.outline(tabId: "t1", items: [OutlineItem(id: "x", level: 1, title: String(repeating: "a", count: 70 * 1024))])
        let json = String(decoding: try JSONEncoder().encode(big), as: UTF8.self)
        #expect(json.utf8.count > 64 * 1024)
        #expect(BridgeCodec.decodeWeb(json) == nil, "payload > 64 KiB dropped")
        let ok = WebMessage.outline(tabId: "t1", items: [OutlineItem(id: "x", level: 1, title: String(repeating: "a", count: 40 * 1024))])
        #expect(BridgeCodec.decodeWeb(String(decoding: try JSONEncoder().encode(ok), as: UTF8.self)) == ok, "40 KiB is fine")
    }
    @Test func hrefLimit() {
        func link(_ n: Int) -> String { #"{"v":1,"ch":"reader","type":"openLink","tabId":"t","href":""# + String(repeating: "a", count: n) + #""}"# }
        #expect(BridgeCodec.decodeWeb(link(4096)) == .openLink(tabId: "t", href: String(repeating: "a", count: 4096)), "href <= 4096 bytes")
        #expect(BridgeCodec.decodeWeb(link(4097)) == nil, "href > 4096 bytes dropped")
        // bytes, not characters
        let wide = #"{"v":1,"ch":"reader","type":"openLink","tabId":"t","href":""# + String(repeating: "日", count: 1400) + #""}"#
        #expect(BridgeCodec.decodeWeb(wide) == nil, "1400 x 3-byte characters = 4200 bytes")
    }
    @Test func errorMessagesCarryACodeNeverText() throws {
        let json = String(decoding: try JSONEncoder().encode(WebMessage.error(tabId: "t", code: "renderFailed")), as: UTF8.self)
        let o = try Self.obj(json)
        #expect(Set(o.allKeys as! [String]) == ["v", "ch", "type", "tabId", "code"], "no free-text field: \(o)")
    }
    @Test func hostFramesAreFlatNoNestedPayloadKey() throws {
        for m in Self.hostMessages {
            let o = try Self.obj(try #require(BridgeCodec.encode(m)))
            #expect(o["payload"] == nil && o["data"] == nil && o["body"] == nil, "\(m.type) must be flat")
        }
    }
}
