import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 4.1. `detect` is pure: path + size + the first bytes.
@Suite struct ContentKindTests {
    static let utf8Head = Data("plain text\n".utf8)
    static func kind(_ path: String, size: Int = 100, head: Data = utf8Head) -> ContentKind { ContentKind.detect(path: path, size: size, head: head) }
    static let MiB = 1024 * 1024

    @Test func extensionTable() {
        for e in ["md", "markdown", "mdown"] { #expect(Self.kind("/x/a.\(e)") == .markdown, "\(e)") }
        for e in ["html", "htm", "xhtml"] { #expect(Self.kind("/x/a.\(e)") == .html, "\(e)") }
        for e in ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "ico", "tif", "tiff", "avif", "heic"] {
            #expect(Self.kind("/x/a.\(e)", head: Data([0x89, 0x50, 0x00, 0xFF])) == .image, "\(e)")
        }
        let langs: [(String, String)] = [("swift", "swift"), ("java", "java"), ("ts", "typescript"), ("json", "json"), ("js", "javascript"),
                                         ("py", "python"), ("sh", "bash"), ("rs", "rust"), ("go", "go"), ("yml", "yaml"), ("yaml", "yaml"),
                                         ("css", "css"), ("sql", "sql"), ("rb", "ruby"), ("kt", "kotlin"), ("xml", "xml")]
        for (e, l) in langs { #expect(Self.kind("/x/a.\(e)") == .code(language: l), "\(e) -> \(l)") }
    }
    @Test func extensionIsCaseInsensitive() {
        #expect(Self.kind("/x/README.MD") == .markdown)
        #expect(Self.kind("/x/A.PNG", head: Data([0, 1])) == .image)
        #expect(Self.kind("/x/Index.HTML") == .html)
    }
    @Test func extensionWinsOverBinaryLookingHead() {
        // a .png has NULs and invalid UTF-8 and is still an image, not binary
        #expect(Self.kind("/x/a.png", head: Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF])) == .image)
    }
    @Test func wellKnownFilenames() {
        #expect(Self.kind("/x/Makefile") == .code(language: "makefile"))
        #expect(Self.kind("/x/Dockerfile") == .code(language: "dockerfile"))
        // .gitignore has no hljs grammar: any code language (plaintext counts), never binary
        if case .code = Self.kind("/x/.gitignore") {} else { Issue.record(".gitignore must be text, got \(Self.kind("/x/.gitignore"))") }
        if case .code = Self.kind("/x/LICENSE") {} else { Issue.record("LICENSE (utf8) must be text") }
    }
    @Test func unknownExtensionWithTextIsPlaintext() { #expect(Self.kind("/x/data.zzzz") == .code(language: "plaintext")) }
    @Test func sniffNULIsBinary() {
        #expect(Self.kind("/x/blob.bin", head: Data([0x41, 0x00, 0x42])) == .binary)
        #expect(Self.kind("/x/noext", head: Data([0x00])) == .binary)
    }
    @Test func invalidUTF8IsBinary() {
        #expect(Self.kind("/x/blob.bin", head: Data([0xFF, 0xFE, 0x80, 0x81])) == .binary)
        #expect(Self.kind("/x/blob.bin", head: Data([0xC3, 0x28])) == .binary, "invalid 2-byte sequence")
    }
    @Test func utf8PlainIsCode() {
        #expect(Self.kind("/x/notes.zzzz", head: Data("héllo wörld ✓ 日本語\n".utf8)) == .code(language: "plaintext"))
        #expect(Self.kind("/x/empty.zzzz", size: 0, head: Data()) == .code(language: "plaintext"), "an empty file is text")
    }
    @Test func headCutMidCharacterIsStillText() {
        // the head is the first 8 KiB: a multi-byte character cut by the window must not turn a text file into "binary"
        var d = Data(repeating: 0x61, count: 8190); d.append(contentsOf: "日".utf8.prefix(2))
        #expect(Self.kind("/x/long.zzzz", size: 20_000, head: d) == .code(language: "plaintext"))
    }
    @Test func tooLargeTextAndImage() {
        #expect(Self.kind("/x/a.txt", size: 5 * Self.MiB + 1) == .tooLarge(bytes: 5 * Self.MiB + 1))
        #expect(Self.kind("/x/a.txt", size: 5 * Self.MiB) == .code(language: "plaintext"), "exactly 5 MiB is allowed")
        #expect(Self.kind("/x/a.md", size: 6 * Self.MiB) == .tooLarge(bytes: 6 * Self.MiB))
        #expect(Self.kind("/x/a.png", size: 25 * Self.MiB + 1, head: Data([1])) == .tooLarge(bytes: 25 * Self.MiB + 1))
        #expect(Self.kind("/x/a.png", size: 25 * Self.MiB, head: Data([1])) == .image, "exactly 25 MiB is allowed")
        #expect(Self.kind("/x/a.png", size: 10 * Self.MiB, head: Data([1])) == .image, "images may exceed the text limit")
    }
    @Test func sizeGateComesBeforeSniff() {
        #expect(Self.kind("/x/huge.bin", size: 50 * Self.MiB, head: Data([0x00])) == .tooLarge(bytes: 50 * Self.MiB))
    }
    @Test func svgIsImage() {
        #expect(Self.kind("/x/logo.svg", head: Data("<svg xmlns='http://www.w3.org/2000/svg'><script>1</script></svg>".utf8)) == .image)
        #expect(Self.kind("/x/LOGO.SVG", head: Data("<svg/>".utf8)) == .image)
    }
    // `unhighlightedAbove1MiB` (code over 1 MiB / 20,000 lines is shown unhighlighted) is a render rule: see CodeRenderTests (web).
}
