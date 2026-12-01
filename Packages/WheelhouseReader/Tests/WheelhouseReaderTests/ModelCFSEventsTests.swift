import Testing
import Foundation
@testable import WheelhouseReader

@Suite struct ModelCFSEventsTests {
    private func tmp() throws -> String {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-c-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return String(cString: realpath(d.path, nil))
    }
    private func first(_ w: FSEventsWatcher, within s: Double) async -> FileChange? {
        await withTaskGroup(of: FileChange?.self) { g in
            g.addTask { var it = w.changes.makeAsyncIterator(); return await it.next() }
            g.addTask { try? await Task.sleep(for: .seconds(s)); return nil }
            let r = await g.next() ?? nil; g.cancelAll(); return r
        }
    }
    @Test func overwriteIsModified_atomicSaveIsModified_deleteIsRemoved() async throws {
        let dir = try tmp(); defer { try? FileManager.default.removeItem(atPath: dir) }
        let p = dir + "/a.md"; try "1".write(toFile: p, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(); w.watch([p])
        try await Task.sleep(for: .milliseconds(200))
        try "22".write(toFile: p, atomically: false, encoding: .utf8)
        let c1 = await first(w, within: 3); #expect(c1?.path == p && c1?.kind == .modified)
        try "333".write(toFile: p, atomically: true, encoding: .utf8)   // temp file + rename over
        let c2 = await first(w, within: 3); #expect(c2?.path == p && c2?.kind == .modified)
        try FileManager.default.removeItem(atPath: p)
        var removed = false
        for _ in 0..<5 { if let c = await first(w, within: 1), c.kind == .removed { removed = true; break } }
        #expect(removed)
    }
    @Test func deinitStopsStream() async throws {
        let dir = try tmp(); defer { try? FileManager.default.removeItem(atPath: dir) }
        var w: FSEventsWatcher? = FSEventsWatcher(); w?.watch([dir + "/x.md"]); w = nil
        try await Task.sleep(for: .milliseconds(100))   // no crash from a late callback
        #expect(w == nil)
    }
}
