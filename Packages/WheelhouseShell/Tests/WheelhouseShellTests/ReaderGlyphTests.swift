import Testing
import Foundation
import AppKit
import WheelhouseUI
@testable import WheelhouseShell

// docs/contracts/m6.md 7.1: ReaderGlyph (expand / collapse). Every glyph: symbol, label, help; exactly one shown per size; a11y label.
@Suite struct ReaderGlyphTests {
    @Test func expandAndCollapseNames() {
        #expect(ReaderGlyph.expand.symbol == "arrow.up.left.and.arrow.down.right")
        #expect(ReaderGlyph.collapse.symbol == "arrow.down.right.and.arrow.up.left")
        #expect(ReaderGlyph.allCases.count == 2, "a new glyph needs a test and a place in the header")
    }
    @Test func labelsAndHelp() {
        #expect(ReaderGlyph.expand.label == "Expand reader to full window")
        #expect(ReaderGlyph.expand.help == "Expand reader  ⇧⌘↩ cycles size")
        #expect(ReaderGlyph.collapse.label == "Return reader to side panel")
        #expect(ReaderGlyph.collapse.help == "Return reader to side panel")
    }
    @Test func everyGlyphHasLabelHelpAndAValidSystemSymbol() {
        for g in ReaderGlyph.allCases {
            #expect(!g.label.isEmpty && !g.help.isEmpty && !g.symbol.isEmpty)
            #expect(NSImage(systemSymbolName: g.symbol, accessibilityDescription: g.label) != nil, "\(g.symbol) is not an SF Symbol")
        }
    }
    @Test func exactlyOneShownPerSize() {
        for isFull in [true, false] {
            let shown = ReaderGlyph.allCases.filter { $0 == ReaderGlyph.shown(isFull: isFull) }
            #expect(shown.count == 1)
        }
        #expect(ReaderGlyph.shown(isFull: false) == .expand && ReaderGlyph.shown(isFull: true) == .collapse)
    }
    @Test func shownMatchesEverySize() {
        // expand when size != full, collapse when full (contract 7.1)
        for s in [ReaderSizeCase.hidden, .side, .focus] { #expect(ReaderGlyph.shown(isFull: s.isFull) == .expand) }
        #expect(ReaderGlyph.shown(isFull: ReaderSizeCase.full.isFull) == .collapse)
    }
    @Test func headerUsesTheGlyphAsAShellIconButtonWithTokenFont() {
        let src = SourceFiles.text("Reader/ReaderHeaderView.swift")
        #expect(src.contains("ReaderGlyph") && src.contains("ShellIconButton"), "always ShellIconButton")
        #expect(src.contains("Fonts.icon") || SourceFiles.text("Controls.swift").contains("Fonts.icon"), "no literal icon font")
        #expect(!src.contains(".font(.system("), "no hard-coded fonts in the header")
        #expect(src.contains(".label") && (src.contains("accessibilityLabel") || src.contains("ShellIconButton")), "a11y label from the glyph")
    }
    @Test func theSizeCycleHasNoButton() {
        let src = SourceFiles.text("Reader/ReaderHeaderView.swift")
        #expect(!src.contains("readerCycleSize") && !src.contains("cycleReaderSize"), "the cycle is keyboard-only (7.1)")
    }
}
enum ReaderSizeCase { case hidden, side, focus, full; var isFull: Bool { self == .full } }
