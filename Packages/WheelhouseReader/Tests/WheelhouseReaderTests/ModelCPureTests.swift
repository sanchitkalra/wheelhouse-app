import Testing
import Foundation
@testable import WheelhouseReader

@Suite struct ModelCPureTests {
    // MARK: size machine: every cell of the 4.6 table
    private func st(_ s: ReaderSize, _ r: ReaderSize = .side) -> ReaderSizeState { ReaderSizeState(size: s, restore: r) }
    private func after(_ s: ReaderSizeState, _ f: (inout ReaderSizeState) -> Void) -> ReaderSizeState { var x = s; f(&x); return x }

    @Test func sizeTable() {
        // toggle
        #expect(after(st(.hidden, .focus)) { $0.toggle() } == st(.focus, .focus))
        #expect(after(st(.side)) { $0.toggle() } == st(.hidden, .side))
        #expect(after(st(.focus, .side)) { $0.toggle() } == st(.hidden, .focus))
        #expect(after(st(.full, .focus)) { $0.toggle() }.size == .hidden)
        // cycle
        #expect(after(st(.hidden)) { $0.cycle() } == st(.focus, .focus))
        #expect(after(st(.side)) { $0.cycle() }.size == .focus)
        #expect(after(st(.focus, .focus)) { $0.cycle() } == st(.full, .focus))
        #expect(after(st(.full, .focus)) { $0.cycle() } == st(.side, .side))
        // toggleFull
        #expect(after(st(.hidden)) { $0.toggleFull() } == st(.full, .side))
        #expect(after(st(.side)) { $0.toggleFull() } == st(.full, .side))
        #expect(after(st(.focus)) { $0.toggleFull() } == st(.full, .focus))
        #expect(after(st(.full, .focus)) { $0.toggleFull() }.size == .focus)
        // escape / reveal / leaveFull
        for s in [ReaderSize.hidden, .side, .focus] { #expect(after(st(s)) { $0.escape() } == st(s) && after(st(s)) { $0.leaveFull() } == st(s)) }
        #expect(after(st(.full, .focus)) { $0.escape() }.size == .focus && after(st(.full, .side)) { $0.leaveFull() }.size == .side)
        #expect(after(st(.hidden, .focus)) { $0.reveal() }.size == .focus && after(st(.side)) { $0.reveal() } == st(.side) && after(st(.full)) { $0.reveal() }.size == .full)
    }
    @Test func cycleOrder() {
        var s = st(.side); var seen: [ReaderSize] = []
        for _ in 0..<4 { s.cycle(); seen.append(s.size) }
        #expect(seen == [.focus, .full, .side, .focus])
    }

    // MARK: geometry
    @Test func fullKeepsCoveredGeometry() {
        for prev in [ReaderSize.hidden, .side, .focus] {
            for sidebar in [CGFloat(260), 48] {
                let under = ReaderGeometry.frames(window: 1400, sidebar: sidebar, preferredSide: 380, size: prev, coveredFrom: .side)
                let full = ReaderGeometry.frames(window: 1400, sidebar: sidebar, preferredSide: 380, size: .full, coveredFrom: prev)
                #expect(full.sidebar == under.sidebar && full.center == under.center && full.reader == 1400 && full.readerCoversCenter)
            }
        }
    }
    @Test func sideAndFocus() {
        #expect(ReaderGeometry.frames(window: 1400, sidebar: 260, preferredSide: 100, size: .side, coveredFrom: .side).reader == 320)
        #expect(ReaderGeometry.frames(window: 1400, sidebar: 260, preferredSide: 900, size: .side, coveredFrom: .side).reader == 720)
        let f = ReaderGeometry.frames(window: 1400, sidebar: 260, preferredSide: 380, size: .focus, coveredFrom: .side)
        #expect(f.reader == 700 && f.center == 440 && !f.readerCoversCenter)
        let narrow = ReaderGeometry.frames(window: 900, sidebar: 260, preferredSide: 380, size: .focus, coveredFrom: .side)
        #expect(narrow.reader == 380 && narrow.sidebar + narrow.center + narrow.reader == 900)
    }

    // MARK: content kind
    @Test func kinds() {
        func k(_ p: String, _ size: Int = 10, _ head: Data = Data()) -> ContentKind { ContentKind.detect(path: p, size: size, head: head) }
        #expect(k("/a/B.MD") == .markdown && k("/a/x.html") == .html && k("/a/x.svg") == .image && k("/a/Makefile") == .code(language: "makefile"))
        #expect(k("/a/x.swift") == .code(language: "swift") && k("/a/x.weird", 10, Data("hello".utf8)) == .code(language: "plaintext"))
        #expect(k("/a/x.bin", 10, Data([1, 0, 2])) == .binary && k("/a/x.bin", 10, Data([0xff, 0xfe, 0xfd])) == .binary)
        #expect(k("/a/x.md", 6 * 1024 * 1024) == .tooLarge(bytes: 6 * 1024 * 1024) && k("/a/x.png", 6 * 1024 * 1024) == .image && k("/a/x.png", 26 * 1024 * 1024) == .tooLarge(bytes: 26 * 1024 * 1024))
        let cut = Data("héllo".utf8).prefix(2)   // multi-byte character cut by the sniff window
        #expect(k("/a/x.weird", 10, Data(cut)) == .code(language: "plaintext"))
    }

    // MARK: debouncer
    @Test func debouncerTrailingAndMaxWait() {
        var d = Debouncer(); let t0 = Date(timeIntervalSince1970: 1000)
        d.note("p", at: t0)
        #expect(d.fireTime(for: "p") == t0.addingTimeInterval(0.08))
        for i in 1...10 { d.note("p", at: t0.addingTimeInterval(Double(i) * 0.05)) }   // continuous stream
        #expect(d.fireTime(for: "p") == t0.addingTimeInterval(0.2))
        d.fired("p"); #expect(d.fireTime(for: "p") == nil)
    }

    // MARK: html scan
    @Test func htmlScan() {
        #expect(HTMLScan.analyze("<html><style>body{color:red} @media (prefers-color-scheme: dark){a{b:c}}</style><body><p>the script word</p><img src='data:image/png;base64,AA'></body>").isClean)
        #expect(HTMLScan.analyze("<SCRIPT>1</SCRIPT>").inlineScriptCount == 1)
        #expect(HTMLScan.analyze("<script src=\"https://x/y.js\"></script>").externalRefs.first?.kind == .script)
        #expect(HTMLScan.analyze("<link rel=stylesheet href=https://x/a.css>").externalRefs.map(\.kind) == [.stylesheet])
        #expect(HTMLScan.analyze("<style>@import url('https://x/a.css'); a{background:url(http://x/b.png)}</style>").externalRefs.map(\.kind) == [.import, .image])
        #expect(HTMLScan.analyze("<img src=http://x/a.png srcset=\"b.png 1x, c.png 2x\">").externalRefs.count == 3)
        #expect(HTMLScan.analyze("<iframe src=x.html></iframe><video src=v.mp4></video><form action=/go></form>").externalRefs.map(\.kind) == [.frame, .media, .form])
        #expect(HTMLScan.analyze("<meta http-equiv=\"refresh\" content=\"0;url=http://x\">").externalRefs.map(\.kind) == [.metaRefresh])
        #expect(HTMLScan.analyze("<!-- <script>x</script> --><p>hi</p>").isClean)
        #expect(HTMLScan.analyze("<img\n  src=\"https://x/a.png\"\n  alt=a>").externalRefs.count == 1)
        #expect(HTMLScan.analyze("<a href=\"#x\" onclick=\"go()\">x</a>").needsScript)
    }
}
