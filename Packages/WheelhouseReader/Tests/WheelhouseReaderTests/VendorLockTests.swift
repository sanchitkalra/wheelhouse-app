import Testing
import Foundation
import CryptoKit
@testable import WheelhouseReader

// docs/contracts/m6.md 1 / 9: vendored markdown-it + highlight.js are pinned and hashed; nothing else is vendored.
@Suite struct VendorLockTests {
    static var vendorDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WheelhouseReader/Resources/web/vendor")
    }
    struct Row { var name: String, version: String, sha: String }
    static func rows() throws -> [Row] {
        try String(contentsOf: vendorDir.appendingPathComponent("vendor.lock"), encoding: .utf8).split(separator: "\n")
            .filter { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { l in let p = l.split(separator: " ").map(String.init); return Row(name: p[0], version: p[1], sha: p[2]) }
    }
    static func sha(_ name: String) throws -> String {
        SHA256.hash(data: try Data(contentsOf: vendorDir.appendingPathComponent(name))).map { String(format: "%02x", $0) }.joined()
    }
    @Test func hashesMatchTheLock() throws {
        let rows = try Self.rows()
        #expect(Set(rows.map(\.name)).isSuperset(of: ["markdown-it.min.js", "highlight.min.js"]))
        for r in rows { #expect(try Self.sha(r.name) == r.sha, "\(r.name) drifted from vendor.lock") }
    }
    @Test func bothLibrariesAreHashedAndPinned() throws {
        let rows = try Self.rows()
        let md = try #require(rows.first { $0.name == "markdown-it.min.js" }), hl = try #require(rows.first { $0.name == "highlight.min.js" })
        #expect(md.version.hasPrefix("14."), "markdown-it 14.x (answers 2026-11-26), got \(md.version)")
        #expect(hl.version.hasPrefix("11."), "highlight.js 11.x, got \(hl.version)")
        #expect(md.sha.count == 64 && hl.sha.count == 64 && md.sha.allSatisfy(\.isHexDigit))
    }
    @Test func licencesPresent() throws {
        for n in ["LICENSE-markdown-it", "LICENSE-highlightjs"] {
            let t = try String(contentsOf: Self.vendorDir.appendingPathComponent(n), encoding: .utf8)
            #expect(t.count > 200 && t.lowercased().contains("license") || t.contains("Permission"), "\(n)")
        }
    }
    @Test func theLibrariesReportTheirPinnedVersion() throws {
        let rows = try Self.rows()
        let md = try String(contentsOf: Self.vendorDir.appendingPathComponent("markdown-it.min.js"), encoding: .utf8)
        let hl = try String(contentsOf: Self.vendorDir.appendingPathComponent("highlight.min.js"), encoding: .utf8)
        #expect(md.contains(try #require(rows.first { $0.name == "markdown-it.min.js" }).version), "banner names the pinned version")
        #expect(hl.contains(try #require(rows.first { $0.name == "highlight.min.js" }).version))
    }
    @Test func nothingElseIsVendored() throws {
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: Self.vendorDir.path))
        #expect(files == ["markdown-it.min.js", "highlight.min.js", "LICENSE-markdown-it", "LICENSE-highlightjs", "vendor.lock"],
                "only the approved libraries: \(files.sorted())")
    }
    @Test func noStockHighlightThemeShips() throws {
        let dir = Self.vendorDir.deletingLastPathComponent()
        let all = (FileManager.default.enumerator(atPath: dir.path)?.allObjects as? [String]) ?? []
        #expect(!all.contains { $0.lowercased().contains("github") && $0.hasSuffix(".css") } && !all.contains { $0.hasSuffix(".min.css") }, "our CSS maps hljs classes to WheelhouseUI tokens")
    }
}
