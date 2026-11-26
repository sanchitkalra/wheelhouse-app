import Testing
import Foundation
@testable import HelmReader

// docs/contracts/m6.md 3.3, R2, R3 (the ShellModel half of agentEditDoesNotOpenTab is in HelmShellTests/AgentEditDoesNotOpenTabTests).
@MainActor @Suite struct FileGrantsTests {
    @Test func onlyOpenGrants() {
        let r = ModelRig()
        #expect(!r.grants.isGranted("/work/a.md"))
        r.model.open(.web(URL(string: "https://example.com")!), origin: .terminalLink, worktree: nil)
        r.model.open(.ignored(.notFound), origin: .terminalLink, worktree: nil)
        r.model.open(.ignored(.unsupportedScheme), origin: .readerLink, worktree: nil)
        #expect(r.model.tabs.isEmpty)
        #expect(!r.grants.isGranted("/work/a.md"))
        r.open("/work/a.md")
        #expect(r.grants.isGranted("/work/a.md"), "open mints the grant")
        #expect(!r.grants.isGranted("/work/other.md"), "and only for that path")
    }
    @Test func everyUserOriginGrants() {
        for o in OpenOrigin.allCases {
            let r = ModelRig()
            r.open("/work/a.md", origin: o)
            #expect(r.grants.isGranted("/work/a.md"), "\(o)")
        }
    }
    @Test func grantTokenMapsToPathAndIsUnguessable() {
        let r = ModelRig()
        r.open("/work/a.md")
        let g = FileGrants()
        let t = g.grant(canonicalPath: "/work/a.md")
        #expect(g.path(for: t) == "/work/a.md")
        #expect(t.count >= 22, "128 bits of randomness need at least 22 base64url / 32 hex characters, got \(t.count)")
        #expect(t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }, "URL-path safe: \(t)")
    }
    @Test func tokenUnknownIsNil() {
        let g = FileGrants()
        _ = g.grant(canonicalPath: "/work/a.md")
        for t in ["", "x", "0000000000000000", "../a.md", "/work/a.md", "%2Fwork%2Fa.md"] { #expect(g.path(for: t) == nil, "\(t.debugDescription)") }
        #expect(!g.isGranted("/work/b.md") && !g.isGranted("") && !g.isGranted("/work/a.md/"))
        #expect(!g.isGranted("/WORK/A.MD"), "exact match, case-sensitive")
        #expect(!g.isGranted("/work/../work/a.md"), "no path normalisation: callers pass the canonical path")
    }
    @Test func revokeOnClose() {
        let r = ModelRig()
        let id = r.open("/work/a.md")
        let token = r.grants.grant(canonicalPath: "/work/a.md")   // same path: any token for it must die with the tab
        #expect(r.grants.path(for: token) == "/work/a.md")
        r.model.close(id!)
        #expect(!r.grants.isGranted("/work/a.md"))
        #expect(r.grants.path(for: token) == nil, "a revoked token is a 404")
    }
    @Test func revokeIsPerPath() {
        let g = FileGrants()
        let a = g.grant(canonicalPath: "/a"), b = g.grant(canonicalPath: "/b")
        g.revoke(canonicalPath: "/a")
        #expect(g.path(for: a) == nil && g.path(for: b) == "/b" && !g.isGranted("/a") && g.isGranted("/b"))
        g.revoke(canonicalPath: "/never")   // no crash
    }
    @Test func tokensAreUnique() {
        let g = FileGrants()
        let tokens = (0..<2000).map { g.grant(canonicalPath: "/p/\($0)") }
        #expect(Set(tokens).count == tokens.count)
        #expect(Set(tokens.map { g.path(for: $0) }).count == tokens.count)
        let h = FileGrants()
        #expect(h.grant(canonicalPath: "/p/0") != tokens[0], "tokens are random per registry, not derived from the path")
    }
    @Test func grantsAreThreadSafe() async {
        let g = FileGrants()
        await withTaskGroup(of: Void.self) { grp in
            for i in 0..<8 { grp.addTask { for j in 0..<300 { let p = "/t/\(i)/\(j)"; let t = g.grant(canonicalPath: p); _ = g.path(for: t); if j % 3 == 0 { g.revoke(canonicalPath: p) } } } }
        }
        #expect(g.isGranted("/t/0/1") && !g.isGranted("/t/0/0"))
    }
    @Test func noAgentOrigin() {
        // exhaustive switch: adding an `.agent` case breaks the build here AND the count below
        func name(_ o: OpenOrigin) -> String { switch o { case .terminalLink: "terminalLink"; case .readerLink: "readerLink"; case .userAction: "userAction" } }
        #expect(OpenOrigin.allCases.count == 3)
        #expect(Set(OpenOrigin.allCases.map(name)) == ["terminalLink", "readerLink", "userAction"])
        #expect(!OpenOrigin.allCases.contains { "\($0)".lowercased().contains("agent") })
    }
    @Test func watcherChangesNeverOpenTabs() async {
        let r = ModelRig()
        r.open("/work/open.md")
        let before = r.paths()
        for kind in [FileChange.Kind.created, .modified, .removed] {
            r.model.apply(FileChange(path: "/work/never-opened.md", kind: kind))
            r.watcher.send(FileChange(path: "/work/never-opened.md", kind: kind))
        }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(r.paths() == before, "R3: no code path from the watcher creates a tab")
        #expect(!r.grants.isGranted("/work/never-opened.md"))
    }
}
