import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 4.6: every cell of the table. `S(size, restore)` is shorthand for a state.
@Suite struct ReaderSizeMachineTests {
    typealias S = ReaderSizeState
    static func after(_ s: S, _ op: (inout S) -> Void) -> S { var c = s; op(&c); return c }

    // MARK: row hidden (restore = r)
    @Test func hiddenRow() {
        for r in [ReaderSize.side, .focus] {
            let h = S(size: .hidden, restore: r)
            #expect(Self.after(h) { $0.toggle() } == S(size: r, restore: r), "toggle -> restore \(r)")
            #expect(Self.after(h) { $0.cycle() } == S(size: .focus, restore: .focus), "cycle -> focus (restore = focus)")
            #expect(Self.after(h) { $0.toggleFull() } == S(size: .full, restore: .side), "toggleFull -> full (restore = side)")
            #expect(Self.after(h) { $0.escape() } == h, "esc no-op")
            #expect(Self.after(h) { $0.reveal() } == S(size: r, restore: r), "reveal -> restore")
            #expect(Self.after(h) { $0.leaveFull() } == h, "leaveFull no-op")
        }
    }
    // MARK: row side
    @Test func sideRow() {
        let s = S(size: .side, restore: .side)
        #expect(Self.after(s) { $0.toggle() } == S(size: .hidden, restore: .side))
        #expect(Self.after(s) { $0.cycle() }.size == .focus)
        #expect(Self.after(s) { $0.toggleFull() } == S(size: .full, restore: .side))
        #expect(Self.after(s) { $0.escape() } == s)
        #expect(Self.after(s) { $0.reveal() } == s)
        #expect(Self.after(s) { $0.leaveFull() } == s)
    }
    // MARK: row focus
    @Test func focusRow() {
        let f = S(size: .focus, restore: .focus)
        #expect(Self.after(f) { $0.toggle() } == S(size: .hidden, restore: .focus))
        #expect(Self.after(f) { $0.cycle() }.size == .full)
        #expect(Self.after(f) { $0.toggleFull() } == S(size: .full, restore: .focus))
        #expect(Self.after(f) { $0.escape() } == f)
        #expect(Self.after(f) { $0.reveal() } == f)
        #expect(Self.after(f) { $0.leaveFull() } == f)
    }
    // MARK: row full (restore = r)
    @Test func fullRow() {
        for r in [ReaderSize.side, .focus] {
            let f = S(size: .full, restore: r)
            #expect(Self.after(f) { $0.toggle() }.size == .hidden)
            #expect(Self.after(f) { $0.cycle() } == S(size: .side, restore: .side), "cycle -> side (restore = side)")
            #expect(Self.after(f) { $0.toggleFull() }.size == r, "icon returns to restore")
            #expect(Self.after(f) { $0.escape() }.size == r, "esc returns to restore")
            #expect(Self.after(f) { $0.reveal() } == f, "opening a file while full keeps full")
            #expect(Self.after(f) { $0.leaveFull() }.size == r)
        }
    }
    @Test func cycleOrder() {
        var s = S(size: .side, restore: .side)
        var seen: [ReaderSize] = [s.size]
        for _ in 0..<3 { s.cycle(); seen.append(s.size) }
        #expect(seen == [.side, .focus, .full, .side])
        s.cycle(); #expect(s.size == .focus, "and around again")
    }
    @Test func fullRestoresPreviousSize() {
        for start in [ReaderSize.side, .focus] {
            for leave in [{ (s: inout S) in s.escape() }, { (s: inout S) in s.toggleFull() }, { (s: inout S) in s.leaveFull() }] {
                var s = S(size: start, restore: start)
                s.toggleFull(); #expect(s.size == .full)
                leave(&s); #expect(s.size == start, "from \(start)")
            }
        }
        var viaCycle = S(size: .focus, restore: .focus)
        viaCycle.cycle(); viaCycle.escape()
        #expect(viaCycle.size == .focus, "focus -> (cycle) full -> esc returns to focus")
    }
    @Test func escapeOnlyActsInFull() {
        for size in [ReaderSize.hidden, .side, .focus] {
            for r in [ReaderSize.side, .focus] {
                let s = S(size: size, restore: r)
                #expect(Self.after(s) { $0.escape() } == s, "\(size)/\(r)")
            }
        }
    }
    @Test func revealFromHidden() {
        #expect(Self.after(S()) { $0.reveal() }.size == .side, "default restore is side")
        #expect(Self.after(S(size: .hidden, restore: .focus)) { $0.reveal() }.size == .focus)
    }
    @Test func hideThenShowReturnsToTheSameSize() {
        for r in [ReaderSize.side, .focus] {
            var s = S(size: r, restore: r)
            s.toggle(); #expect(s.size == .hidden); s.toggle(); #expect(s.size == r)
        }
    }
    @Test func defaultState() { #expect(S() == S(size: .hidden, restore: .side)) }

    /// Exhaustive: every sequence of up to 4 operations from every state keeps `restore` in {side, focus},
    /// and `full` always has a way back, so the reader can never get stuck covering the window.
    @Test func restoreIsAlwaysSideOrFocusAndFullAlwaysEscapes() {
        let ops: [(String, (inout S) -> Void)] = [("toggle", { $0.toggle() }), ("cycle", { $0.cycle() }), ("toggleFull", { $0.toggleFull() }),
                                                  ("escape", { $0.escape() }), ("reveal", { $0.reveal() }), ("leaveFull", { $0.leaveFull() })]
        var starts: [S] = []
        for size in [ReaderSize.hidden, .side, .focus, .full] { for r in [ReaderSize.side, .focus] { starts.append(S(size: size, restore: r)) } }
        func walk(_ s: S, _ depth: Int, _ trail: String) {
            #expect(s.restore == .side || s.restore == .focus, "restore \(s.restore) after \(trail)")
            if s.size == .full {
                var e = s; e.escape()
                #expect(e.size == .side || e.size == .focus, "escape from full after \(trail) landed on \(e.size)")
            }
            guard depth > 0 else { return }
            for (n, op) in ops { var c = s; op(&c); walk(c, depth - 1, trail + ">" + n) }
        }
        for s in starts { walk(s, 4, "\(s.size)/\(s.restore)") }
    }
}
