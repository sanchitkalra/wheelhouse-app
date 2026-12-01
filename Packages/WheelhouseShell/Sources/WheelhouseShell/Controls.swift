import SwiftUI
import WheelhouseUI

/// Icon-only button: tooltip + VoiceOver label are mandatory.
struct ShellIconButton: View {
    @Environment(\.wheelhouseTheme) private var t
    @State private var hover = false
    let systemImage: String, label: String, help: String, active: Bool, action: () -> Void
    init(_ systemImage: String, label: String, help: String? = nil, active: Bool = false, action: @escaping () -> Void) {
        self.systemImage = systemImage; self.label = label; self.help = help ?? label; self.active = active; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage).font(Fonts.icon(13)).foregroundStyle((active ? t.text : t.secondary).color)
                .frame(width: 28, height: 24).contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill((hover ? t.hover : (active ? t.selected : nil))?.color ?? .clear))
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(help).accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// 1px divider with a wider drag target; `grows` = +1 when dragging right enlarges the pane, -1 when it shrinks it.
struct PaneDivider: View {
    @Environment(\.wheelhouseTheme) private var t
    let model: ShellModel   // told when a drag ends so layout persists once, not per tick
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>, grows: CGFloat, label: String
    @State private var start: CGFloat?
    var body: some View {
        Rectangle().fill(t.border.color).frame(width: Metrics.hairline)
            .padding(.horizontal, 2).contentShape(Rectangle())
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    let s = start ?? width; start = s; model.resizing = true
                    width = min(max(s + grows * v.translation.width, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in start = nil; model.endResize() })
            .accessibilityElement().accessibilityLabel(label).accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { d in
                width = min(max(width + (d == .increment ? 20 : -20) * grows, range.lowerBound), range.upperBound)
            }
    }
}

/// Transparent strip that lets the window be dragged by the title bar only.
struct WindowDragArea: NSViewRepresentable {
    private final class V: NSView { override var mouseDownCanMoveWindow: Bool { true } }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ v: NSView, context: Context) {}
}
