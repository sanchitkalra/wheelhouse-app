import Testing
import AppKit
import WebKit
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

// docs/contracts/m6.md 8: MarkdownRenderTests, CodeRenderTests, DiffRenderTests. DOM-agnostic: they use element kinds the contract fixes
// (headings, lists, tables, pre/code, checkboxes, data-line, ids) and text, not our class names.
@MainActor @Suite(.serialized) struct MarkdownRenderTests {
    static let doc = """
    # Title

    ## Section *two*

    - item a
    - item b
      - nested

    1. one
    2. two

    - [x] done task
    - [ ] open task

    | h1 | h2 |
    |----|----|
    | a  | b  |

    ```swift
    let x = 1
    ```

    Inline `code`, **bold**, [link](https://example.com), and <script>alert(1)</script> and <img src=x onerror=alert(2)>.

    ![alt text](http://example.invalid/remote.png)

    ![local](./diagram.png)
    """
    @Test func rendersTheCoreBlocks() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: Self.doc)))
        func count(_ sel: String) async -> Int { await h.js("document.querySelectorAll('#app \(sel)').length") as? Int ?? -1 }
        #expect(await count("h1") == 1)
        #expect(await count("h2") == 1)
        #expect(await count("ul") >= 2)
        #expect(await count("ol") == 1)
        #expect(await count("li") >= 7)
        #expect(await count("table") == 1)
        #expect(await count("th") == 2)
        #expect(await count("td") == 2)
        #expect(await count("pre code") >= 1)
        #expect(await count("input[type=checkbox]") == 2, "task lists")
        let checked = await count("input[type=checkbox]:checked")
        #expect(checked == 1)
        #expect(await count("a[href^=https]") == 1, "links")
        #expect(await count("strong") == 1)
        #expect(await count("code") >= 2)
    }
    @Test func rawHTMLAppearsAsTextAndNothingExecutes() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: Self.doc)))
        try await Task.sleep(for: .milliseconds(400))
        let text = await h.js("document.getElementById('app').textContent") as? String ?? ""
        #expect(text.contains("<script>alert(1)</script>") && text.contains("onerror=alert(2)"), "html: false")
        #expect(await h.js("document.querySelectorAll('#app script, #app [onerror], #app img[src=x]').length") as? Int == 0)
        #expect(await h.js("document.title") as? String != "1", "nothing ran")
    }
    @Test func relativeAndRemoteImagesShowAPlaceholder() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: Self.doc)))
        let text = await h.js("document.getElementById('app').textContent") as? String ?? ""
        #expect(text.contains("Image not loaded: alt text") && text.contains("Image not loaded: local"), "muted placeholder per contract 3.3")
        #expect(await h.js("document.querySelectorAll('#app img').length") as? Int == 0, "no <img> is created for unloadable images")
    }
    @Test func outlineMatchesHeadingsWithUniqueIds() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let md = "# A\n\n## B\n\n## B\n\n### B\n\n# A\n\n## Ünï cödé & symbols!\n"
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: md)))
        #expect(await until(5) { h.outline("t1") != nil })
        let items = h.outline("t1") ?? []
        #expect(items.count == 6 && items.map(\.level) == [1, 2, 2, 3, 1, 2], "\(items)")
        #expect(Set(items.map(\.id)).count == items.count, "heading ids are slugs unique per document: \(items.map(\.id))")
        #expect(items.map(\.title).prefix(2) == ["A", "B"])
        let ids = await h.js("Array.from(document.querySelectorAll('#app h1, #app h2, #app h3')).map(e => e.id).join('|')") as? String ?? ""
        #expect(ids == items.map(\.id).joined(separator: "|"), "outline items match the headings' own ids")
        #expect(!items.contains { $0.id.isEmpty || $0.id.contains(" ") })
    }
    @Test func dataLineMapsLineToBlock() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 800, height: 600))
        let text = try Fixture2.text("reader/plan-500.md")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let target = 300
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "plan.md", text: text, line: target)))
        try await Task.sleep(for: .milliseconds(600))
        let n = await h.js("document.querySelectorAll('#app [data-line]').length") as? Int ?? 0
        #expect(n > 100, "block elements carry data-line: \(n)")
        // the block at or before `target` (data-line is 0- or 1-based: accept the nearest by either reading) is at the top of the viewport
        let r = await h.js("""
        (() => { const els = Array.from(document.querySelectorAll('#app [data-line]')).map(e => ({n: parseInt(e.dataset.line), e}));
          const at = els.filter(x => x.n <= \(target)).sort((a, b) => b.n - a.n)[0]; if (!at) return null;
          return {n: at.n, top: at.e.getBoundingClientRect().top, y: window.scrollY} })()
        """) as? [String: Any]
        let top = (r?["top"] as? Double) ?? 9999, y = (r?["y"] as? Double) ?? 0
        #expect(y > 1000, "scrolled for line \(target): scrollY \(y)")
        #expect(top >= -4 && top < 300, "the block at/before line \(target) is near the top of the view, top = \(top)")
        _ = lines
    }
    @Test func scrollToHeadingAndLineMessages() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 800, height: 400))
        let md = (1...20).map { "## H\($0)\n\n" + String(repeating: "filler\n\n", count: 15) }.joined()
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: md)))
        #expect(await until(5) { h.outline("t1") != nil })
        let id = h.outline("t1")?[12].id ?? ""
        h.host.send(.scrollTo(ScrollTo(tabId: "t1", headingId: id)))
        try await Task.sleep(for: .milliseconds(500))
        let top = await h.js("document.getElementById('\(id)').getBoundingClientRect().top") as? Double ?? 9999
        #expect(top >= -4 && top < 200, "ScrollTo(headingId:) brings it to the top, got \(top)")
        h.host.send(.scrollTo(ScrollTo(tabId: "t1", headingId: "no-such-heading")))   // unknown id: no crash
        h.host.send(.scrollTo(ScrollTo(tabId: "other-tab", headingId: id)))            // wrong tab: ignored
    }
    @Test func fiveHundredLineMarkdownRendersUnder100ms() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let text = try Fixture2.text("reader/plan-500.md")
        #expect(text.components(separatedBy: "\n").count >= 500)
        #expect(await h.show(Show(tabId: "warm", render: .markdown, title: "p.md", text: text)))   // warm view
        var ms: [Double] = []
        for i in 0..<10 {
            #expect(await h.show(Show(tabId: "t\(i)", render: .markdown, title: "p.md", text: text)))
            if let r = h.rendered("t\(i)") { ms.append(r.ms) }
        }
        let median = ms.sorted()[ms.count / 2]
        #expect(ms.count == 10 && median < 100, "median \(median) ms of \(ms.map { Int($0) })")
    }
    @Test func hugeAndHostileInputDoesNotBreakTheView() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let nasty = String(repeating: "[", count: 5000) + String(repeating: "*", count: 5000) + "\n\n" + String(repeating: "> ", count: 500) + "x\n\n" + "\u{0}\u{FFFD}\u{202E}"
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: nasty)), "renders or reports an error code, never hangs: \(h.got)")
        #expect(await h.show(Show(tabId: "t2", render: .markdown, title: "a.md", text: "# still works\n")))
    }
}

@MainActor @Suite(.serialized) struct CodeRenderTests {
    @Test(arguments: [("code-sample.swift", "swift"), ("code-sample.java", "java"), ("code-sample.ts", "typescript")])
    func highlightClassesPresent(file: String, lang: String) async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .code, title: file, text: try Fixture2.text("reader/\(file)"), lang: lang)))
        #expect((await h.js("document.querySelectorAll('[class*=hljs-keyword]').length") as? Int ?? 0) >= 2, "\(lang): keywords highlighted")
        #expect((await h.js("document.querySelectorAll('[class*=hljs-string], [class*=hljs-comment], [class*=hljs-number]').length") as? Int ?? 0) >= 1)
    }
    @Test func jsonIsHighlighted() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .code, title: "a.json", text: #"{"a": 1, "b": [true, null, "x"]}"#, lang: "json")))
        #expect((await h.js("document.querySelectorAll('[class*=hljs-]').length") as? Int ?? 0) >= 2)
    }
    @Test func oneRowPerLineWithANonSelectableGutter() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let text = (1...50).map { "row\($0)" }.joined(separator: "\n")
        #expect(await h.show(Show(tabId: "t1", render: .code, title: "a.txt", text: text, lang: "plaintext")))
        #expect(h.rendered("t1")?.lines == 50)
        // the gutter cell shows "7" through text or a pseudo-element; either way it must not be selectable
        let r = await h.js("""
        (() => { const cells = Array.from(document.querySelectorAll('#app *')).filter(e => e.children.length === 0 && (e.textContent.trim() === '7' ||
            getComputedStyle(e, '::before').content === '"7"' || getComputedStyle(e, '::after').content === '"7"'));
          if (!cells.length) return 'no-gutter-cell'; const s = getComputedStyle(cells[0]); return s.webkitUserSelect || s.userSelect })()
        """) as? String
        #expect(r == "none", "line numbers are not selectable: \(String(describing: r))")
        let sel = await h.js("""
        (() => { const rows = Array.from(document.querySelectorAll('#app *')).filter(e => e.children.length > 0 && /row7\\b/.test(e.textContent) && e.textContent.length < 40)
          .sort((a, b) => a.textContent.length - b.textContent.length)[0]; if (!rows) return 'none'; const s = getComputedStyle(rows); return s.webkitUserSelect || s.userSelect })()
        """) as? String
        #expect(sel != "none", "the code itself stays selectable: \(String(describing: sel))")
    }
    @Test func lineScrollsIntoView() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 800, height: 400))
        let text = (1...400).map { "row\($0)" }.joined(separator: "\n")
        #expect(await h.show(Show(tabId: "t1", render: .code, title: "a.txt", text: text, lang: "plaintext", line: 300)))
        try await Task.sleep(for: .milliseconds(600))
        let top = await h.js("(Array.from(document.querySelectorAll('#app *')).filter(e => e.children.length === 0 && e.textContent.trim() === 'row300')[0] || {getBoundingClientRect(){return {top: 99999}}}).getBoundingClientRect().top") as? Double ?? 99999
        #expect(top >= -2 && top < 400, "line 300 is in view: \(top)")
        // `line` wins over a remembered scrollY only when line is nil: here both are set, line is nil -> scrollY used
        #expect(await h.show(Show(tabId: "t2", render: .code, title: "a.txt", text: text, lang: "plaintext", scrollY: 1000)))
        try await Task.sleep(for: .milliseconds(500))
        #expect(abs((await h.js("window.scrollY") as? Double ?? -1) - 1000) <= 2, "scrollY restores a remembered position")
    }
    @Test func unhighlightedAbove1MiB() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let line = "let value = 1 // comment and \"string\" 42\n"
        let big = String(repeating: line, count: (1_048_576 / line.utf8.count) + 100)
        #expect(big.utf8.count > 1_048_576)
        #expect(await h.show(Show(tabId: "t1", render: .code, title: "big.swift", text: big, lang: "swift"), wait: 30))
        #expect(await h.js("document.querySelectorAll('[class*=hljs-]').length") as? Int == 0, "over 1 MiB: unhighlighted")
        let small = String(repeating: line, count: 20)
        #expect(await h.show(Show(tabId: "t2", render: .code, title: "small.swift", text: small, lang: "swift")))
        #expect((await h.js("document.querySelectorAll('[class*=hljs-]').length") as? Int ?? 0) > 0, "control: small input is highlighted")
    }
    @Test func twentyThousandLinesStayResponsive() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let text = try Fixture2.text("reader/big-20k.txt")
        let start = Date()
        #expect(await h.show(Show(tabId: "t1", render: .code, title: "big-20k.txt", text: text, lang: "plaintext"), wait: 30))
        let ms = h.rendered("t1")?.ms ?? 9999
        #expect(ms < 500, "rendered in \(ms) ms (JS) / \(Date().timeIntervalSince(start) * 1000) ms wall")
        #expect(h.rendered("t1")?.lines == 20_000)
    }
    @Test func over20kLinesIsUnhighlightedToo() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let text = (0...20_000).map { "let a\($0) = \($0)" }.joined(separator: "\n")   // 20,001 lines, well under 1 MiB
        #expect(await h.show(Show(tabId: "t1", render: .code, title: "many.swift", text: text, lang: "swift"), wait: 30))
        #expect(await h.js("document.querySelectorAll('[class*=hljs-]').length") as? Int == 0, "code over 20,000 lines is shown unhighlighted")
    }
}

@MainActor @Suite(.serialized) struct DiffRenderTests {
    static func diff(_ name: String) throws -> FileDiff { UnifiedDiff.parse(try Fixture2.text("reader/\(name).patch"), path: "/w/\(name)", baseLabel: "main") }
    @Test func rowsGuttersMarkersAndHunkHeaders() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let d = try Self.diff("diff-modified")
        #expect(await h.show(Show(tabId: "t1", render: .diff, title: "Foo.swift", diff: d)))
        let text = await h.js("document.getElementById('app').innerText") as? String ?? ""
        #expect(text.contains("@@ -1,4 +1,5 @@") && text.contains("@@ -20,3 +21,3 @@"), "hunk headers")
        for t in ["import Foundation", "let a = 1", "let a = 2", "let b = 3", "return x + 1"] { #expect(text.contains(t), "\(t)") }
        #expect(text.contains("+") && text.contains("-"), "+/- markers are text, never colour alone")
        // gutters: old and new line numbers appear (old 20..22, new 21..23)
        // the numbers may be drawn with ::before { content: attr(...) } (non-selectable, not in innerText): read both
        let drawn = await h.js("Array.from(document.querySelectorAll('#app *')).map(e => e.textContent.length < 12 ? e.textContent : '' ).join(' ') + ' ' + Array.from(document.querySelectorAll('#app *')).map(e => getComputedStyle(e, '::before').content + ' ' + getComputedStyle(e, '::after').content).join(' ')") as? String ?? ""
        let all = text + " " + drawn
        for n in ["20", "21", "22", "23"] { #expect(all.contains(n), "gutter number \(n)") }
        // the add / del rows must look different from context rows (background), whatever classes carry it
        let r = await h.js("""
        (() => { const leafs = Array.from(document.querySelectorAll('#app *')).filter(e => e.textContent.includes('let a = 2') && e.textContent.length < 80);
          const del = Array.from(document.querySelectorAll('#app *')).filter(e => e.textContent.includes('let a = 1') && e.textContent.length < 80);
          const ctx = Array.from(document.querySelectorAll('#app *')).filter(e => e.textContent.includes('print(a)') && e.textContent.length < 80);
          const bgs = l => l.map(e => getComputedStyle(e).backgroundColor).filter(c => c !== 'rgba(0, 0, 0, 0)');
          return {add: bgs(leafs).pop() || '', del: bgs(del).pop() || '', ctx: bgs(ctx).pop() || ''} })()
        """) as? [String: String]
        #expect(r?["add"] != r?["ctx"] && r?["del"] != r?["ctx"] && r?["add"] != r?["del"], "add/del/context rows are visually distinct: \(String(describing: r))")
    }
    @Test func statusVariantsRender() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        for (i, n) in ["diff-added", "diff-deleted", "diff-rename", "diff-no-newline"].enumerated() {
            #expect(await h.show(Show(tabId: "t\(i)", render: .diff, title: n, diff: try Self.diff(n))), "\(n)")
        }
    }
    @Test func binaryAndTruncatedShowNotices() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "b", render: .diff, title: "img.png", diff: try Self.diff("diff-binary"))))
        let bin = (await h.js("document.getElementById('app').innerText") as? String ?? "").lowercased()
        #expect(bin.contains("binary"), "binary notice: \(bin)")
        var t = try Self.diff("diff-modified"); t.truncated = true
        #expect(await h.show(Show(tabId: "t", render: .diff, title: "Foo.swift", diff: t)))
        let tr = (await h.js("document.getElementById('app').innerText") as? String ?? "").lowercased()
        #expect(tr.contains("truncat") || tr.contains("too large") || tr.contains("too long") || tr.contains("cut"), "truncated notice: \(tr.prefix(200))")
    }
    @Test func updateReplacesTheDiffKeepingScroll() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .diff, title: "Foo.swift", diff: try Self.diff("diff-modified"))))
        h.host.send(.update(Update(tabId: "t1", diff: try Self.diff("diff-added"))))
        try await Task.sleep(for: .milliseconds(500))
        let text = await h.js("document.getElementById('app').innerText") as? String ?? ""
        #expect(text.contains("hello") && !text.contains("import Foundation"))
    }
    @Test func hostileDiffTextIsInertText() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        let evil = FileDiff(path: "/w/x", status: .modified, baseLabel: "<img src=x onerror=document.title='pwn'>",
                            hunks: [DiffHunk(header: "@@ <script>document.title='pwn'</script> @@", oldStart: 1, newStart: 1,
                                             lines: [DiffLine(k: .add, n: 1, t: "<img src=x onerror=document.title='pwn'>"), DiffLine(k: .del, o: 1, t: "<script>document.title='pwn'</script>")])])
        #expect(await h.show(Show(tabId: "t1", render: .diff, title: "<b>x</b>", diff: evil)))
        try await Task.sleep(for: .milliseconds(400))
        #expect(await h.js("document.title") as? String != "pwn")
        #expect(await h.js("document.querySelectorAll('#app img, #app script, #app b').length") as? Int == 0)
    }
}
