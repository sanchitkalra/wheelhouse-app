import Foundation

/// Colours and font for Ghostty, passed in by the caller (WheelhouseTerminal does not import WheelhouseUI).
/// Hex strings like "#141517".
public struct TerminalTheme: Equatable, Sendable {
    public var fontFamily: String, fontSize: Double
    public var background: String, foreground: String, cursor: String, selection: String
    public init(fontFamily: String = "JetBrains Mono", fontSize: Double = 12.5,
                background: String = "#141517", foreground: String = "#e8e8ea",
                cursor: String = "#e8e8ea", selection: String = "#2c2d32") {
        self.fontFamily = fontFamily; self.fontSize = fontSize; self.background = background
        self.foreground = foreground; self.cursor = cursor; self.selection = selection
    }
    /// Wheelhouse-owned Ghostty config text; `~/.config/ghostty` is never read.
    var configText: String {
        """
        font-family = "\(fontFamily)"
        font-size = \(fontSize)
        background = \(background)
        foreground = \(foreground)
        cursor-color = \(cursor)
        selection-background = \(selection)
        window-padding-x = 8
        window-padding-y = 6
        confirm-close-surface = false
        wait-after-command = false
        macos-option-as-alt = true
        keybind = shift+enter=text:\\x1b\\r

        """
    }
}
