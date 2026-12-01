import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// One repo card in the new-project repo step: name, ~path, branch, "N worktrees" when more than one,
/// a check on the selected card and a focus ring on the highlighted one. 40pt tall.
struct RepoCardRow: View {
    @Environment(\.wheelhouseTheme) private var t
    let choice: RepoChoice
    let selected: Bool, highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(choice.name).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1)
                        if let b = choice.currentBranch { Text(b).font(Fonts.mono(11)).foregroundStyle(t.secondary.color).lineLimit(1) }
                        if choice.worktreeCount > 1 { Text("\(choice.worktreeCount) worktrees").font(Fonts.uiSmall).foregroundStyle(t.muted.color).lineLimit(1) }
                    }
                    Text(ProjectFormat.tilde(choice.path)).font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").font(Fonts.icon(12)).foregroundStyle(t.accent.color) }
            }
            .padding(.horizontal, 8).frame(height: 40).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(selected ? t.selected.color : .clear))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(highlighted ? t.accent.color : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(choice.name), \(ProjectFormat.tilde(choice.path))" + (choice.currentBranch.map { ", branch \($0)" } ?? "")
                            + (choice.worktreeCount > 1 ? ", \(choice.worktreeCount) worktrees" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
