import SwiftUI
import WheelhouseUI

/// Static text for snapshots only (frame 2). Live panes host real terminals.
enum PaneFixtures {
    @ViewBuilder static func body(for s: PaneSession?) -> some View {
        if s?.isSubagent == true { SubagentFixture() }
        else {   // tail of the transcript, like a terminal scrolled to the bottom
            Color.clear.overlay(alignment: .bottomLeading) { TranscriptFixture().fixedSize(horizontal: false, vertical: true) }.clipped()
        }
    }
}

private struct SubagentFixture: View {
    @Environment(\.wheelhouseTheme) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("> Find every place CUB error codes are mapped and say which ones are safe to retry.")
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(t.panel.color)
            row("Search", "(pattern: \"CubErrorCode\", path: \"payments/src\")", "Found 6 files")
            row("Read", "(payments/src/main/java/com/example/payments/cub/CubErrorMapper.java)", "Read 88 lines (ctrl+r to expand)")
            row("Read", "(docs/vendors/cub-kyc-api-v2.3.md)", "Read 412 lines (ctrl+r to expand)")
            HStack(alignment: .top, spacing: 10) { Text("●"); Text("Mapped in CubErrorMapper. Against the v2.3 spec:") }.padding(.top, 4)
            Text("E503 SERVICE_BUSY        retry, backoff\nE429 RATE_LIMITED        retry after Retry-After\nE408 UPSTREAM_TIMEOUT    retry once, then manual\nE401 TOKEN_EXPIRED       refresh token, retry now\nE422 BIOMETRIC_MISMATCH  terminal, never retry")
                .padding(.leading, 18)
            Text("✱ Checking Feign retryer config…  (14s · ↑ 2.1k tokens · esc to interrupt)").foregroundStyle(t.secondary.color).padding(.top, 8)
            Spacer(minLength: 0)
        }
        .font(Fonts.mono).foregroundStyle(t.text.color).lineSpacing(2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.horizontal, 12).clipped()
    }
    private func row(_ name: String, _ arg: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 10) { Text("●"); Text(name).fontWeight(.medium) + Text(arg) }
            Text("⎿  " + note).foregroundStyle(t.muted.color).padding(.leading, 22)
        }.padding(.top, 4)
    }
}
