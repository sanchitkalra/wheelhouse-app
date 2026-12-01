import SwiftUI
import WheelhouseCore

public enum GlyphShape: String, Sendable, CaseIterable { case dot, diamond, check, ring, cross }

public extension SessionState {
    /// Shape is part of the meaning: never colour alone (WHEELHOUSE_PLAN.md §3.2).
    var glyphShape: GlyphShape { switch self { case .working: .dot; case .waiting: .diamond; case .done: .check; case .idle: .ring; case .error: .cross } }
    /// VoiceOver text.
    var spokenLabel: String { switch self { case .working: "Working"; case .waiting: "Waiting on you"; case .done: "Done"; case .idle: "Idle"; case .error: "Errored" } }
    func glyphColor(_ t: Theme) -> Tok { switch self { case .working: t.working; case .waiting: t.accent; case .error: t.error; case .done, .idle: t.muted } }
}

private struct Diamond: Shape { func path(in r: CGRect) -> Path { var p = Path(); p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY)); p.closeSubpath(); return p } }
private struct Check: Shape { func path(in r: CGRect) -> Path { var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.midY + r.height * 0.05)); p.addLine(to: CGPoint(x: r.width * 0.4, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); return p } }
private struct Cross: Shape { func path(in r: CGRect) -> Path { var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); return p } }

private struct FreezeMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { public var wheelhouseFreezeMotion: Bool { get { self[FreezeMotionKey.self] } set { self[FreezeMotionKey.self] = newValue } } }

/// Slow opacity pulse (1.8s cycle) for `.working`; static under Reduce Motion.
private struct Pulse: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.wheelhouseFreezeMotion) private var freeze
    @State private var dim = false
    func body(content: Content) -> some View {
        let on = active && !reduce && !freeze
        content.opacity(on && dim ? 0.35 : 1)
            .animation(on ? .easeInOut(duration: Metrics.pulse / 2).repeatForever(autoreverses: true) : nil, value: dim)
            .onAppear { if on { dim = true } }
    }
}

public struct StateGlyph: View {
    @Environment(\.wheelhouseTheme) private var t
    let state: SessionState, size: CGFloat
    public init(_ state: SessionState, size: CGFloat = 10) { self.state = state; self.size = size }
    public var body: some View {
        let c = state.glyphColor(t).color
        Group {
            switch state.glyphShape {
            case .dot: Circle().fill(c).frame(width: size * 0.7, height: size * 0.7)
            case .diamond: Diamond().fill(c).frame(width: size * 0.9, height: size * 0.9)
            case .check: Check().stroke(c, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: size * 0.75, height: size * 0.6)
            case .ring: Circle().strokeBorder(c, lineWidth: 1.3).frame(width: size * 0.7, height: size * 0.7)
            case .cross: Cross().stroke(c, style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).frame(width: size * 0.6, height: size * 0.6)
            }
        }
        .modifier(Pulse(active: state == .working))
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.spokenLabel)
    }
}
