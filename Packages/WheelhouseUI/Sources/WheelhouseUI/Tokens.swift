import SwiftUI
import CoreText

/// One colour token: opaque `rgb` + `alpha`. The ONLY place colour literals live (WHEELHOUSE_PLAN.md §3.8).
public struct Tok: Sendable, Equatable {
    public let rgb: UInt32, alpha: Double
    init(_ rgb: UInt32, _ alpha: Double = 1) { self.rgb = rgb; self.alpha = alpha }
    public var color: Color {
        Color(.sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, opacity: alpha)
    }
    public var hex: String { String(format: "#%06x", rgb) }
    /// WCAG relative luminance of the (opaque) rgb.
    public var luminance: Double {
        func c(_ v: UInt32) -> Double { let s = Double(v) / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * c((rgb >> 16) & 255) + 0.7152 * c((rgb >> 8) & 255) + 0.0722 * c(rgb & 255)
    }
    public func contrast(on bg: Tok) -> Double {
        let a = luminance, b = bg.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

public struct Theme: Sendable, Equatable {
    public var chrome, bg, terminal, reader, panel, hover, selected, border, borderStrong: Tok
    public var text, secondary, muted, muted2: Tok
    public var accent, accentFg, accentBg, accentLine, working, error: Tok
    /// M6 reader syntax + diff tokens (accent is reserved for needs-you, so none of these use it). Default palette, contract 11.7.
    public var synKeyword, synString, synNumber, synComment, synType: Tok
    public var diffAddBg, diffDelBg, diffAddFg, diffDelFg: Tok

    public static let dark = Theme(
        chrome: Tok(0x1b1c1f), bg: Tok(0x1b1c1f), terminal: Tok(0x141517), reader: Tok(0x17181a), panel: Tok(0x202124),
        hover: Tok(0x27282c), selected: Tok(0x2c2d32), border: Tok(0x2a2b2f), borderStrong: Tok(0x37383d),
        text: Tok(0xe8e8ea), secondary: Tok(0xb6b8be), muted: Tok(0x969aa1), muted2: Tok(0x5f6269),
        accent: Tok(0xa593ff), accentFg: Tok(0xc6bbff), accentBg: Tok(0xa593ff, 0.11), accentLine: Tok(0xa593ff, 0.34),
        working: Tok(0x5cc4a6), error: Tok(0xf2777a),
        synKeyword: Tok(0xe8e8ea), synString: Tok(0x5cc4a6), synNumber: Tok(0xb6b8be), synComment: Tok(0x969aa1), synType: Tok(0xb6b8be),
        diffAddBg: Tok(0x5cc4a6, 0.14), diffDelBg: Tok(0xf2777a, 0.14), diffAddFg: Tok(0x5cc4a6), diffDelFg: Tok(0xf2777a))
    // ponytail: muted nudged from canvas (dark #8f9299 -> #969aa1, light #686b72 -> #62656c): canvas values are <4.5:1 on `selected`.
    public static let light = Theme(
        chrome: Tok(0xf3f3f4), bg: Tok(0xf6f6f7), terminal: Tok(0xffffff), reader: Tok(0xfcfcfc), panel: Tok(0xffffff),
        hover: Tok(0xe9e9eb), selected: Tok(0xe3e3e7), border: Tok(0xe2e2e5), borderStrong: Tok(0xd2d2d7),
        text: Tok(0x1c1d20), secondary: Tok(0x44464c), muted: Tok(0x62656c), muted2: Tok(0xa3a6ac),
        accent: Tok(0x6b55e6), accentFg: Tok(0x5640d2), accentBg: Tok(0x6b55e6, 0.08), accentLine: Tok(0x6b55e6, 0.34),
        working: Tok(0x0f7f5f), error: Tok(0xd23b3b),
        synKeyword: Tok(0x1c1d20), synString: Tok(0x0f7f5f), synNumber: Tok(0x44464c), synComment: Tok(0x62656c), synType: Tok(0x44464c),
        diffAddBg: Tok(0x0f7f5f, 0.12), diffDelBg: Tok(0xd23b3b, 0.12), diffAddFg: Tok(0x0f7f5f), diffDelFg: Tok(0xd23b3b))

    public static func of(_ scheme: ColorScheme) -> Theme { scheme == .dark ? .dark : .light }

    /// Name -> token, same keys as design/tokens.json.
    public var all: [(String, Tok)] { [
        ("chrome", chrome), ("bg", bg), ("terminal", terminal), ("reader", reader), ("panel", panel), ("hover", hover),
        ("selected", selected), ("border", border), ("borderStrong", borderStrong), ("text", text), ("secondary", secondary),
        ("muted", muted), ("muted2", muted2), ("accent", accent), ("accentFg", accentFg), ("accentBg", accentBg),
        ("accentLine", accentLine), ("working", working), ("error", error),
        ("synKeyword", synKeyword), ("synString", synString), ("synNumber", synNumber), ("synComment", synComment), ("synType", synType),
        ("diffAddBg", diffAddBg), ("diffDelBg", diffDelBg), ("diffAddFg", diffAddFg), ("diffDelFg", diffDelFg)] }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.dark }
public extension EnvironmentValues { var wheelhouseTheme: Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } } }

private struct ThemedRoot: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.environment(\.wheelhouseTheme, Theme.of(scheme)).font(Fonts.ui)
    }
}
public extension View {
    /// Apply once at the root: components then follow the system (or forced) colour scheme.
    func wheelhouseTheme() -> some View { modifier(ThemedRoot()) }
}

public enum Metrics {
    public static let sidebar: CGFloat = 260, rail: CGFloat = 48, titleBar: CGFloat = 38, statusBar: CGFloat = 24
    public static let row: CGFloat = 26, tabs: CGFloat = 34, reader: CGFloat = 380, paneLabel: CGFloat = 26
    public static let radiusWindow: CGFloat = 8, radiusPanel: CGFloat = 10, radiusButton: CGFloat = 6, radiusChip: CGFloat = 4
    public static let hairline: CGFloat = 1, motion: Double = 0.15, pulse: Double = 1.8
}

public enum Fonts {
    public static let size: CGFloat = 12.5, small: CGFloat = 11
    /// Family name for the terminal (the bundled JetBrains Mono, else the system monospaced face).
    public static var monoFamily: String { monoAvailable ? "JetBrains Mono" : "Menlo" }
    public static var ui: Font { .system(size: size) }
    public static var uiMedium: Font { .system(size: size, weight: .medium) }
    public static var uiSmall: Font { .system(size: small) }
    /// SF Symbol / icon sizing.
    public static func icon(_ s: CGFloat, weight: Font.Weight = .regular) -> Font { .system(size: s, weight: weight) }
    public static var mono: Font { mono(size) }
    public static var monoSmall: Font { mono(small) }
    public static func mono(_ s: CGFloat, medium: Bool = false) -> Font {
        monoAvailable ? .custom(medium ? "JetBrainsMono-Medium" : "JetBrainsMono-Regular", fixedSize: s)
                      : .system(size: s, weight: medium ? .medium : .regular, design: .monospaced)
    }
    /// True when the bundled JetBrains Mono registered; otherwise the system monospaced font is used.
    public static let monoAvailable: Bool = {
        let urls = ["JetBrainsMono-Regular", "JetBrainsMono-Medium"].compactMap { Bundle.module.url(forResource: $0, withExtension: "ttf", subdirectory: "Fonts") }
        for u in urls { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }  // false on re-register is fine
        return urls.count == 2 && NSFont(name: "JetBrainsMono-Regular", size: 12) != nil
    }()
}
