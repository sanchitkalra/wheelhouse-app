import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 3.1-3.2. Only FakeFileProbe is used: the real disk is never touched.
@Suite struct LinkResolverTests {
    static let cwd = "/work/proj", home = "/Users/x"
    static let regular: [String: FileProbeKind] = [
        "/work/proj/src/Foo.swift": .regular, "/work/proj/PLAN.md": .regular, "/work/docs/PLAN.md": .regular,
        "/Users/x/notes.md": .regular, "/Users/x": .directory, "/work/proj/src": .directory, "/work/proj/a b.md": .regular,
        "/work/proj/x:12": .regular, "/work/proj/a(1).md": .regular, "/work/proj/dev.sock": .other,
        "/work/real/target.md": .regular, "/work/real/dir": .directory, "/work/proj/docs/ipc.md": .regular, "/work/proj/README.md": .regular,
    ]
    static func probe(_ extra: [String: FileProbeKind] = [:], links: [String: String] = [:]) -> FakeFileProbe {
        FakeFileProbe(files: regular.merging(extra) { $1 }, links: links)
    }
    static func resolve(_ raw: String, cwd: String = cwd, _ p: FakeFileProbe = probe()) -> LinkTarget {
        LinkResolver.resolve(raw, cwd: cwd, home: home, files: p)
    }
    static func file(_ p: String, _ l: Int? = nil, _ c: Int? = nil) -> LinkTarget { .file(path: p, line: l, column: c) }

    @Test func resolutionTable() {
        let rows: [(String, LinkTarget)] = [
            // absolute / relative / dot / dotdot / home
            ("/work/proj/src/Foo.swift", Self.file("/work/proj/src/Foo.swift")),
            ("src/Foo.swift", Self.file("/work/proj/src/Foo.swift")),
            ("./src/Foo.swift", Self.file("/work/proj/src/Foo.swift")),
            ("../docs/PLAN.md", Self.file("/work/docs/PLAN.md")),
            ("src/../PLAN.md", Self.file("/work/proj/PLAN.md")),
            ("PLAN.md", Self.file("/work/proj/PLAN.md")),
            ("~/notes.md", Self.file("/Users/x/notes.md")),
            // file:// with percent-encoding, localhost host
            ("file:///work/proj/a%20b.md", Self.file("/work/proj/a b.md")),
            ("file://localhost/work/proj/PLAN.md", Self.file("/work/proj/PLAN.md")),
            // location suffixes
            ("src/Foo.swift:42", Self.file("/work/proj/src/Foo.swift", 42)),
            ("src/Foo.swift:42:7", Self.file("/work/proj/src/Foo.swift", 42, 7)),
            ("src/Foo.swift#L42", Self.file("/work/proj/src/Foo.swift", 42)),
            ("src/Foo.swift#L42C3", Self.file("/work/proj/src/Foo.swift", 42, 3)),
            ("Foo.swift:42", .ignored(.notFound)),   // bare "Foo.swift" lives in src/: not found, and "Foo.swift:" must not read as a URL scheme
            ("PLAN.md:42", Self.file("/work/proj/PLAN.md", 42)),   // "PLAN.md:" looks like a scheme but is a path
            ("src/Foo.swift:0", Self.file("/work/proj/src/Foo.swift", nil)),
            ("src/Foo.swift:123456789", Self.file("/work/proj/src/Foo.swift", 123456789)),
            ("src/Foo.swift:1234567890", .ignored(.notFound)),   // more than 9 digits is not a location
            ("src/Foo.swift:-3", .ignored(.notFound)),           // digits only
            ("src/Foo.swift:abc", .ignored(.notFound)),
            // a file literally named x:12 wins over its stripped form
            ("x:12", Self.file("/work/proj/x:12")),
            // wrapping layers
            ("(src/Foo.swift)", Self.file("/work/proj/src/Foo.swift")),
            ("[src/Foo.swift]", Self.file("/work/proj/src/Foo.swift")),
            ("<src/Foo.swift>", Self.file("/work/proj/src/Foo.swift")),
            ("\"src/Foo.swift\"", Self.file("/work/proj/src/Foo.swift")),
            ("'src/Foo.swift'", Self.file("/work/proj/src/Foo.swift")),
            ("`src/Foo.swift`", Self.file("/work/proj/src/Foo.swift")),
            ("(src/Foo.swift:42)", Self.file("/work/proj/src/Foo.swift", 42)),
            ("  src/Foo.swift \n", Self.file("/work/proj/src/Foo.swift")),
            // trailing punctuation
            ("src/Foo.swift.", Self.file("/work/proj/src/Foo.swift")),
            ("src/Foo.swift,", Self.file("/work/proj/src/Foo.swift")),
            ("src/Foo.swift;", Self.file("/work/proj/src/Foo.swift")),
            ("src/Foo.swift:", Self.file("/work/proj/src/Foo.swift")),
            ("src/Foo.swift:42.", Self.file("/work/proj/src/Foo.swift", 42)),
            ("src/Foo.swift)", Self.file("/work/proj/src/Foo.swift")),            // unbalanced ")" is stripped
            ("a(1).md", Self.file("/work/proj/a(1).md")),                           // balanced ")" is kept
            // empty
            ("", .ignored(.empty)), ("   ", .ignored(.empty)), ("()", .ignored(.empty)), ("\"\"", .ignored(.empty)),
        ]
        for (raw, want) in rows { #expect(Self.resolve(raw) == want, "\(raw.debugDescription)") }
    }
    @Test func fileNamedWithSuffixShapeWinsButStrippedFormIsTheFallback() {
        let both = Self.probe(["/work/proj/y": .regular, "/work/proj/y:12": .regular])
        #expect(Self.resolve("y:12", both) == Self.file("/work/proj/y:12"), "with-suffix first")
        let only = Self.probe(["/work/proj/z": .regular])
        #expect(Self.resolve("z:12", only) == Self.file("/work/proj/z", 12), "then without")
    }
    @Test func diffPrefixesOnlyWhenPlainPathMissing() {
        #expect(Self.resolve("a/src/Foo.swift") == Self.file("/work/proj/src/Foo.swift"), "a/ stripped: plain missing, stripped exists")
        #expect(Self.resolve("b/src/Foo.swift") == Self.file("/work/proj/src/Foo.swift"))
        #expect(Self.resolve("b/src/Foo.swift:7") == Self.file("/work/proj/src/Foo.swift", 7))
        let plain = Self.probe(["/work/proj/a/src/Foo.swift": .regular])
        #expect(Self.resolve("a/src/Foo.swift", plain) == Self.file("/work/proj/a/src/Foo.swift"), "plain path wins when it exists")
        #expect(Self.resolve("a/nothing/here.swift") == .ignored(.notFound), "stripping is existence-guarded")
        #expect(Self.resolve("c/src/Foo.swift") == .ignored(.notFound), "only a/ and b/ are diff prefixes")
    }
    @Test func tooLongAndBoundary() {
        #expect(Self.resolve(String(repeating: "a", count: 4097)) == .ignored(.tooLong))
        #expect(Self.resolve("/" + String(repeating: "a", count: 4095)) == .ignored(.notFound), "4096 bytes is not too long")
        #expect(Self.resolve("https://example.com/" + String(repeating: "a", count: 5000)) == .ignored(.tooLong), "URLs too")
        // bytes, not characters: 1400 x 3-byte characters = 4200 bytes
        #expect(Self.resolve(String(repeating: "日", count: 1400)) == .ignored(.tooLong))
    }
    @Test func httpAndHttpsGoToBrowser() throws {
        #expect(Self.resolve("https://example.com/a?b=c") == .web(try #require(URL(string: "https://example.com/a?b=c"))))
        #expect(Self.resolve("http://localhost:3000/x") == .web(try #require(URL(string: "http://localhost:3000/x"))))
        if case .web(let u) = Self.resolve("HTTPS://Example.com/x") { #expect(u.scheme?.lowercased() == "https") } else { Issue.record("scheme is case-insensitive") }
        #expect(Self.resolve("(https://example.com)") == .web(try #require(URL(string: "https://example.com"))), "wrapping removed first")
        #expect(Self.resolve("https://example.com/a.") == .web(try #require(URL(string: "https://example.com/a"))), "trailing dot removed")
        #expect(Self.resolve("https://en.wikipedia.org/wiki/Foo_(bar)") == .web(try #require(URL(string: "https://en.wikipedia.org/wiki/Foo_(bar)"))),
                "balanced paren belongs to the URL")
        if case .web = Self.resolve("https://") { Issue.record("https:// without a host must not be a web link") }
    }
    @Test func otherSchemesIgnored() {
        for raw in ["mailto:a@b.co", "ssh://git@host/x", "javascript:alert(1)", "JavaScript:alert(1)", "data:text/html,<b>x</b>",
                    "vscode://file/work/proj/PLAN.md", "ftp://host/file", "x-apple.systempreferences:com.apple.x", "tel:+123"] {
            #expect(Self.resolve(raw) == .ignored(.unsupportedScheme), "\(raw)")
        }
    }
    @Test func fileURLEdgeCases() {
        if case .file = Self.resolve("file://otherhost/work/proj/PLAN.md") { Issue.record("a file:// URL with a remote host must not open") }
        #expect(Self.resolve("file:///work/proj/missing.md") == .ignored(.notFound))
    }
    @Test func windowsPathIsNotSpecial() {
        #expect(Self.resolve(#"C:\Users\x\a.md"#) == .ignored(.notFound), "no such feature: a relative path that does not exist, not a scheme")
    }
    @Test func directoryIgnored() {
        #expect(Self.resolve("src") == .ignored(.notRegularFile))
        #expect(Self.resolve("src/") == .ignored(.notRegularFile))
        #expect(Self.resolve("~") == .ignored(.notRegularFile))
        #expect(Self.resolve("~/") == .ignored(.notRegularFile))
        #expect(Self.resolve("dev.sock") == .ignored(.notRegularFile), "other (socket, fifo, device)")
    }
    @Test func missingIgnored() {
        #expect(Self.resolve("nope.md") == .ignored(.notFound))
        #expect(Self.resolve("/etc/hosts") == .ignored(.notFound), "the fake probe, not the disk, decides")
    }
    @Test func symlinkResolvesToCanonical() {
        let p = Self.probe(links: ["/work/proj/link.md": "/work/real/target.md", "/work/proj/dirlink": "/work/real/dir"])
        #expect(Self.resolve("link.md", p) == Self.file("/work/real/target.md"), "the canonical path is the grant key")
        #expect(Self.resolve("link.md:9", p) == Self.file("/work/real/target.md", 9))
        #expect(Self.resolve("dirlink", p) == .ignored(.notRegularFile), "symlink to a directory")
        let dangling = Self.probe(links: ["/work/proj/dead.md": "/work/gone.md"])
        #expect(Self.resolve("dead.md", dangling) == .ignored(.notFound))
    }
    @Test func relativeToDocumentDirectory() {
        // links inside a document resolve with cwd = dirname(doc)
        #expect(Self.resolve("ipc.md", cwd: "/work/proj/docs") == Self.file("/work/proj/docs/ipc.md"))
        #expect(Self.resolve("../README.md", cwd: "/work/proj/docs") == Self.file("/work/proj/README.md"))
        #expect(Self.resolve("ipc.md") == .ignored(.notFound), "against the session cwd it is not there")
    }
    @Test func fragmentOnFileLinkOpensTheFile() {
        // AMBIGUOUS (M6-test-notes): contract example `docs/contracts/ipc.md#wire`; stricter reading = the fragment is dropped, the file opens.
        #expect(Self.resolve("docs/ipc.md#wire") == Self.file("/work/proj/docs/ipc.md"))
    }
    @Test func neverTouchesRealDiskInTests() {
        // /etc/hosts and the real home exist on this machine; the resolver must only ask the injected probe
        #expect(Self.resolve("/etc/hosts") == .ignored(.notFound))
        #expect(Self.resolve("~/.zshrc") == .ignored(.notFound))
        let spy = SpyProbe()
        _ = LinkResolver.resolve("src/Foo.swift:42", cwd: Self.cwd, home: Self.home, files: spy)
        #expect(spy.asked >= 1, "the resolver must consult its FileProbing")
    }
    final class SpyProbe: FileProbing, @unchecked Sendable {
        private let lock = NSLock(); private var n = 0
        var asked: Int { lock.lock(); defer { lock.unlock() }; return n }
        func kind(atPath: String) -> FileProbeKind { lock.lock(); n += 1; lock.unlock(); return .missing }
        func realpath(_ path: String) -> String? { lock.lock(); n += 1; lock.unlock(); return nil }
    }
}
