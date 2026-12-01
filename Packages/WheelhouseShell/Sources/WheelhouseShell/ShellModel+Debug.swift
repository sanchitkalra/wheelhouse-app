#if DEBUG
import Foundation
import WheelhouseCore
import os

private let log = Logger(subsystem: "app.wheelhouse", category: "debug")

extension ShellModel {
    /// Debug menu: deletes only the rows "Load sample data" inserts.
    public func removeSampleData() {
        do { let n = try store?.removeSampleData() ?? 0; log.info("removed \(n) sample rows") }
        catch { log.error("removeSampleData failed: \(error.localizedDescription, privacy: .public)") }
        refresh()
    }
}
#endif
