import SwiftUI
import HelmUI

struct ReaderView: View {
    @Environment(\.helmTheme) private var t
    let model: ShellModel
    let fixtureContent: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if fixtureContent {
                    fileTab("PLAN.md", on: true, trailing: "xmark")
                    fileTab("BioKycCallbackHandler.java", on: false, badge: "editing")
                }
                Spacer(minLength: 0)
                ShellIconButton("arrow.up.left.and.arrow.down.right", label: "Reader focus mode", help: "Reader focus mode  ⇧⌘↩", active: model.readerFocused) { model.toggleReaderFocus() }
                    .padding(.trailing, 8)
            }
            .frame(height: Metrics.tabs)
            .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
            if fixtureContent { PlanFixture() }
            else if let path = model.readerDocPath {   // M6 renders it; M4 only records the path
                Text(path).font(Fonts.mono(11)).foregroundStyle(t.secondary.color).textSelection(.enabled).padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).accessibilityLabel("Document \(path)")
            }
            else { EmptyState(title: "No file open", message: "Files the agent edits or references open here.", systemImage: "doc.text").frame(maxHeight: .infinity) }
        }
        .background(t.reader.color)
    }
    private func fileTab(_ title: String, on: Bool, trailing: String? = nil, badge: String? = nil) -> some View {
        HStack(spacing: 7) {
            if on { Image(systemName: "doc").font(Fonts.icon(11)) }
            Text(title).lineLimit(1)
            if let badge { Text("● \(badge)").font(Fonts.uiSmall).foregroundStyle(t.working.color) }
            if let trailing { Image(systemName: trailing).font(Fonts.icon(8)).foregroundStyle(t.muted.color) }
        }
        .font(Fonts.ui).foregroundStyle((on ? t.text : t.secondary).color).padding(.horizontal, 12).frame(height: Metrics.tabs)
        .accessibilityElement(children: .combine)
    }
}
