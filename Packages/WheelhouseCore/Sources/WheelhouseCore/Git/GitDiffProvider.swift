import Foundation

/// `git diff` of the merge-base with the default branch to the working tree (contract 5.2, decision 7).
/// Viewing a diff must never run a command the repository supplies, so: `--no-ext-diff --no-textconv` always, `core.fsmonitor`
/// off, and every configured clean/smudge/process filter replaced by `cat`. `GIT_OPTIONAL_LOCKS=0`: never contend with the agent.
public struct GitDiffProvider: DiffProviding {
    static let timeout: TimeInterval = 5
    static let maxBytes = 2 * 1024 * 1024
    let gitPath: String
    public init(gitPath: String = "/usr/bin/git") { self.gitPath = gitPath }

    public func hasChanges(path: String, worktree: String) async -> DiffAvailability {
        guard let d = try? await diff(path: path, worktree: worktree), d.binary || !d.hunks.isEmpty else { return .none }
        return .changes(baseLabel: d.baseLabel)
    }

    /// `FileDiff.path` is `path` as given (canonical, absolute).
    public func diff(path: String, worktree: String) async throws -> FileDiff {
        let wt = Self.real(worktree)
        guard let rel = Self.relative(path, to: wt) else { throw DiffError.notInWorktree }
        guard FileManager.default.isExecutableFile(atPath: gitPath) else { throw DiffError.gitFailed }
        guard try await git(wt, ["rev-parse", "--git-dir"]).ok else { throw DiffError.notARepo }
        let onDisk = FileManager.default.fileExists(atPath: path)
        var untracked = false
        if onDisk { untracked = try await !git(wt, ["ls-files", "--others", "--exclude-standard", "--", rel]).text.isEmpty }

        let out: Out
        var label = "HEAD"
        if untracked {   // all added; no-index exits 1 when the files differ
            out = try await git(wt, ["diff", "--no-index", "--no-ext-diff", "--no-textconv", "--no-color", "-U3", "--", "/dev/null", path], okStatuses: [0, 1])
        } else {
            let base = try await baseRef(wt)
            label = base.label
            out = try await git(wt, ["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames", "-U3", base.ref, "--", rel])
            guard out.ok else { throw DiffError.gitFailed }
            if out.text.isEmpty {
                guard try await git(wt, ["ls-files", "--error-unmatch", "--", rel]).ok else { throw DiffError.notInWorktree }   // unchanged but tracked is fine
            }
        }
        guard out.ok else { throw DiffError.gitFailed }
        var text = out.text, cut = false
        if text.utf8.count > Self.maxBytes {   // ponytail: the 5 s timeout bounds memory; stream and stop at the cap if a huge diff shows up
            cut = true
            text = String(decoding: text.utf8.prefix(Self.maxBytes), as: UTF8.self)
            if let nl = text.lastIndex(of: "\n") { text = String(text[...nl]) }
        }
        var d = UnifiedDiff.parse(text, path: path, baseLabel: label)
        d.truncated = d.truncated || cut
        return d
    }

    // MARK: base

    /// merge-base of HEAD and the default branch (origin's, else local `main`, `master`); HEAD (uncommitted only) when there is none.
    func baseRef(_ wt: String) async throws -> (ref: String, label: String) {
        guard try await git(wt, ["rev-parse", "--verify", "--quiet", "HEAD"]).ok else { return ("HEAD", "HEAD") }
        var names: [String] = []
        let o = try await git(wt, ["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"])
        let head = o.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if o.ok, head.hasPrefix("origin/") { names.append(String(head.dropFirst(7))) }
        names += ["main", "master"].filter { !names.contains($0) }
        for name in names {
            for ref in ["refs/remotes/origin/\(name)", "refs/heads/\(name)"] {
                guard try await git(wt, ["rev-parse", "--verify", "--quiet", ref]).ok else { continue }
                let mb = try await git(wt, ["merge-base", "HEAD", ref])
                let sha = mb.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if mb.ok, !sha.isEmpty { return (sha, name) }
            }
        }
        return ("HEAD", "HEAD")
    }

    // MARK: git

    struct Out { var ok: Bool; var text: String; var err: String }

    func git(_ dir: String, _ args: [String], okStatuses: Set<Int32> = [0]) async throws -> Out {
        let r = await ProcessRunner.run("/usr/bin/env", Self.envUnset + [gitPath] + (try await Self.safeConfig(self, dir)) + ["-C", dir, "--literal-pathspecs", "-c", "core.quotepath=false"] + args,
                                        env: ["GIT_PAGER": "cat", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C", "GIT_ATTR_NOSYSTEM": "1"],
                                        timeout: Self.timeout)
        if r.timedOut { throw DiffError.timedOut }
        if r.launchFailed { throw DiffError.gitFailed }
        return Out(ok: okStatuses.contains(r.status), text: r.stdout, err: r.stderr)
    }

    /// Variables that could redirect git or name a program (`env -u`; the runner can only add to the environment).
    static let envUnset = ["-u", "GIT_EXTERNAL_DIFF", "-u", "GIT_DIFF_OPTS", "-u", "GIT_DIR", "-u", "GIT_WORK_TREE", "-u", "GIT_INDEX_FILE"]

    /// `-c` overrides that keep repo config from running anything: no fsmonitor hook, no attributes file, filters become `cat`.
    static func safeConfig(_ p: GitDiffProvider, _ dir: String) async throws -> [String] {
        var args = ["-c", "core.fsmonitor=false", "-c", "core.attributesFile=/dev/null", "-c", "diff.external=", "-c", "core.pager=cat"]
        let r = await ProcessRunner.run("/usr/bin/env", ["-u", "GIT_DIR", p.gitPath, "-C", dir, "config", "--get-regexp", #"^filter\..*\.(clean|smudge|process|required)$"#],
                                        env: ["GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C"], timeout: timeout)
        if r.timedOut { throw DiffError.timedOut }
        var names = Set<String>()
        for line in r.stdout.split(separator: "\n") {
            let key = line.split(separator: " ", maxSplits: 1)[0]   // filter.<name>.<var>; the name may contain dots
            if let first = key.firstIndex(of: "."), let last = key.lastIndex(of: "."), first < last { names.insert(String(key[key.index(after: first)..<last])) }
        }
        for n in names.sorted() {
            args += ["-c", "filter.\(n).clean=cat", "-c", "filter.\(n).smudge=cat", "-c", "filter.\(n).process=cat", "-c", "filter.\(n).required=false"]
        }
        return args
    }

    // MARK: paths

    static func real(_ p: String) -> String {
        guard let r = Darwin.realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }

    /// `path` relative to `wt`, resolving symlinks in the directory part (the file itself may be gone: a deleted file).
    static func relative(_ path: String, to wt: String) -> String? {
        let url = URL(fileURLWithPath: path)
        // An existing file is resolved whole (a symlink inside the worktree that points outside is outside).
        let full = Darwin.access(path, F_OK) == 0 ? real(path) : real(url.deletingLastPathComponent().path) + "/" + url.lastPathComponent
        let prefix = wt.hasSuffix("/") ? wt : wt + "/"
        guard full.hasPrefix(prefix), full.count > prefix.count else { return nil }
        return String(full.dropFirst(prefix.count))
    }
}
