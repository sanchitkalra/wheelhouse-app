import Foundation

/// Text typed into a terminal for dropped files (what Terminal.app, iTerm2 and Warp do): each path backslash-escaped for the
/// shell, separated by spaces, with a trailing space. Never a newline: a drop must not run anything.
public enum DropText {
    private static let safe = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_@%+=:,./-")

    public static func escaped(_ path: String) -> String {
        // control characters (newline, tab, ...) can never be typed safely: drop them rather than pass them to the shell
        path.unicodeScalars.filter { !($0.value < 32 || $0.value == 127) }
            .map { safe.contains(Character($0)) ? String($0) : "\\" + String($0) }.joined()
    }
    public static func text(forPaths paths: [String]) -> String {
        let parts = paths.map(escaped).filter { !$0.isEmpty }
        return parts.isEmpty ? "" : parts.joined(separator: " ") + " "
    }
}
