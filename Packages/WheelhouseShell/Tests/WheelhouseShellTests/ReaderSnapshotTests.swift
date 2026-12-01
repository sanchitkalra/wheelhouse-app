import Testing
import SwiftUI
import Foundation
import WheelhouseCore
import WheelhouseUI
import WheelhouseReader
@testable import WheelhouseShell

// docs/contracts/m6.md 8 "Snapshots": chrome frames (dark + light), each asserts png.count > 10_000. Web content frames: WheelhouseReaderWebTests.
@MainActor struct ReaderSnapshotTests {
    enum Frame: String, CaseIterable { case side = "reader-side-markdown", focus = "reader-focus-markdown", full = "reader-full", empty = "reader-empty", deleted = "reader-deleted", binary = "reader-binary" }

    func render(_ f: Frame, _ scheme: ColorScheme) async throws -> Int {
        let r = try ReaderRig(); _ = try r.session()
        switch f {
        case .side, .focus, .full:
            let a = r.open("PLAN.md", text: "# Plan\n"), b = r.open("BioKycCallbackHandler.java", text: "class A {}")
            _ = await waitUntil { r.reader().tabs.allSatisfy { $0.load == .ready } }
            r.reader().apply(FileChange(path: r.wt + "/BioKycCallbackHandler.java", kind: .modified))   // the `editing` badge
            r.reader().activate(a!); _ = b
            if f == .focus { r.model.perform(.readerCycleSize) }
            if f == .full { r.model.perform(.readerCycleSize); r.model.perform(.readerCycleSize) }
        case .empty: break
        case .deleted:
            r.open("gone.md"); _ = await waitUntil { r.reader().tabs.first?.load == .ready }
            r.reader().apply(FileChange(path: r.wt + "/gone.md", kind: .removed))
        case .binary:
            let p = r.addFile("a.bin"); r.loader.errors[p] = .binary
            r.reader().open(.file(path: p, line: nil, column: nil), origin: .userAction, worktree: r.wt)
            _ = await waitUntil { r.reader().tabs.first?.load == .failed(.binary) }
        }
        let png = try WheelhouseSnapshot.render(RootShell(model: r.model, fixtureContent: true), size: CGSize(width: 1440, height: 900), scheme: scheme)
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(f.rawValue)-\(scheme == .dark ? "dark" : "light").png"))
        return png.count
    }
    @Test(arguments: Frame.allCases, [ColorScheme.dark, .light])
    func frame(_ f: Frame, _ scheme: ColorScheme) async throws {
        #expect(try await render(f, scheme) > 10_000)
    }
}
