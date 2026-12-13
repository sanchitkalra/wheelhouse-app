import Foundation

/// The app's updater (Sparkle lives in the app target; the shell only sees this protocol). docs/contracts/release.md.
@MainActor public protocol UpdateChecking: AnyObject {
    var automaticChecks: Bool { get set }
    func checkForUpdates()
}

/// Wording for the "agents are running" confirmation before an update relaunches the app.
public enum UpdateWarning {
    /// nil = nothing is running, relaunch without asking.
    public static func message(running: Int) -> String? {
        guard running > 0 else { return nil }
        let who = running == 1 ? "1 agent is" : "\(running) agents are"
        return "\(who) running. Installing quits Wheelhouse and closes their tabs; they come back as \u{201C}Not running\u{201D} with Resume."
    }
    public static let installAnyway = "Install anyway", later = "Later"   // Later: the update installs when you next quit
    public static let badgeLabel = "Update available"
}
