import SwiftUI

public extension Fonts {
    /// Project name in the project view header.
    static var title: Font { .system(size: 22, weight: .semibold) }
    /// "TODOS" / "PULL REQUESTS" / day headers: apply `.textCase(.uppercase)` and `.tracking(0.6)` at the call site (see `SectionLabel`).
    static var caption: Font { .system(size: 10.5, weight: .medium) }
}

/// Live (solid outline) / Archived (dashed outline) badge.
public struct StatusBadge: View {
    @Environment(\.wheelhouseTheme) private var t
    let text: String, dashed: Bool
    public init(_ text: String, dashed: Bool = false) { self.text = text; self.dashed = dashed }
    public var body: some View {
        Text(text).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).padding(.horizontal, 6).frame(height: 18)
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusChip).stroke(t.borderStrong.color, style: StrokeStyle(lineWidth: Metrics.hairline, dash: dashed ? [3, 2] : [])))
            .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

/// Small caps section label ("TODOS", day headers).
public struct SectionLabel: View {
    @Environment(\.wheelhouseTheme) private var t
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(Fonts.caption).textCase(.uppercase).tracking(0.6).foregroundStyle(t.muted.color)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Header action button: bordered, or filled (`primary`) with an optional key hint.
public struct WheelhouseButtonLabel: View {
    @Environment(\.wheelhouseTheme) private var t
    @Environment(\.isEnabled) private var enabled
    let title: String, systemImage: String?, hint: String?, primary: Bool, chevron: Bool
    public init(_ title: String, systemImage: String? = nil, hint: String? = nil, primary: Bool = false, chevron: Bool = false) {
        self.title = title; self.systemImage = systemImage; self.hint = hint; self.primary = primary; self.chevron = chevron
    }
    public var body: some View {
        HStack(spacing: 8) {
            if let systemImage { Image(systemName: systemImage).font(Fonts.icon(11)) }
            Text(title).font(Fonts.ui)
            if chevron { Image(systemName: "chevron.down").font(Fonts.icon(8, weight: .semibold)) }
            if let hint {
                Text(hint).font(Fonts.mono(10.5)).padding(.horizontal, 5).frame(height: 16)
                    .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).stroke(((primary ? t.terminal : t.muted)).color.opacity(0.5), lineWidth: Metrics.hairline))
            }
        }
        .foregroundStyle((primary ? t.terminal : t.secondary).color).padding(.horizontal, 12).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(primary ? t.text.color : .clear))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.borderStrong.color, lineWidth: primary ? 0 : Metrics.hairline))
        .opacity(enabled ? 1 : 0.45).contentShape(Rectangle())
    }
}
