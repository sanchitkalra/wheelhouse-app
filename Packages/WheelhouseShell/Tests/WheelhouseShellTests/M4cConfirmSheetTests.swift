import Testing
import SwiftUI
import AppKit
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

/// M4c C2(a): DestructiveButtonStyle legibility + ConfirmSheet snapshots. Key defaults (Cancel = ↩ on destructive, confirm = ↩ on Archive)
/// are SwiftUI .keyboardShortcut modifiers; synthetic key equivalents on an off-screen NSWindow do not reach them, so they are not asserted here.
@MainActor
struct M4cConfirmSheetTests {
    // MARK: contrast (real Theme tokens)
    @Test(arguments: [("dark", Theme.dark), ("light", Theme.light)])
    func destructiveConfirmLabelMeetsWCAGAA(name: String, theme: Theme) {
        #expect(DestructiveButtonStyle.contrast(theme) >= 4.5, "destructive confirm contrast in \(name)")
        #expect(DestructiveButtonStyle.contrast(theme) == theme.terminal.contrast(on: theme.error))   // what the style actually paints
    }

    // MARK: snapshots
    @Test(arguments: [(ColorScheme.dark, "confirm-sheet-dark.png"), (ColorScheme.light, "confirm-sheet-light.png")])
    func renderConfirmSheet(scheme: ColorScheme, file: String) throws {
        let png = try render(scheme)
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(file))
        #expect(png.count > 10_000)
    }
    @Test func lightAndDarkRendersDiffer() throws {
        #expect(try render(.dark) != render(.light))
    }
    private func render(_ scheme: ColorScheme) throws -> Data {
        let v = VStack(spacing: 16) {
            ConfirmSheet(title: "Remove “Claude Code 2”?", message: "This deletes its history, including any sub-sessions.", confirmTitle: "Remove",
                         destructive: true, onCancel: {}, onConfirm: {})
            ConfirmSheet(title: "Archive Bio-KYC retry flow?", message: "2 open sessions will be closed.", confirmTitle: "Archive",
                         destructive: false, onCancel: {}, onConfirm: {})
        }
        return try WheelhouseSnapshot.render(v, size: CGSize(width: 480, height: 420), scheme: scheme)
    }
}
