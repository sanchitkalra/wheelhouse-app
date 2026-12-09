import Testing
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

// docs/contracts/mt.md section 4 (T6): the pure chip model.

@Suite struct ThrowawayNoteTests {
    static let home = NSHomeDirectory() + "/code/payments-service"
    static let tilde = "~/code/payments-service"

    @Test func noteForCleanDetachedDirtyUnknown() {
        let clean = ThrowawayNote(path: Self.home, status: WorktreeStatus(health: .ok, branch: "main"))
        #expect(clean.location == "Runs in your main checkout: \(Self.tilde)")
        #expect(clean.branch == "On main" && !clean.dirty && clean.warningText == nil)

        let dirty = ThrowawayNote(path: Self.home, status: WorktreeStatus(health: .ok, branch: "feature/x", isDirty: true))
        #expect(dirty.branch == "On feature/x" && dirty.dirty && dirty.warningText == "Uncommitted changes")

        let detached = ThrowawayNote(path: Self.home, status: WorktreeStatus(health: .ok, branch: nil))
        #expect(detached.branch == "Detached HEAD" && !detached.dirty && detached.warningText == nil)

        let loading = ThrowawayNote(path: Self.home, status: nil)
        #expect(loading.location == clean.location && loading.branch == "" && !loading.dirty && loading.warningText == nil, "still loading: only the location")

        // dirty is false unless the checkout could be read
        let missing = ThrowawayNote(path: Self.home, status: WorktreeStatus(health: .repoMissing, branch: "main", isDirty: true))
        #expect(!missing.dirty && missing.warningText == nil)

        // paths outside $HOME stay absolute
        #expect(ThrowawayNote(path: "/code/pay", status: nil).location == "Runs in your main checkout: /code/pay")
    }

    @Test func noteA11yLabel() {
        let dirty = ThrowawayNote(path: Self.home, status: WorktreeStatus(health: .ok, branch: "main", isDirty: true))
        #expect(dirty.accessibilityLabel == "Runs in your main checkout \(Self.tilde). On main. Warning: uncommitted changes. This session will work in it.")
        let clean = ThrowawayNote(path: Self.home, status: WorktreeStatus(health: .ok, branch: "main"))
        #expect(clean.accessibilityLabel.hasPrefix("Runs in your main checkout \(Self.tilde)") && clean.accessibilityLabel.contains("On main."))
        #expect(!clean.accessibilityLabel.lowercased().contains("warning"))
        let loading = ThrowawayNote(path: Self.home, status: nil)
        #expect(loading.accessibilityLabel.contains(Self.tilde) && !loading.accessibilityLabel.lowercased().contains("warning"))
    }
}

@Suite struct ThrowawayGlyphTests {
    @Test func threeSymbolsDistinctWithLabelAndHelp() {
        #expect(ThrowawayGlyph.allCases.count == 3)
        #expect(ThrowawayGlyph.row.symbol == "bolt" && ThrowawayGlyph.warning.symbol == "exclamationmark.triangle" && ThrowawayGlyph.move.symbol == "arrow.right.square")
        #expect(Set(ThrowawayGlyph.allCases.map(\.symbol)).count == 3)
        for g in ThrowawayGlyph.allCases {
            #expect(!g.symbol.isEmpty && !g.label.trimmingCharacters(in: .whitespaces).isEmpty && !g.help.trimmingCharacters(in: .whitespaces).isEmpty, "\(g)")
        }
        #expect(Set(ThrowawayGlyph.allCases.map(\.label)).count == 3, "labels distinguish the glyphs for VoiceOver")
    }
}
