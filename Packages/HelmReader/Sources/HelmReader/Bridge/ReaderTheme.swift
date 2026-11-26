import HelmUI

public enum ReaderTheme {
    /// HelmUI tokens -> CSS custom properties (contract 6.2). TODO(owner B): the stub sends the scheme only, no vars.
    public static func make(_ theme: Theme) -> ThemePayload {
        ThemePayload(scheme: theme == .light ? "light" : "dark", vars: [:])
    }
}
