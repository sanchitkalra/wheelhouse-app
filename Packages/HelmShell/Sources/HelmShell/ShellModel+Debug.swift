#if DEBUG
import Foundation
import HelmCore
import os

private let log = Logger(subsystem: "app.helm", category: "debug")

extension ShellModel {
    /// Debug menu: deletes only the rows "Load sample data" inserts.
    public func removeSampleData() {
        do { let n = try store?.removeSampleData() ?? 0; log.info("removed \(n) sample rows") }
        catch { log.error("removeSampleData failed: \(error.localizedDescription, privacy: .public)") }
        refresh()
    }
}
#endif
