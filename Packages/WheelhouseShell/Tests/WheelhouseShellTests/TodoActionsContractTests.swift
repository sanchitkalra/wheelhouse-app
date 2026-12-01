import Testing
import SwiftUI
import AppKit
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

/// docs/contracts/m4.md section 6 (todos) and the ProjectFormat helpers of section 4.
@MainActor
struct TodoActionsContractTests {
    func texts(_ e: ShellEnv) -> [String] { e.model.snapshot.todos.map(\.text) }

    @Test func addTrimsTagsShownRepoAndLeavesUnlinked() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "  write tests  ", linkToShown: false)
        let t = try #require(e.model.snapshot.todos.first)
        #expect(t.text == "write tests" && t.repoId == "r1" && t.projectId == nil && t.source == nil && t.doneAt == nil)
    }

    @Test func addFromProjectViewLinksToShownProject() throws {
        let e = try ShellEnv()
        e.model.select(projectID: "p3")
        e.model.addTodo(text: "linked", linkToShown: true)
        let t = try #require(e.model.snapshot.todos.first)
        #expect(t.projectId == "p3" && t.repoId == "r2")
        #expect(e.model.overview?.todos.map(\.text) == ["linked"])
    }

    @Test func blankIgnored() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "   \n ", linkToShown: false)
        e.model.addTodo(text: "", linkToShown: true)
        #expect(e.model.snapshot.todos.isEmpty)
        e.model.addTodo(text: "keep", linkToShown: false)
        let id = try #require(e.model.snapshot.todos.first?.id)
        e.model.editTodo(id, text: "  ")
        #expect(texts(e) == ["keep"])   // blank edit is rejected, text unchanged
    }

    @Test func newestOpenFirstAndCountsOpenOnly() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "a", linkToShown: false)
        e.model.addTodo(text: "b", linkToShown: false)
        #expect(e.model.snapshot.openTodoCount == 2)
        let a = try #require(e.model.snapshot.todos.first { $0.text == "a" }?.id)
        e.model.toggleTodo(a)
        #expect(e.model.snapshot.openTodoCount == 1)
        #expect(e.model.snapshot.todos.count == 2)           // recently done stays in the list
        #expect(e.model.snapshot.todos.last?.id == a && e.model.snapshot.todos.last?.doneAt != nil)   // open first, then done
    }

    @Test func toggleRoundTripsKeepsRowAndUndoes() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "x", linkToShown: false)
        let id = try #require(e.model.snapshot.todos.first?.id)
        e.model.toggleTodo(id)
        #expect(e.model.snapshot.todos.first?.doneAt != nil && e.model.snapshot.todos.count == 1)
        e.model.toggleTodo(id)
        #expect(e.model.snapshot.todos.first?.doneAt == nil)
        e.model.toggleTodo("does-not-exist")   // unknown id: no crash, no change
        #expect(e.model.snapshot.todos.count == 1)
    }

    @Test func doneOlderThan24hLeavesSnapshot() throws {
        let e = try ShellEnv()
        let now = Int(Date().timeIntervalSince1970)
        try e.store.insert(Todo(id: "old", repoId: "r1", text: "old done", createdAt: now - 400_000, doneAt: now - 90_000))
        try e.store.insert(Todo(id: "new", repoId: "r1", text: "new done", createdAt: now - 400_000, doneAt: now - 3_600))
        e.model.refresh()
        #expect(texts(e) == ["new done"])
        #expect(e.model.snapshot.openTodoCount == 0)
    }

    @Test func editInPlaceKeepsLinkAndRepo() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "before", linkToShown: true)
        let id = try #require(e.model.snapshot.todos.first?.id)
        e.model.editTodo(id, text: "after")
        let t = try #require(e.model.snapshot.todos.first)
        #expect(t.text == "after" && t.projectId == "p1" && t.repoId == "r1" && t.id == id)
        e.model.editTodo("missing", text: "zzz")
        #expect(texts(e) == ["after"])
    }

    @Test func deleteRemoves() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "gone", linkToShown: true)
        let id = try #require(e.model.snapshot.todos.first?.id)
        e.model.deleteTodo(id)
        #expect(e.model.snapshot.todos.isEmpty && e.model.overview?.todos.isEmpty == true)
        e.model.deleteTodo(id)   // already deleted: no crash
    }

    @Test func linkAndUnlinkToShownProject() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "t", linkToShown: false)
        let id = try #require(e.model.snapshot.todos.first?.id)
        #expect(e.model.overview?.todos.isEmpty == true)
        e.model.linkTodoToShown(id, true)
        #expect(try e.store.todos(projectId: "p1").map(\.id) == [id])
        #expect(e.model.overview?.todos.map(\.id) == [id])
        e.model.linkTodoToShown(id, false)
        #expect(try e.store.todos(projectId: "p1").isEmpty && e.model.overview?.todos.isEmpty == true)
        #expect(e.model.snapshot.todos.first?.projectId == nil)
        e.model.select(projectID: "p2")                  // relink to another project moves it
        e.model.linkTodoToShown(id, true)
        #expect(try e.store.todos(projectId: "p2").count == 1 && e.store.todos(projectId: "p1").isEmpty)
    }

    @Test func projectViewTodosShowOnlyLinked() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "unlinked", linkToShown: false)
        e.model.addTodo(text: "linked", linkToShown: true)
        #expect(e.model.overview?.todos.map(\.text) == ["linked"])
        e.model.select(projectID: "p2")
        #expect(e.model.overview?.todos.isEmpty == true)
    }

    @Test func addTodoOnlyAfterTodoAddedViaActionsToggles() throws {
        let e = try ShellEnv()
        e.model.projectActions.onAddTodo("via actions")
        let id = try #require(e.model.overview?.todos.first?.id)
        e.model.projectActions.onToggleTodo(id)
        #expect(e.model.overview?.todos.first?.doneAt != nil)
    }

    @Test func todoTextCappedAt200() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: String(repeating: "x", count: 500), linkToShown: false)
        #expect(e.model.snapshot.todos.first?.text.count == 200)
    }

    @Test func emptyStateCopyConstantsAndSidebarEmpty() throws {
        // The sheet/empty strings live in views; the model-level condition is "no todos in the snapshot".
        let e = try ShellEnv()
        #expect(e.model.snapshot.todos.isEmpty && e.model.snapshot.openTodoCount == 0)
    }

    @Test func singleLineTodosStay26ptAndLongOnesWrapAndGrow() throws {
        let now = 1_800_000_000
        let long = "Done one with a very long text that must stay fully visible and wrap onto several lines instead of truncating with an ellipsis at the edge"
        let open = Todo(id: "a", repoId: "r1", text: "Open one", createdAt: now - 100)
        let doneShort = Todo(id: "b", repoId: "r1", text: "Done one", createdAt: now - 100, doneAt: now - 10)
        let linked = Todo(id: "c", repoId: "r1", projectId: "p1", text: "Linked", createdAt: now - 100)
        func height(_ t: Todo, editing: Bool = false) -> CGFloat {
            let v = TodoRowView(t, repoName: "pay", projectName: t.projectId == nil ? nil : "One", now: now, isEditing: editing, linkTitle: "Link to One").wheelhouseTheme().frame(width: 320)
            return NSHostingView(rootView: v).fittingSize.height
        }
        for t in [open, doneShort, linked] { #expect(height(t) == 26, "\(t.text)") }
        let wrapped = Todo(id: "d", repoId: "r1", text: long, createdAt: now - 100)
        let wrappedDone = Todo(id: "e", repoId: "r1", text: long, createdAt: now - 100, doneAt: now - 10)
        #expect(height(wrapped) > 26 && height(wrappedDone) > 26)
        #expect(height(wrapped) > height(Todo(id: "f", repoId: "r1", text: String(long.prefix(60)), createdAt: now - 100)))
        #expect(Metrics.row == 26)
    }

    @Test func accessibilityLabelsAndValues() {
        let now = 1_800_000_000
        let t = Todo(id: "a", repoId: "r1", text: "Backfill callbacks", createdAt: now - 2 * 86_400)
        #expect(TodoRowView.spokenLabel(t, repoName: "pay", now: now) == "Backfill callbacks, pay, captured 2d")
        #expect(TodoRowView.spokenLabel(t, repoName: nil, now: now) == "Backfill callbacks, captured 2d")
    }

    // MARK: ProjectFormat
    static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC") ?? .gmt; return c }()
    func ts(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Int {
        Int(Self.utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))?.timeIntervalSince1970 ?? 0)
    }

    @Test func dayLabelTodayYesterdayWeekdayDate() {
        let now = ts(2026, 11, 22, 11)   // Sun
        func l(_ y: Int, _ m: Int, _ d: Int) -> (String, String) { let r = ProjectFormat.dayLabel(dayStart: ts(y, m, d, 0), now: now, calendar: Self.utc); return (r.title, r.date) }
        #expect(l(2026, 11, 22) == ("Today", "Sun, Nov 22"))
        #expect(l(2026, 11, 21) == ("Yesterday", "Sat, Nov 21"))
        #expect(l(2026, 11, 19) == ("Thursday", "Nov 19"))
        #expect(l(2026, 11, 16) == ("Monday", "Nov 16"))     // 6 days ago still weekday
        #expect(l(2026, 11, 12) == ("Nov 12, 2026", ""))     // older: full date, no right-hand date
        #expect(l(2025, 11, 12) == ("Nov 12, 2025", ""))
    }

    @Test func dayLabelUsesCalendarTimeZone() {
        var ist = Self.utc; ist.timeZone = TimeZone(secondsFromGMT: 19_800) ?? .gmt
        let now = ts(2026, 11, 22, 20)        // 01:30 Nov 23 in IST
        let dayStart = Int(ist.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now))).timeIntervalSince1970)
        #expect(ProjectFormat.dayLabel(dayStart: dayStart, now: now, calendar: ist).title == "Today")
        #expect(ProjectFormat.dayLabel(dayStart: dayStart, now: now, calendar: ist).date == "Mon, Nov 23")
    }

    @Test func durationFormatting() {
        #expect(ProjectFormat.duration(start: 100, end: 100, now: 999) == "<1m")
        #expect(ProjectFormat.duration(start: 100, end: 159, now: 999) == "<1m")
        #expect(ProjectFormat.duration(start: 100, end: 160, now: 999) == "1m")
        #expect(ProjectFormat.duration(start: 0, end: 38 * 60, now: 9_999) == "38m")
        #expect(ProjectFormat.duration(start: 0, end: 59 * 60 + 59, now: 9_999) == "59m")
        #expect(ProjectFormat.duration(start: 0, end: 3_600, now: 9_999) == "1h 00m")
        #expect(ProjectFormat.duration(start: 0, end: 3_900, now: 9_999) == "1h 05m")
        #expect(ProjectFormat.duration(start: 0, end: 11 * 3_600 + 125 * 60 / 5, now: 99_999) == "11h 25m")
        #expect(ProjectFormat.duration(start: 0, end: nil, now: 2_280) == "38m")     // open: runs until now
        #expect(ProjectFormat.duration(start: 500, end: 100, now: 1_000) == "<1m")   // clock skew never negative
    }

    @Test func glyphRulesClosedIdleShowsDone() {
        func s(_ st: SessionState, ended: Int?) -> Session { Session(id: "x", projectId: "p", title: "t", cwd: "/", state: st, startedAt: 1, endedAt: ended) }
        #expect(ProjectFormat.glyph(for: s(.idle, ended: 9), run: nil) == .done)
        #expect(ProjectFormat.glyph(for: s(.working, ended: 9), run: .working) == .done)   // closed ignores live state
        #expect(ProjectFormat.glyph(for: s(.waiting, ended: nil), run: .waiting) == .waiting)
        #expect(ProjectFormat.glyph(for: s(.idle, ended: nil), run: .working) == .working)  // live state wins for open
        #expect(ProjectFormat.glyph(for: s(.working, ended: nil), run: nil) == .working)
    }

    @Test func glyphErroredClosedShowsCross() {
        let s = Session(id: "x", projectId: "p", title: "t", cwd: "/", state: .error, startedAt: 1, endedAt: 9)
        #expect(ProjectFormat.glyph(for: s, run: nil) == .error)
        #expect(ProjectFormat.glyph(for: s, run: .working) == .error)
    }

    @Test func summaryFallbacks() {
        var s = Session(id: "x", projectId: "p", title: "t", cwd: "/", stateReason: "Permission · ls", startedAt: 1)
        #expect(ProjectFormat.summary(for: s) == "Permission · ls")
        s.summary = "Did the thing"
        #expect(ProjectFormat.summary(for: s) == "Did the thing")
        s.summary = nil; s.stateReason = nil
        #expect(ProjectFormat.summary(for: s) == "No summary yet")
    }

    @Test func todoSourceLineAndPRSubline() {
        let now = 1_800_000_000
        let age: (Int, Int) -> String = { RelativeAge.string(since: $0, now: $1) }
        #expect(ProjectFormat.todoSource(Todo(id: "a", text: "t", createdAt: now - 2 * 86_400), now: now, age: age) == "captured 2d ago")
        #expect(ProjectFormat.todoSource(Todo(id: "a", text: "t", source: "PLAN.md", createdAt: now), now: now, age: age) == "from PLAN.md")
        let draft = PullRequestInfo(number: 1, title: "t", state: .draft, branch: "kyc", url: "u", updatedAt: now)
        #expect(ProjectFormat.prSubline(draft, calendar: Self.utc) == "draft · kyc")
        var merged = draft; merged.state = .merged; merged.updatedAt = ts(2026, 11, 20)
        #expect(ProjectFormat.prSubline(merged, calendar: Self.utc) == "merged Nov 20")
    }

    @Test func tildeAbbreviation() {
        #expect(ProjectFormat.tilde("/Users/a/code/x", home: "/Users/a") == "~/code/x")
        #expect(ProjectFormat.tilde("/Users/a", home: "/Users/a") == "~")
        #expect(ProjectFormat.tilde("/Users/ab/code", home: "/Users/a") == "/Users/ab/code")   // prefix is not a path component
    }

    @Test func archivePopoverFilterIsCaseInsensitiveSubstring() {
        let ps = ["Bio-KYC retry", "Onboarding", "kyc docs"].enumerated().map { Project(id: "\($0.offset)", repoId: "r", name: $0.element, createdAt: 1, lastActiveAt: 1) }
        #expect(ArchivePopover.filtered(ps, "KYC").map(\.name) == ["Bio-KYC retry", "kyc docs"])
        #expect(ArchivePopover.filtered(ps, "  ").count == 3)
        #expect(ArchivePopover.filtered(ps, "zzz").isEmpty)
    }
}
