import AppKit
import WheelhouseShell

/// The only NSOpenPanel in the app (WHEELHOUSE_PLAN.md §4.1): one folder, no files, no multiple selection.
@MainActor
final class OpenPanelFolderPicker: FolderPicking {
    func pickFolder(message: String) async -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false; p.canCreateDirectories = false
        p.message = message; p.prompt = "Choose"
        return await withCheckedContinuation { c in
            p.begin { c.resume(returning: $0 == .OK ? p.url : nil) }
        }
    }
}
