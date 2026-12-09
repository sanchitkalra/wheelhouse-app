import XCTest
@testable import WheelhouseCore

final class ThrowawayCoreSanityTests: XCTestCase {
    func testEnsureIdempotentAndRefusals() async throws {
        let store = try WheelhouseStore(path: nil)
        let repo = try store.addRepo(path: "/code/r", name: "r", now: 1)
        let p = try store.ensureThrowaway(repoId: repo.id, now: 2)
        XCTAssertEqual(p.id, "throwaway:\(repo.id)")
        XCTAssertEqual(try store.ensureThrowaway(repoId: repo.id, now: 9), p)
        XCTAssertThrowsError(try store.archiveProject(id: p.id, now: 3)) { XCTAssertEqual($0 as? ProjectError, .reserved) }
        XCTAssertThrowsError(try store.renameProject(id: p.id, name: "x")) { XCTAssertEqual($0 as? ProjectError, .reserved) }
        let fake = FakeGitWorktree()
        fake.repos["/code/r"] = RepoInfo(path: "/code/r", name: "r")
        do { try await fake.removeWorktree(repoPath: "/code/r", worktreePath: "/code/r", deleteBranch: true); XCTFail() }
        catch { XCTAssertEqual(error as? GitWorktreeError, .mainWorktree(path: "/code/r")) }
        XCTAssertTrue(fake.calls.isEmpty)
        let svc = ProjectService(store: store, git: fake)
        do { try svc.archive(projectId: p.id); XCTFail() } catch { XCTAssertEqual(error as? ProjectError, .reserved) }
        _ = try await svc.ensureThrowaway(repoId: repo.id)
    }
}
