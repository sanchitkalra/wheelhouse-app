import Testing
import SwiftUI
import AppKit
import WheelhouseCore
@testable import WheelhouseUI

// docs/contracts/mt.md section 5, sidebar row: glyph before the label, normal StateGlyph, no archive, 26 px, id-based identity.

@MainActor @Suite struct ThrowawayRowTests {
    static func row(id: String, name: String = "Throwaway", state: SessionState = .waiting) -> SidebarSnapshot.ProjectRow {
        .init(project: Project(id: id, repoId: "r1", name: name, createdAt: 1, lastActiveAt: 1), state: state, needsCount: 0)
    }
    func png(_ r: SidebarSnapshot.ProjectRow, scheme: ColorScheme = .dark) throws -> Data {
        try WheelhouseSnapshot.render(ProjectRowView(r, now: 100).frame(width: 280, height: 26), size: CGSize(width: 280, height: 26), scheme: scheme)
    }

    @Test func throwawayRowGlyphAndLabel() throws {
        for scheme in [ColorScheme.dark, .light] {
            let tw = try png(Self.row(id: "throwaway:r1"), scheme: scheme)
            let plainSameName = try png(Self.row(id: "u-1"), scheme: scheme)
            #expect(tw != plainSameName, "the bolt glyph appears for the reserved id only")
        }
        // identity is the id: a user project named "Throwaway" gets no glyph; a reserved id with another name still does
        let odd = try png(Self.row(id: "throwaway:r1", name: "Other"))
        let plainOther = try png(Self.row(id: "u-2", name: "Other"))
        #expect(odd != plainOther)
        // the normal state glyph stays: waiting and idle throwaway rows differ
        #expect(try png(Self.row(id: "throwaway:r1", state: .waiting)) != png(Self.row(id: "throwaway:r1", state: .idle)))
        #expect(ThrowawayGlyph.row.label == "Throwaway", "VoiceOver reads `Throwaway, <state>`")
        let src = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WheelhouseUI/SidebarRows.swift"), encoding: .utf8)) ?? ""
        #expect(src.contains("isThrowaway ? ThrowawayGlyph.row.label : row.project.name"))
    }

    @Test func throwawayRowHeightStays26() {
        for id in ["throwaway:r1", "u-1"] {
            let v = NSHostingView(rootView: ProjectRowView(Self.row(id: id), now: 100).frame(width: 280))
            #expect(v.fittingSize.height == 26, "\(id)")
        }
    }

    @Test func throwawayRowNeverOffersArchive() {
        // the menu is SwiftUI (not introspectable): the archive callback is dropped for the reserved id, in view code
        let src = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WheelhouseUI/SidebarRows.swift"), encoding: .utf8)) ?? ""
        #expect(src.contains("isThrowaway ? nil : onArchive"))
        #expect(src.contains("if let archive { Button(\"Archive project\", action: archive) }"))
        #expect(src.contains(".accessibilityAction(named: \"Archive project\") { archive?() }"), "the VoiceOver action is gated by the same closure")
    }
}
