import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 4.7. Pure arithmetic: window, sidebar, preferred side width, size, previous non-full size.
@Suite struct ReaderGeometryTests {
    typealias G = ReaderGeometry
    static func f(_ window: CGFloat, sidebar: CGFloat = 260, side: CGFloat = 380, _ size: ReaderSize, from: ReaderSize? = nil) -> ReaderFrames {
        G.frames(window: window, sidebar: sidebar, preferredSide: side, size: size, coveredFrom: from ?? (size == .full ? .side : size))
    }
    @Test func constants() {
        #expect(G.focusFraction == 0.5 && G.sideDefault == 380 && G.sideRange == 320...720 && G.centerMin == 320)
    }
    @Test func sideClamped() {
        #expect(Self.f(1440, side: 380, .side).reader == 380)
        #expect(Self.f(1440, side: 100, .side).reader == 320, "below range")
        #expect(Self.f(1440, side: 900, .side).reader == 720, "above range")
        #expect(Self.f(1440, side: 320, .side).reader == 320 && Self.f(1440, side: 720, .side).reader == 720, "range ends are inclusive")
        let fr = Self.f(1440, .side)
        #expect(fr.sidebar == 260 && fr.center == 1440 - 260 - 380 && !fr.readerCoversCenter)
    }
    @Test func hiddenGivesEverythingToTheCenter() {
        let fr = Self.f(1440, .hidden)
        #expect(fr.reader == 0 && fr.center == 1440 - 260 && fr.sidebar == 260 && !fr.readerCoversCenter)
    }
    @Test func focusIsHalfAndKeepsCenterMin() {
        let wide = Self.f(1600, sidebar: 200, .focus)
        #expect(wide.reader == 800 && wide.center == 1600 - 200 - 800, "half of the window")
        // 1000 wide: half = 500 would leave a 240 centre: the reader gives way so the centre keeps its minimum
        let tight = Self.f(1000, .focus)
        #expect(tight.center >= G.centerMin && tight.reader == 1000 - 260 - 320 && tight.reader >= 380, "reader \(tight.reader) centre \(tight.center)")
        // so narrow that centreMin and side cannot both hold: never below side
        let tiny = Self.f(800, .focus)
        #expect(tiny.reader >= 380, "never below side, got \(tiny.reader)")
        // never below the (clamped) preferred side either
        #expect(Self.f(1000, sidebar: 200, side: 600, .focus).reader >= 600)
    }
    @Test func nonFullFramesAddUp() {
        for w in stride(from: CGFloat(1000), through: 2400, by: 100) {
            for size in [ReaderSize.hidden, .side, .focus] {
                let fr = Self.f(w, size)
                #expect(abs(fr.sidebar + fr.center + fr.reader - w) < 0.001, "\(size) @ \(w)")
                #expect(fr.center >= 0 && fr.reader >= 0)
            }
        }
    }
    @Test func fullKeepsCoveredGeometry() {
        // R6: nothing under the reader is resized
        for covered in [ReaderSize.hidden, .side, .focus] {
            for sidebar in [CGFloat(260), 200, 420, 0] {   // 0 = sidebar collapsed
                for window in [CGFloat(1100), 1440, 2200] {
                    let before = G.frames(window: window, sidebar: sidebar, preferredSide: 380, size: covered, coveredFrom: covered)
                    let full = G.frames(window: window, sidebar: sidebar, preferredSide: 380, size: .full, coveredFrom: covered)
                    #expect(full.sidebar == before.sidebar, "sidebar \(covered)/\(sidebar)/\(window)")
                    #expect(full.center == before.center, "centre \(covered)/\(sidebar)/\(window)")
                    #expect(full.reader == window, "the reader is the whole window")
                    #expect(full.readerCoversCenter)
                }
            }
        }
    }
    @Test func readerCoversCenterOnlyInFull() {
        for size in [ReaderSize.hidden, .side, .focus] { #expect(!Self.f(1440, size).readerCoversCenter, "\(size)") }
        #expect(Self.f(1440, .full, from: .side).readerCoversCenter)
    }
}
