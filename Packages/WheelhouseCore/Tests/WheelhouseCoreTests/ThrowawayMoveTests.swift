import Foundation
import Testing
import GRDB
@testable import WheelhouseCore

// docs/contracts/mt.md T9: moveSession is a re-parent only.

@Suite struct ThrowawayMoveTests {
    /// r1: throwaway (s1 top-level, c1 child of s1, s2 top-level), live p1, archived pa; r2: live q1; p1 has real session rs.
    func rig() throws -> WheelhouseStore {
        let s = try twStore()
        try s.ensureThrowaway(repoId: "r1", now: T0)
        try addProjectRow(s, "p1", repo: "r1", active: T0 + 10); try addProjectRow(s, "pa", repo: "r1", status: .archived)
        try addProjectRow(s, "q1", repo: "r2")
        for (id, parent) in [("s1", nil), ("c1", "s1"), ("s2", nil)] as [(String, String?)] {
            try s.insert(Session(id: id, projectId: "throwaway:r1", title: id, cwd: "/code/pay", parentSessionId: parent, startedAt: T0 + 1))
        }
        try s.insert(Session(id: "rs", projectId: "p1", title: "rs", cwd: "/code/pay-p1", startedAt: T0 + 1))
        try s.insert(Session(id: "rc", projectId: "p1", title: "rc", cwd: "/code/pay-p1", parentSessionId: "rs", startedAt: T0 + 1))
        return s
    }
    func pid(_ s: WheelhouseStore, _ id: String) throws -> String? { try s.session(id: id)?.projectId }
    func sessionsDump(_ s: WheelhouseStore) throws -> [String] { try twDump(s, "sessions") }

    @Test func moveReparentsTreeAndBumpsTarget() throws {
        let s = try rig()
        try s.moveSession(id: "s1", toProject: "p1", now: T0 + 500)
        #expect(try pid(s, "s1") == "p1" && pid(s, "c1") == "p1", "session and descendants")
        #expect(try pid(s, "s2") == "throwaway:r1", "siblings stay")
        #expect(try s.project(id: "p1")?.lastActiveAt == T0 + 500)
        #expect(try s.project(id: "throwaway:r1")?.status == .live, "the throwaway row stays")
    }

    @Test func moveKeepsCwd() throws {
        let s = try rig()
        try s.moveSession(id: "s1", toProject: "p1", now: T0 + 500)
        #expect(try s.session(id: "s1")?.cwd == "/code/pay" && s.session(id: "c1")?.cwd == "/code/pay")
    }

    @Test func moveRejectsOtherRepo() throws {
        let s = try rig(); let before = try sessionsDump(s)
        #expect(throws: MoveSessionError.wrongRepo) { try s.moveSession(id: "s1", toProject: "q1", now: T0 + 500) }
        #expect(try sessionsDump(s) == before)
    }

    @Test func moveRejectsArchivedAndThrowawayTargets() throws {
        let s = try rig(); let before = try sessionsDump(s)
        #expect(throws: MoveSessionError.targetNotLive) { try s.moveSession(id: "s1", toProject: "pa", now: T0 + 500) }
        #expect(throws: MoveSessionError.targetIsThrowaway) { try s.moveSession(id: "s1", toProject: "throwaway:r1", now: T0 + 500) }
        #expect(try sessionsDump(s) == before)
        #expect(try s.project(id: "p1")?.lastActiveAt == T0 + 10, "a refused move does not bump anything")
    }

    @Test func moveRejectsRealProjectSession() throws {
        let s = try rig()
        try addProjectRow(s, "p2", repo: "r1")
        #expect(throws: MoveSessionError.notInThrowaway) { try s.moveSession(id: "rs", toProject: "p2", now: T0 + 500) }
        #expect(try pid(s, "rs") == "p1" && pid(s, "rc") == "p1")
    }

    @Test func moveRejectsChildSession() throws {
        let s = try rig(); let before = try sessionsDump(s)
        #expect(throws: MoveSessionError.notTopLevel) { try s.moveSession(id: "c1", toProject: "p1", now: T0 + 500) }
        #expect(try sessionsDump(s) == before)
    }
}
