import SwiftUI
import WheelhouseUI

/// Static sample text from design frame 1. Only rendered when `fixtureContent` is set (snapshots/previews).
struct TranscriptFixture: View {
    @Environment(\.wheelhouseTheme) private var t
    enum Line { case say(String), tool(String, String), note(String), ctx(Int, String), add(Int, String), del(Int, String) }
    static let lines: [Line] = [
        .say("I'll start with the current callback handler and how CUB errors surface."),
        .tool("Read", "(payments/src/main/java/com/example/payments/kyc/BioKycCallbackHandler.java)"),
        .note("Read 142 lines (ctrl+r to expand)"),
        .tool("Search", "(pattern: \"Retryable|RetryTemplate\", path: \"payments/src\")"),
        .note("Found 0 files"),
        .say("No retry exists today: a 503 from CubKycClient throws straight to the DLQ.\nPlan: a small KycRetryScheduler backed by kyc_callback_attempts, backoff\n30s → 2m → 8m → 30m → 2h, honouring Retry-After on 429."),
        .tool("Write", "(payments/src/main/resources/db/migration/V87__kyc_callback_attempts.sql)"),
        .note("Wrote 14 lines to V87__kyc_callback_attempts.sql"),
        .tool("Update", "(payments/src/main/java/com/example/payments/kyc/BioKycCallbackHandler.java)"),
        .note("Updated BioKycCallbackHandler.java with 6 additions and 2 removals"),
        .ctx(58, "  @Transactional"), .ctx(59, "  public void handle(KycCallback cb) {"),
        .del(60, "  var res = cubKycClient.verify(cb.ref());"), .del(61, "  kycStore.complete(cb.ref(), res);"),
        .add(60, "  if (attempts.isTerminal(cb.ref())) return;"), .add(61, "  try {"),
        .add(62, "    var res = cubKycClient.verify(cb.ref());"), .add(63, "    kycStore.complete(cb.ref(), res);"),
        .add(64, "  } catch (CubUnavailableException e) {"), .add(65, "    retryScheduler.schedule(cb.ref(), e.retryAfter());"),
        .add(66, "  }"), .ctx(67, "  }"),
        .say("Now I'll run the handler tests."),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(Self.lines.enumerated()), id: \.offset) { _, l in row(l) }
            approval.padding(.top, 10)
            Spacer(minLength: 0)
        }
        .font(Fonts.mono).foregroundStyle(t.text.color).lineSpacing(2)
        .padding(.horizontal, 20).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
    }
    @ViewBuilder private func row(_ l: Line) -> some View {
        switch l {
        case .say(let s): HStack(alignment: .top, spacing: 10) { Text("●"); Text(s) }.padding(.top, 6)
        case .tool(let n, let a): HStack(alignment: .top, spacing: 10) { Text("●").foregroundStyle(t.working.color); Text(n).fontWeight(.medium) + Text(a) }.padding(.top, 6)
        case .note(let s): Text("⎿  " + s).foregroundStyle(t.muted.color).padding(.leading, 22)
        case .ctx(let n, let s): code(n, " ", s, nil)
        case .add(let n, let s): code(n, "+", s, t.working.color.opacity(0.16))
        case .del(let n, let s): code(n, "-", s, t.error.color.opacity(0.16))
        }
    }
    private func code(_ n: Int, _ mark: String, _ s: String, _ bg: Color?) -> some View {
        Text("\(n) \(mark) \(s)").foregroundStyle(bg == nil ? t.secondary.color : t.text.color)
            .padding(.leading, 40).frame(maxWidth: .infinity, alignment: .leading).background(bg ?? .clear)
    }
    private var approval: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bash command").fontWeight(.medium)
            Text("  ./gradlew :payments:test --tests \"*BioKycCallback*\"\n  Run Bio-KYC callback handler tests")
            Text("Do you want to proceed?").padding(.top, 4)
            Text("❯ 1. Yes").foregroundStyle(t.accentFg.color)
            Text("  2. Yes, and don't ask again for ./gradlew :payments:test commands\n  3. No, and tell Claude what to do differently (esc)")
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.accentLine.color, lineWidth: Metrics.hairline * 1.5))
    }
}

struct PlanFixture: View {
    @Environment(\.wheelhouseTheme) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("docs/plans/bio-kyc-retry.md · updated by agent 4m ago").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            Text("Bio-KYC retry flow").font(Fonts.icon(20, weight: .semibold))
            p("Retry Bio-KYC verification when CUB is briefly unavailable, without ever completing the same KYC twice.")
            h("Problem")
            p("During CUB's morning peak the verify endpoint returns `503 SERVICE_BUSY`. The handler throws, the callback dead-letters, and ops replays it by hand.")
            h("Approach")
            p("1. Persist attempts in `kyc_callback_attempts` so restarts keep the count.\n2. Backoff `30s → 2m → 8m → 30m → 2h`, max 5. Honour `Retry-After` on 429.\n3. Idempotent on `cb.ref`: a duplicate callback after success is a no-op.\n4. After the 5th failure, mark `KYC_MANUAL_REVIEW` and post to #kyc-ops.")
            h("Schema")
            Text("create table kyc_callback_attempts (\n  ref        text primary key,\n  attempt    smallint not null default 0,\n  next_at    timestamptz,\n  last_error text\n);")
                .font(Fonts.monoSmall).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.hover.color))
            h("Open questions")
            p("Retry on 429? Yes, honour `Retry-After`.\nDoes CUB dedupe repeated verify calls on their side?\nAlert threshold for #kyc-ops")
            Spacer(minLength: 0)
        }
        .foregroundStyle(t.text.color).padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
    }
    private func h(_ s: String) -> some View { Text(s).font(Fonts.uiMedium).padding(.top, 8) }
    private func p(_ s: String) -> some View {
        Text((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
            .foregroundStyle(t.secondary.color).lineSpacing(4)
    }
}
