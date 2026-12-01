import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md "Doc detection". Filesystem existence only. Ambiguity: detect(...) returns [DocLink].
@Suite struct ProjectDocsTests {
    private func tmp() -> String {
        let d = realPath(FileManager.default.temporaryDirectory.path) + "/wheelhouse-docs-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }
    private func touch(_ root: String, _ rel: String) {
        let p = root + "/" + rel
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data("x".utf8))
    }
    private func plan(_ root: String, planPath: String? = nil) -> DocLink? {
        ProjectDocs.detect(worktreeRoot: root, slug: "kyc-retry", branch: "kyc-retry-backoff", planPath: planPath).first { $0.kind == .plan }
    }
    private func adrs(_ root: String, slug: String = "kyc-retry", branch: String = "kyc-retry-backoff") -> [DocLink] {
        ProjectDocs.detect(worktreeRoot: root, slug: slug, branch: branch, planPath: nil).filter { $0.kind == .adr }
    }

    @Test func planDetectionOrderAndPlanPathOverride() throws {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        touch(root, "plans/kyc-retry.md")
        #expect(plan(root)?.path == root + "/plans/kyc-retry.md" && plan(root)?.label == "kyc-retry.md")
        touch(root, "docs/plans/kyc-retry-backoff.md")
        #expect(plan(root)?.path == root + "/docs/plans/kyc-retry-backoff.md")
        touch(root, "docs/plans/kyc-retry.md")
        #expect(plan(root)?.path == root + "/docs/plans/kyc-retry.md")
        touch(root, "PLAN.md")
        #expect(plan(root)?.path == root + "/PLAN.md" && plan(root)?.label == "PLAN.md")
        // override: relative resolves against the worktree root, wins over PLAN.md
        touch(root, "notes/mine.md")
        let rel = plan(root, planPath: "notes/mine.md")
        #expect(rel?.path == root + "/notes/mine.md" && rel?.label == "mine.md")
        // absolute override
        let other = tmp(); defer { try? FileManager.default.removeItem(atPath: other) }
        touch(other, "abs.md")
        #expect(plan(root, planPath: other + "/abs.md")?.path == other + "/abs.md")
        // override that does not exist falls back to the search order
        #expect(plan(root, planPath: "notes/missing.md")?.path == root + "/PLAN.md")
    }

    @Test func planDocIsOnlyOnePlanLink() {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        for f in ["PLAN.md", "docs/plans/kyc-retry.md", "plans/kyc-retry.md"] { touch(root, f) }
        #expect(ProjectDocs.detect(worktreeRoot: root, slug: "kyc-retry", branch: "b", planPath: nil).filter { $0.kind == .plan }.count == 1)
    }

    @Test func adrDetectionMatchesSlugAndBranchMax2() {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        for f in ["0007-kyc-retry.md", "0012-Kyc-Retry-backoff.md", "0020-kyc-retry-extra.md", "0003-unrelated.md"] { touch(root, "docs/adr/" + f) }
        let got = adrs(root)
        #expect(got.count == 2)
        #expect(got.allSatisfy { $0.label.hasPrefix("ADR ") && $0.path.hasPrefix(root + "/docs/adr/") && !$0.path.contains("unrelated") })
        #expect(got.allSatisfy { $0.kind == .adr })
    }

    @Test func adrMatchesByBranchWhenSlugDoesNot() {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        touch(root, "docs/decisions/0004-kyc-retry-backoff.md"); touch(root, "docs/decisions/0005-other.md")
        let got = adrs(root, slug: "bio-kyc", branch: "kyc-retry-backoff")
        #expect(got.map(\.label) == ["ADR 0004"])
    }

    @Test func adrLabelsUseLeadingDigitsElseStem() {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        touch(root, "adr/12-kyc-retry.md"); touch(root, "adr/KYC-Retry.md")
        #expect(Set(adrs(root).map(\.label)) == ["ADR 12", "KYC-Retry"])
    }

    @Test func adrOnlyFirstExistingDirectoryIsSearched() {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        try? FileManager.default.createDirectory(atPath: root + "/docs/adr", withIntermediateDirectories: true)   // exists, no match
        touch(root, "docs/adrs/0001-kyc-retry.md")
        #expect(adrs(root).isEmpty)
    }

    @Test func noDocsReturnsEmpty() {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        touch(root, "README.md"); touch(root, "docs/adr/0001-unrelated.md")
        #expect(ProjectDocs.detect(worktreeRoot: root, slug: "kyc-retry", branch: "kyc-retry-backoff", planPath: nil).isEmpty)
        #expect(ProjectDocs.detect(worktreeRoot: root + "/does-not-exist", slug: "s", branch: "b", planPath: nil).isEmpty)
    }

    @Test func detectionNeverReadsContents() {
        let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
        touch(root, "PLAN.md")
        chmod(root + "/PLAN.md", 0o000)
        defer { chmod(root + "/PLAN.md", 0o644) }
        #expect(plan(root)?.label == "PLAN.md")
    }
}
