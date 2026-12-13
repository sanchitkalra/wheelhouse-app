import AppKit
import Sparkle
import WheelhouseShell

/// Sparkle behind `UpdateChecking` (docs/contracts/release.md). Debug builds never start it. wheelhoused is a child of this process and
/// stops on terminate (DaemonSupervisor), so Sparkle's quit-and-relaunch restarts it from the new bundle's helpers.
@MainActor final class SparkleUpdater: NSObject, UpdateChecking, SPUUpdaterDelegate {
    private weak var model: ShellModel?
    private var controller: SPUStandardUpdaterController?

    init(model: ShellModel) {
        self.model = model
        super.init()
        #if DEBUG
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        #else
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        #endif
    }

    var automaticChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }
    func checkForUpdates() { controller?.checkForUpdates(nil) }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Task { @MainActor in model?.updateAvailable = true }
    }

    /// The user clicked Install: if agents are running ask first. Later = don't relaunch now (Sparkle installs it at the next normal quit).
    nonisolated func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock relaunch: @escaping () -> Void) -> Bool {
        nonisolated(unsafe) let go = relaunch
        Task { @MainActor in
            guard let text = UpdateWarning.message(running: model?.runningAgentCount ?? 0) else { go(); return }
            let a = NSAlert()
            a.messageText = "Install the update now?"; a.informativeText = text; a.alertStyle = .warning
            a.addButton(withTitle: UpdateWarning.later)          // first = default (↩): the safe choice
            a.addButton(withTitle: UpdateWarning.installAnyway)
            if a.runModal() == .alertSecondButtonReturn { go() }
        }
        return true
    }
}
