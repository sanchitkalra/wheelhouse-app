import Testing
@testable import WheelhouseCore

@Suite struct WorktreeNamingTests {
    @Test func slugFoldsDiacriticsAndPunctuation() {
        #expect(WorktreeNaming.slug("Bio-KYC retry flow") == "bio-kyc-retry-flow")
        #expect(WorktreeNaming.slug("Café Ünïcode  --  résumé!") == "cafe-unicode-resume")
        #expect(WorktreeNaming.slug("  ///Fix: flaky OTP (callback)///  ") == "fix-flaky-otp-callback")
        #expect(WorktreeNaming.slug("a___b...c") == "a-b-c")
        #expect(WorktreeNaming.slug("Already-slugged-123") == "already-slugged-123")
    }
    @Test func slugCapsAtFortyWithoutTrailingDash() {
        let long = String(repeating: "a", count: 60)
        #expect(WorktreeNaming.slug(long) == String(repeating: "a", count: 40))
        // the cut lands right after a dash: 39 letters, space, more letters -> trailing "-" trimmed after the cut
        let s = WorktreeNaming.slug(String(repeating: "a", count: 39) + " " + String(repeating: "b", count: 20))
        #expect(s == String(repeating: "a", count: 39))
        #expect(!s.hasSuffix("-") && s.count <= 40)
        #expect(WorktreeNaming.slug(String(repeating: "ab ", count: 30)).count <= 40)
    }
    @Test func slugOfEmptyIsProject() {
        #expect(WorktreeNaming.slug("") == "project")
        #expect(WorktreeNaming.slug("   ") == "project")
        #expect(WorktreeNaming.slug("!!!---???") == "project")
        #expect(WorktreeNaming.slug("日本語") == "project")
    }
    @Test func branchEqualsSlugWithoutPrefix() {
        #expect(WorktreeNaming.branch(forName: "Bio-KYC retry flow") == "bio-kyc-retry-flow")
        #expect(WorktreeNaming.branch(forName: "") == "project")
    }
    @Test func worktreePathIsSiblingOfRepo() {
        #expect(WorktreeNaming.worktreePath(repoPath: "/Users/me/code/payments-service", slug: "kyc-retry")
                == "/Users/me/code/payments-service-kyc-retry")
        #expect(WorktreeNaming.worktreePath(repoPath: "/code/repo", slug: "x") == "/code/repo-x")
    }
    @Test func deduplicatedAddsNumericSuffix() {
        #expect(WorktreeNaming.deduplicated("feat", taken: { _ in false }) == "feat")
        #expect(WorktreeNaming.deduplicated("feat", taken: { $0 == "feat" }) == "feat-2")
        #expect(WorktreeNaming.deduplicated("feat", taken: { ["feat", "feat-2", "feat-3"].contains($0) }) == "feat-4")
        #expect(WorktreeNaming.deduplicated("feat", taken: { $0 == "feat-2" }) == "feat")
    }
}
