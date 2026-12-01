import Testing
import SwiftUI
import WheelhouseCore
@testable import WheelhouseUI

@Test func glyphShapesAndLabels() {
    #expect(SessionState.allCases.map(\.glyphShape).count == 5)
    #expect(Set(SessionState.allCases.map(\.glyphShape)).count == 5)   // shape alone distinguishes every state
    #expect(SessionState.waiting.glyphShape == .diamond && SessionState.waiting.spokenLabel == "Waiting on you")
    #expect(SessionState.working.glyphShape == .dot && SessionState.error.glyphShape == .cross)
    #expect(SessionState.done.glyphShape == .check && SessionState.idle.glyphShape == .ring)
}

@Test func accentOnlyOnWaiting() {
    for scheme in [ColorScheme.dark, .light] {
        let t = Theme.of(scheme)
        for s in SessionState.allCases where s != .waiting { #expect(s.glyphColor(t) != t.accent) }
        #expect(SessionState.waiting.glyphColor(t) == t.accent)
    }
}

@Test func relativeAgeAndCount() {
    #expect(RelativeAge.string(since: 100, now: 130) == "now" && RelativeAge.string(since: 0, now: 120) == "2m")
    #expect(RelativeAge.string(since: 0, now: 3 * 3600) == "3h" && RelativeAge.string(since: 0, now: 2 * 86400) == "2d")
    #expect(!ProjectRowView.showsCount(1) && ProjectRowView.showsCount(2) && !ProjectRowView.showsCount(0))
    #expect(RailBadge.initials("Bio-KYC retry flow") == "BK" && RailBadge.initials("Settlement") == "Se")
}

@Test func contrastAtLeast4_5() {
    var report = ""
    for (name, t) in [("dark", Theme.dark), ("light", Theme.light)] {
        for bg in [t.chrome, t.bg, t.panel, t.hover, t.selected] {
            for fg in [t.text, t.secondary, t.muted, t.accentFg] {
                let r = fg.contrast(on: bg)
                report += "\(name) \(fg.hex) on \(bg.hex) = \(String(format: "%.2f", r))\n"
                #expect(r >= 4.5, "\(name) \(fg.hex) on \(bg.hex) = \(r)")
            }
        }
    }
    // Glyph colours are non-text graphics: WCAG 3:1.
    for t in [Theme.dark, Theme.light] { for g in [t.working, t.error, t.accent] { for bg in [t.chrome, t.bg, t.selected] { #expect(g.contrast(on: bg) >= 3, "\(g.hex) on \(bg.hex)") } } }
    print(report)
}

@Test func tokensJsonMirrorsSwift() throws {
    var u = URL(fileURLWithPath: #filePath)
    while !FileManager.default.fileExists(atPath: u.appendingPathComponent("WHEELHOUSE_PLAN.md").path), u.path != "/" { u.deleteLastPathComponent() }
    let data = try Data(contentsOf: u.appendingPathComponent("design/tokens.json"))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    for (key, t) in [("dark", Theme.dark), ("light", Theme.light)] {
        let m = try #require(json[key] as? [String: String])
        for (name, tok) in t.all { #expect(m[name] == tok.hex + (tok.alpha < 1 ? "@\(tok.alpha)" : ""), "\(key).\(name)") }
    }
}

@Test func fontsRegister() { print("JetBrains Mono bundled: \(Fonts.monoAvailable)"); #expect(Fonts.monoAvailable) }

@MainActor @Test func rendersSheetBothSchemes() throws {
    let dir = WheelhouseSnapshot.outputDirectory()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, scheme) in [("components-dark", ColorScheme.dark), ("components-light", .light)] {
        let png = try WheelhouseSnapshot.render(ComponentSheet(), size: ComponentSheet.size, scheme: scheme)
        #expect(png.count > 5000)
        try png.write(to: dir.appendingPathComponent("\(name).png"))
    }
}
