import Testing
import Foundation
import UniformTypeIdentifiers
@testable import WheelhouseReader

// docs/contracts/m6.md 3.4 / R11: executables are revealed, never launched.
@Suite struct DefaultAppPolicyTests {
    static func act(_ path: String, _ uti: UTType? = nil) -> DefaultAppPolicy.Action { DefaultAppPolicy.action(forPath: path, uti: uti) }

    @Test func tableByExtension() {
        for p in ["/x/a.pdf", "/x/a.zip", "/x/a.png", "/x/a.docx", "/x/a.mp4", "/x/a.txt", "/x/a.json"] { #expect(Self.act(p) == .open, "\(p)") }
        for p in ["/x/run.sh", "/x/run.command", "/x/run.terminal", "/x/Foo.app", "/x/a.pkg", "/x/a.dmg", "/x/a.jar", "/x/a.workflow", "/x/a.scpt"] {
            #expect(Self.act(p) == .reveal, "\(p)")
        }
    }
    @Test func extensionMatchIsCaseInsensitive() {
        #expect(Self.act("/x/RUN.COMMAND") == .reveal)
        #expect(Self.act("/x/A.PKG") == .reveal)
        #expect(Self.act("/x/A.PDF") == .open)
    }
    @Test func extensionIsExactNotSubstring() {
        #expect(Self.act("/x/app.txt") == .open, "'app' in the stem")
        #expect(Self.act("/x/notes.command.txt") == .open, "only the last extension counts")
        #expect(Self.act("/x/a.jarx") == .open)
    }
    @Test func tableByType() {
        for t in [UTType.unixExecutable, .application, .shellScript, .script, .package, .bundle, .executable] {
            #expect(Self.act("/x/thing", t) == .reveal, "\(t.identifier)")
        }
        for t in [UTType.pdf, .png, .zip, .plainText, .json, .swiftSource] { #expect(Self.act("/x/thing.doc", t) == .open, "\(t.identifier)") }
    }
    @Test func executableBitWithoutDocumentTypeIsRevealed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-policy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bin = dir.appendingPathComponent("tool"), plain = dir.appendingPathComponent("data"), pdf = dir.appendingPathComponent("doc.pdf")
        for u in [bin, plain, pdf] { try Data("x".utf8).write(to: u) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pdf.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plain.path)
        #expect(Self.act(bin.path) == .reveal, "execute bit, no recognised document type")
        #expect(Self.act(plain.path) == .open, "no execute bit, unknown type")
        #expect(Self.act(pdf.path, .pdf) == .open, "a recognised document type with a stray execute bit is still a document")
    }
    @Test func missingFileDoesNotCrash() { _ = Self.act("/definitely/not/here/file") }
}
