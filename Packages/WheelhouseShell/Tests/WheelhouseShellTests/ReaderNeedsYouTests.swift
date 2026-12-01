import Testing
import Foundation
import WheelhouseCore
import WheelhouseReader
@testable import WheelhouseShell

// docs/contracts/m6.md 7.4: needs-you badge while full. The view is thin; the spec type holds every rule.
@MainActor @Suite struct ReaderNeedsYouTests {
    @Test func hiddenWhenZero() {
        for s in [ReaderSize.hidden, .side, .focus, .full] { #expect(!NeedsYouBadgeSpec.isVisible(count: 0, size: s), "\(s)") }
    }
    @Test func hiddenOutsideFull() {
        for s in [ReaderSize.hidden, .side, .focus] { #expect(!NeedsYouBadgeSpec.isVisible(count: 3, size: s), "the sidebar shows it, \(s)") }
        #expect(NeedsYouBadgeSpec.isVisible(count: 1, size: .full))
        #expect(NeedsYouBadgeSpec.isVisible(count: 3, size: .full))
    }
    @Test func countText() {
        #expect(NeedsYouBadgeSpec.text(2) == "2 need you", "`◆ 2 need you  ⌘U`: glyph and key hint are drawn around it")
        #expect(NeedsYouBadgeSpec.text(12) == "12 need you")
        #expect(NeedsYouBadgeSpec.text(1).hasPrefix("1 "), "singular wording is a copy choice, the count is not")
    }
    @Test func accessibilityLabel() {
        #expect(NeedsYouBadgeSpec.label(2) == "Sessions waiting for you: 2. Press command U to jump.")
        #expect(NeedsYouBadgeSpec.label(1) == "Sessions waiting for you: 1. Press command U to jump.")
    }
    @Test func announcementOnIncreaseWhileFullOnly() {
        #expect(NeedsYouBadgeSpec.shouldAnnounce(old: 1, new: 2, size: .full))
        #expect(NeedsYouBadgeSpec.shouldAnnounce(old: 0, new: 1, size: .full))
        #expect(!NeedsYouBadgeSpec.shouldAnnounce(old: 2, new: 2, size: .full), "unchanged")
        #expect(!NeedsYouBadgeSpec.shouldAnnounce(old: 3, new: 2, size: .full), "a decrease is silent")
        for s in [ReaderSize.hidden, .side, .focus] { #expect(!NeedsYouBadgeSpec.shouldAnnounce(old: 0, new: 5, size: s), "\(s)") }
        #expect(NeedsYouBadgeSpec.announcement(2) == "2 sessions need you")
        #expect(NeedsYouBadgeSpec.announcement(5) == "5 sessions need you")
    }
    @Test func theBadgeIsBuiltFromTheSameSourceAsTheStrip() {
        let all = SourceFiles.all.filter { $0.name == "ReaderHeaderView.swift" || $0.name == "RootShell.swift" || $0.name == "ReaderView.swift" }.map(\.text).joined()
        #expect(all.contains("needsYouRows"), "ShellModel.needsYouRows.count, same source as the sidebar strip")
        #expect(SourceFiles.text("SidebarView.swift").contains("needsYouRows"))
        #expect(all.contains("NeedsYouBadge"))
    }
    @Test func jumpKeyLeavesFullAndSelectsTheWaitingSession() throws {
        let r = try ReaderRig()
        let waiting = try r.session()
        try r.e.wait(waiting, command: "rm -rf build")
        let other = try r.session()
        #expect(r.model.selectedTab == .session(other))
        r.enterFull()
        #expect(r.model.needsYouRows.count == 1, "the badge's count")
        r.model.perform(.nextNeedsYou)
        #expect(r.size != .full, "⌘U leaves full first")
        #expect(r.model.selectedTab == .session(waiting), "and selects the next needs-you session")
    }
    @Test func rowActivationLeavesFull() throws {
        let r = try ReaderRig()
        let waiting = try r.session(); try r.e.wait(waiting, command: "rm -rf build")
        _ = try r.session()
        r.enterFull()
        r.model.select(projectID: "p1")   // what activating a Needs-you row does
        #expect(r.size != .full)
    }
}
