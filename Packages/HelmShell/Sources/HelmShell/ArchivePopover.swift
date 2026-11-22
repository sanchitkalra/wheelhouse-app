import SwiftUI
import HelmCore
import HelmUI

/// "Archive · N" row that opens a popover listing the repo's archived projects.
struct ArchiveRowWithPopover: View {
    let model: ShellModel, repoId: String, count: Int
    @State private var open = false
    var body: some View {
        ArchiveRow(count: count) { open = true }
            .popover(isPresented: $open, arrowEdge: .trailing) { ArchivePopover(model: model, repoId: repoId) { open = false } }
    }
}

struct ArchivePopover: View {
    @Environment(\.helmTheme) private var t
    let model: ShellModel, repoId: String, onPick: () -> Void
    @State private var projects: [Project] = []
    @State private var filter = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Filter archived projects", text: $filter).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                .padding(.horizontal, 8).frame(height: 26).background(FieldBackground()).accessibilityLabel("Filter archived projects")
            let shown = Self.filtered(projects, filter)
            if shown.isEmpty { Text("No archived projects").font(Fonts.uiSmall).foregroundStyle(t.muted.color).padding(8) }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(shown) { p in
                        let age = RelativeAge.string(since: p.lastActiveAt, now: model.now)
                        Button { onPick(); model.viewArchived(p.id) } label: {
                            HStack(spacing: 6) {
                                Text(p.name).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(age).font(Fonts.uiSmall).foregroundStyle(t.muted.color)
                            }
                            .padding(.horizontal, 8).frame(height: Metrics.row).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("\(p.name), last active \(age) ago")
                    }
                }
            }
            .frame(maxHeight: 260)
        }
        .padding(8).frame(width: 280)
        .onAppear { projects = (try? model.store?.archivedProjects(repoId: repoId)) ?? [] }
    }
    /// Substring, case-insensitive, on the name (fuzzy search is M5).
    static func filtered(_ p: [Project], _ f: String) -> [Project] {
        let q = f.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? p : p.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }
}
