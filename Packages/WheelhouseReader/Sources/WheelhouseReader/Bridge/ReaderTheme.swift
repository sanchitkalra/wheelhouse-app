import AppKit
import WheelhouseUI

public enum ReaderTheme {
    /// WheelhouseUI tokens -> CSS custom properties (contract 6.2). The only colour source for the web layer; CSS/JS use `var(--...)` only.
    public static func make(_ theme: Theme) -> ThemePayload {
        func c(_ t: Tok) -> String {
            t.alpha >= 1 ? t.hex : "rgba(\((t.rgb >> 16) & 255), \((t.rgb >> 8) & 255), \(t.rgb & 255), \(t.alpha))"
        }
        let vars: [String: String] = [
            "--bg": c(theme.reader), "--text": c(theme.text), "--secondary": c(theme.secondary), "--muted": c(theme.muted),
            "--border": c(theme.border), "--border-strong": c(theme.borderStrong),
            "--code-bg": c(theme.panel), "--selection": c(theme.selected),
            "--link": c(theme.text),                       // text + underline, never accent (accent = needs-you)
            "--syn-keyword": c(theme.synKeyword), "--syn-string": c(theme.synString), "--syn-number": c(theme.synNumber),
            "--syn-comment": c(theme.synComment), "--syn-type": c(theme.synType),
            "--diff-add-bg": c(theme.diffAddBg), "--diff-del-bg": c(theme.diffDelBg),
            "--diff-add-fg": c(theme.diffAddFg), "--diff-del-fg": c(theme.diffDelFg),
            "--font-ui": "-apple-system, system-ui, sans-serif",
            "--font-mono": "\"\(Fonts.monoFamily)\", ui-monospace, monospace",
            "--measure": "none",                           // show.measure overrides (600px in focus/full markdown)
        ]
        return ThemePayload(scheme: theme == .light ? "light" : "dark", vars: vars)
    }

    /// Both web views take their appearance from the Wheelhouse theme, not the OS, so `prefers-color-scheme` follows the reader.
    public static func appearance(for scheme: String) -> NSAppearance? {
        NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
    }
}
