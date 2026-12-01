import Foundation
import WheelhouseCore

/// Tab state machine (contract 4.4), debounce (4.5) and the watcher feed.
extension ReaderModel {
    /// From the watcher (tests call it directly).
    public func apply(_ c: FileChange) {
        guard let tab = tabs.first(where: { $0.path == c.path }) else { return }
        let id = tab.id, active = id == activeID
        switch c.kind {
        case .removed:
            guard tab.load != .deleted else { return }
            mutate(id) { $0.load = .deleted }
            reloadTasks[c.path]?.cancel(); reloadTasks[c.path] = nil; debouncer.fired(c.path)
            settleTasks[id]?.cancel()
        case .created, .modified:
            let now = clock()
            mutate(id) {
                if case .editing = $0.freshness {} else { $0.freshness = .editing(since: now) }
                switch $0.load { case .deleted, .failed: $0.load = .loading; default: break }   // recovers silently
            }
            settleTasks[id]?.cancel()
            if active { scheduleReload(path: c.path) } else { stale.insert(id); scheduleSettle(id) }
        }
    }

    func scheduleReload(path: String) {
        debouncer.note(path, at: Date())
        reloadTasks[path]?.cancel()
        guard let fire = debouncer.fireTime(for: path) else { return }
        let delay = max(0, fire.timeIntervalSinceNow)
        reloadTasks[path] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.fireReload(path: path)
        }
    }
    private func fireReload(path: String) {
        debouncer.fired(path); reloadTasks[path] = nil
        guard let tab = tabs.first(where: { $0.path == path }) else { return }
        if tab.id == activeID { startLoad(tab.id) } else { stale.insert(tab.id) }
    }

    func scheduleSettle(_ id: String) {
        settleTasks[id]?.cancel()
        settleTasks[id] = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.settleDelay))
            guard !Task.isCancelled else { return }
            let now = self.clock()
            self.mutate(id) { if case .editing = $0.freshness { $0.freshness = .settled; $0.updatedAt = now } }
        }
    }

    /// Reads the tab's file off the main actor and applies it if nothing newer was started meanwhile.
    func startLoad(_ id: String) {
        guard let tab = tab(id) else { return }
        let seq = (loadSeq[id] ?? 0) + 1
        loadSeq[id] = seq
        if tab.kind == .binary || { if case .tooLarge = tab.kind { true } else { false } }() {   // a big file shrinking / a binary becoming text
            let k = ContentKind.detect(path: tab.path, size: Self.fileSize(tab.path), head: Data())
            mutate(id) { $0.kind = k; if case .tooLarge = k { $0.load = .failed(.tooLarge) } }
            if case .tooLarge = k { return }
        }
        if tab.load != .ready { mutate(id) { $0.load = .loading } }
        let started = ContinuousClock.now, path = tab.path, kind = self.tab(id)?.kind ?? tab.kind, loader = loader
        Task { [weak self] in
            let result: Result<FileText, FileLoadError>
            do { result = .success(try await loader.load(canonicalPath: path, kind: kind)) }
            catch let e as FileLoadError { result = .failure(e) }
            catch { result = .failure(.unreadable) }
            let d = started.duration(to: .now)
            self?.finishLoad(id, seq: seq, result: result, ms: Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)
        }
    }

    private func finishLoad(_ id: String, seq: Int, result: Result<FileText, FileLoadError>, ms: Double) {
        guard loadSeq[id] == seq, let tab = tab(id), tab.load != .deleted else { return }   // a late result never resurrects a deleted tab
        let wasPresent = tab.updatedAt != nil
        switch result {
        case .success(let ft):
            if id == activeID { content = (id, ft.text) }
            let now = clock()
            mutate(id) { $0.load = .ready; $0.updatedAt = now }
            log.event("loaded", tabID: id, kind: Self.kindName(tab.kind), bytes: ft.bytes, ms: ms, path: tab.path)
            if id == activeID {
                revision += 1
                htmlReport = tab.kind == .html ? HTMLScan.analyze(ft.text) : nil
                if case .editing = self.tab(id)?.freshness { scheduleSettle(id) }
                if tab.mode == .diff { loadDiff(id, update: true) } else { updateActive() }
            }
            refreshDiffAvailability(id)
        case .failure(let e):
            let failure: TabFailure = switch e { case .unreadable: .unreadable; case .notUTF8: .notUTF8; case .tooLarge: .tooLarge; case .binary: .binary }
            if e == .unreadable, wasPresent, !FileManager.default.fileExists(atPath: tab.path) { mutate(id) { $0.load = .deleted }; return }
            mutate(id) {
                if e == .binary { $0.kind = .binary } else if e == .tooLarge { $0.kind = .tooLarge(bytes: Self.fileSize(tab.path)) }
                $0.load = .failed(failure)
            }
            log.event("loadFailed", tabID: id, kind: Self.kindName(tab.kind), path: tab.path)
            if id == activeID { content = nil; htmlReport = nil; shown = nil }
        }
    }

    /// `hasDiff` is computed at open and after each reload; the toggle is disabled while it is `.none`.
    func refreshDiffAvailability(_ id: String) {
        guard let tab = tab(id), let wt = worktrees[id] else { return }
        switch tab.kind { case .markdown, .html, .code: break; default: return }
        let diffs = diffs, path = tab.path
        Task { [weak self] in
            let a = await diffs.hasChanges(path: path, worktree: wt)
            guard let self else { return }
            self.mutate(id) { $0.hasDiff = a }
            if a == .none, self.tab(id)?.mode == .diff { self.setMode(.content, for: id) }
        }
    }

    /// Fetches the diff for the active tab, then shows it (`update`: the tab is already showing a diff, keep scroll).
    func loadDiff(_ id: String, update: Bool = false) {
        guard let tab = tab(id), let wt = worktrees[id] else { return }
        let diffs = diffs, path = tab.path
        Task { [weak self] in
            let result = try? await diffs.diff(path: path, worktree: wt)
            guard let self, self.activeID == id, self.tab(id)?.mode == .diff else { return }
            guard let result else { self.mutate(id) { $0.load = .failed(.diffUnavailable) }; return }
            self.diff = (id, result)
            self.mutate(id) { if $0.load == .failed(.diffUnavailable) { $0.load = .ready } }
            if update { self.updateActive() } else { self.showActive() }
        }
    }
}
