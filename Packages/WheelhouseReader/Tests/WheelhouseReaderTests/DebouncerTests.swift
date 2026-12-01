import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 4.5: per path, trailing quiet 80 ms, max wait 200 ms. Pure, injected clock.
@Suite struct DebouncerTests {
    static let t = Date(timeIntervalSince1970: 1_000_000)
    static func at(_ ms: Double) -> Date { t.addingTimeInterval(ms / 1000) }
    static func ms(_ d: Date?) -> Double? { d.map { ($0.timeIntervalSince(t) * 1000).rounded() } }

    @Test func defaults() { let d = Debouncer(); #expect(d.quiet == 0.08 && d.maxWait == 0.2) }
    @Test func nothingScheduledBeforeAChange() { #expect(Debouncer().fireTime(for: "/a") == nil) }
    @Test func trailing80ms() {
        var d = Debouncer()
        d.note("/a", at: Self.at(0))
        #expect(Self.ms(d.fireTime(for: "/a")) == 80)
        d.note("/a", at: Self.at(50))
        #expect(Self.ms(d.fireTime(for: "/a")) == 130, "each change pushes the fire time out to 80 ms after it")
    }
    @Test func maxWait200msUnderContinuousStream() {
        var d = Debouncer()
        // a change every 50 ms for two seconds: the quiet window never elapses, yet the reload fires within 200 ms of the first change
        for step in 0..<40 {
            d.note("/a", at: Self.at(Double(step) * 50))
            if step * 50 <= 200 { #expect(Self.ms(d.fireTime(for: "/a"))! <= 200, "step \(step)") }
        }
        var d2 = Debouncer()
        d2.note("/a", at: Self.at(0)); d2.note("/a", at: Self.at(190))
        #expect(Self.ms(d2.fireTime(for: "/a")) == 200, "capped at first + maxWait, not 190 + 80")
    }
    @Test func firedResetsTheWindow() {
        var d = Debouncer()
        d.note("/a", at: Self.at(0)); d.note("/a", at: Self.at(150))
        d.fired("/a")
        #expect(d.fireTime(for: "/a") == nil, "nothing pending after a reload")
        d.note("/a", at: Self.at(500))
        #expect(Self.ms(d.fireTime(for: "/a")) == 580, "the next burst starts fresh: max wait counts from its own first change")
        d.note("/a", at: Self.at(690))
        #expect(Self.ms(d.fireTime(for: "/a")) == 700)
    }
    @Test func pathsAreIndependent() {
        var d = Debouncer()
        d.note("/a", at: Self.at(0)); d.note("/b", at: Self.at(100))
        #expect(Self.ms(d.fireTime(for: "/a")) == 80 && Self.ms(d.fireTime(for: "/b")) == 180)
        d.fired("/a")
        #expect(d.fireTime(for: "/a") == nil && Self.ms(d.fireTime(for: "/b")) == 180)
        d.fired("/never")   // no crash
    }
    @Test func customWindows() {
        var d = Debouncer(quiet: 0.5, maxWait: 1)
        d.note("/a", at: Self.at(0)); d.note("/a", at: Self.at(900))
        #expect(Self.ms(d.fireTime(for: "/a")) == 1000)
    }
}
