import Testing
import Foundation
import WheelhouseCore
import WheelhouseReader
@testable import WheelhouseShell

// docs/contracts/m6.md R3 (`agentEditDoesNotOpenTab`): no code path from AgentEvent, wheelhoused pushes, session state, or the watcher creates a tab.
@MainActor @Suite struct AgentEditDoesNotOpenTabTests {
    @Test func agentEditDoesNotOpenTab() async throws {
        let r = try ReaderRig()
        let s = try r.session()
        let edited = r.addFile("src/Edited.swift", text: "let a = 1\n")
        let open = r.open("PLAN.md")
        let before = r.reader().tabs.map(\.id)
        let sizeBefore = r.size
        // 1. a fileEdited event as wheelhoused records it (WheelhouseIPC/Daemon: kind "fileEdited", body {"file": path}), then the shell refreshes from the store
        try r.e.store.recordEvent(sessionId: s, kind: "fileEdited", payloadJSON: #"{"file":"\#(edited)"}"#, at: r.e.t0Int + 700)
        r.model.refresh()
        // 2. wheelhoused state pushes: working, waiting (with a permission), done
        for st in [SessionState.working, .waiting, .idle, .done] {
            try r.e.store.setSessionState(id: s, state: st, reason: "edit", at: r.e.t0Int + 800)
            r.model.refresh()
        }
        // 3. the watcher reports the edited file and the open one
        for kind in [FileChange.Kind.created, .modified, .removed, .modified] {
            r.watcher.send(FileChange(path: edited, kind: kind))
            r.reader().apply(FileChange(path: edited, kind: kind))
        }
        r.watcher.send(FileChange(path: r.wt + "/PLAN.md", kind: .modified))
        try await Task.sleep(for: .milliseconds(300))
        #expect(r.reader().tabs.map(\.id) == before && r.reader().tabs.count == 1, "tabs unchanged: only the user's open creates one")
        #expect(!r.reader().tabs.contains { $0.path == edited } && !r.grants.isGranted(edited), "no grant minted for an agent path")
        #expect(r.reader().tabs.first?.id == open)
        #expect(r.size == sizeBefore, "and the reader does not even change size")
        for m in r.model.readerModels.values where m !== r.reader() { #expect(m.tabs.isEmpty) }
    }
    @Test func hiddenReaderStaysHiddenOnAgentEdit() async throws {
        let r = try ReaderRig(); let s = try r.session()
        r.model.perform(.toggleReader); #expect(r.size == .hidden)
        let edited = r.addFile("x.swift")
        try r.e.store.recordEvent(sessionId: s, kind: "fileEdited", payloadJSON: #"{"file":"\#(edited)"}"#, at: r.e.t0Int + 700)
        r.model.refresh(); r.reader().apply(FileChange(path: edited, kind: .modified))
        #expect(r.size == .hidden && r.reader().tabs.isEmpty)
    }
    @Test func noCodePathWithAnAgentOrigin() {
        let src = SourceFiles.all.map(\.text).joined(separator: "\n")
        #expect(!src.contains("origin: .agent"), "there is no agent origin to pass")
        for f in SourceFiles.all where f.text.contains("fileEdited") { #expect(!f.text.contains("openInReader") && !f.text.contains(".open("), "\(f.name) mixes fileEdited with a reader open") }
    }
}
