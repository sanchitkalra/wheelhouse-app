import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md section 7: exact copy, and suggestions.
@Suite struct GitWorktreeErrorCopyTests {
    @Test func messagesMatchContractCopy() {
        typealias E = GitWorktreeError
        #expect(E.repoMissing(path: "/p").message == "/p doesn't exist anymore.")
        #expect(E.notAGitRepo(path: "/p").message == "/p isn't inside a Git repository.")
        #expect(E.emptyRepo.message == "This repository has no commits yet. Make an initial commit first.")
        #expect(E.invalidBranchName("a..b").message == "\"a..b\" isn't a valid branch name.")
        #expect(E.baseBranchMissing("dev").message == "Base branch \"dev\" doesn't exist.")
        #expect(E.branchExists("feat").message == "A branch named \"feat\" already exists.")
        #expect(E.branchCheckedOut(branch: "feat", path: "/w").message == "Branch \"feat\" is already checked out at /w.")
        #expect(E.pathExists("/w").message == "/w already exists. Pick another folder name.")
        #expect(E.dirtyTree(path: "/w").message == "/w has uncommitted changes. Commit or stash them first.")
        #expect(E.gitNotFound.message == "Git isn't installed. Run xcode-select --install, then try again.")
        #expect(E.gitFailed(stderr: "fatal: x\nmore").message == "Git failed: fatal: x")
    }

    @Test func pathNotWritableNamesParentFolder() {
        // ambiguity: payload may be the target or its parent; either way the copy must end in "Pick another location."
        let m = GitWorktreeError.pathNotWritable("/a/b/c").message
        #expect(m.hasPrefix("Can't write to /a/b") && m.hasSuffix(". Pick another location."))
    }

    @Test func suggestionsOnlyForBranchAndPathExists() {
        #expect(GitWorktreeError.branchExists("feat").suggestion == "feat-2")
        #expect(GitWorktreeError.emptyRepo.suggestion == nil)
        #expect(GitWorktreeError.dirtyTree(path: "/w").suggestion == nil)
        #expect(GitWorktreeError.gitNotFound.suggestion == nil)
    }

    @Test func pathExistsSuggestionSkipsTakenSuffixes() throws {
        let r = TempRepo.make()
        let base = r.sibling("repo-feat")
        for p in [base, base + "-2"] { try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true) }
        #expect(GitWorktreeError.pathExists(base).suggestion == base + "-3")
        #expect(GitWorktreeError.pathExists(r.sibling("free-nonexistent")).suggestion == r.sibling("free-nonexistent") + "-2")
    }
}
