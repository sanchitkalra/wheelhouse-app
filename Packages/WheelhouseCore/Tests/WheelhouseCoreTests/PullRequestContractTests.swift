import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md PullRequestSource. Coverage gap: GhPullRequestSource has no documented test seam (init, JSON parser),
// so ghOutputParsedIntoStates / ghMissingMapsToNotInstalled are not written.
@Suite struct PullRequestContractTests {
    @Test func fakeSourceDegradesToUnavailableReasons() async {
        for reason in [PullRequestResult.Reason.ghNotInstalled, .notSignedIn, .noGitHubRemote, .failed] {
            let src: any PullRequestSource = FakePullRequestSource(result: .unavailable(reason))
            #expect(await src.pullRequests(repoPath: "/r", branch: "b") == .unavailable(reason))
        }
    }
    @Test func fakeSourceReturnsList() async {
        let pr = PullRequestInfo(number: 7, title: "Retry", state: .draft, branch: "b", url: "https://x/7", updatedAt: 5)
        let r = await FakePullRequestSource(result: .list([pr])).pullRequests(repoPath: "/r", branch: "b")
        #expect(r == .list([pr]) && pr.id == 7)
        #expect(await FakePullRequestSource(result: .list([])).pullRequests(repoPath: "/r", branch: "b") == .list([]))
    }
    @Test func stateRawValues() {
        #expect(["open", "draft", "merged", "closed"].compactMap(PullRequestInfo.State.init(rawValue:)).count == 4)
    }
}
