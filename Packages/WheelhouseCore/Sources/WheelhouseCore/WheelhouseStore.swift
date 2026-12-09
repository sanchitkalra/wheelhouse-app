import Foundation
import GRDB

public final class WheelhouseStore: Sendable {
    let db: DatabaseQueue

    /// nil = in-memory throwaway. Files use WAL + 5s busy timeout.
    public init(path: String?) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        if let path {
            config.busyMode = .timeout(5)
            db = try DatabaseQueue(path: path, configuration: config)
            try db.writeWithoutTransaction { try $0.execute(sql: "PRAGMA journal_mode = WAL") }
        } else {
            db = try DatabaseQueue(configuration: config)
        }
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { try $0.execute(sql: SchemaV1.sql) }
        try migrator.migrate(db)
    }

    public static func defaultPath() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("Wheelhouse", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("wheelhouse.sqlite").path
    }

    public func insert(_ r: Repo) throws { try db.write { try r.insert($0) } }
    public func insert(_ p: Project) throws { try db.write { try p.insert($0) } }
    public func insert(_ s: Session) throws { try db.write { try s.insert($0) } }
    public func insert(_ t: Todo) throws { try db.write { try t.insert($0) } }

    public func setSessionState(id: String, state: SessionState, reason: String?, at: Int) throws {
        try db.write { db in
            try db.execute(sql: "UPDATE sessions SET state = ?, state_reason = ?, last_event_at = ? WHERE id = ?",
                           arguments: [state.rawValue, reason, at, id])
            try db.execute(sql: "UPDATE projects SET last_active_at = ? WHERE id = (SELECT project_id FROM sessions WHERE id = ?)",
                           arguments: [at, id])
        }
    }

    public func setProjectStatus(id: String, _ s: ProjectStatus) throws {
        if s == .archived, Throwaway.isThrowaway(projectID: id) { throw ProjectError.reserved }
        try db.write { try $0.execute(sql: "UPDATE projects SET status = ? WHERE id = ?", arguments: [s.rawValue, id]) }
    }

    public func sidebarSnapshot(now: Int) throws -> SidebarSnapshot { try db.read { try Self.snapshot($0, now: now) } }

    public func observeSidebar(now: @escaping @Sendable () -> Int, _ onChange: @escaping @Sendable (SidebarSnapshot) -> Void) -> AnyObject {
        ValueObservation.tracking { try Self.snapshot($0, now: now()) }
            .start(in: db, onError: { _ in }, onChange: onChange)
    }
}
