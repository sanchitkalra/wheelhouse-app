import Foundation

public enum GitWorktreeError: Error, Equatable, Sendable {
    case gitNotFound
    case repoMissing(path: String)
    case notAGitRepo(path: String)
    case emptyRepo
    case invalidBranchName(String)
    case baseBranchMissing(String)
    case branchExists(String)
    case branchCheckedOut(branch: String, path: String)
    case branchMissing(String)
    case pathExists(String)
    case pathNotWritable(String)          // the parent folder that is missing or not writable
    case worktreeMissing(path: String)
    case dirtyTree(path: String)
    case gitFailed(stderr: String)
    case mainWorktree(path: String)

    /// The only place user-facing copy lives (docs/contracts/m4.md section 7).
    public var message: String {
        switch self {
        case .gitNotFound: "Git isn't installed. Run xcode-select --install, then try again."
        case .repoMissing(let p): "\(p) doesn't exist anymore."
        case .notAGitRepo(let p): "\(p) isn't inside a Git repository."
        case .emptyRepo: "This repository has no commits yet. Make an initial commit first."
        case .invalidBranchName(let b): "\"\(b)\" isn't a valid branch name."
        case .baseBranchMissing(let b): "Base branch \"\(b)\" doesn't exist."
        case .branchExists(let b): "A branch named \"\(b)\" already exists."
        case .branchCheckedOut(let b, let p): "Branch \"\(b)\" is already checked out at \(p)."
        case .branchMissing(let b): "Branch \"\(b)\" no longer exists."
        case .pathExists(let p): "\(p) already exists. Pick another folder name."
        case .pathNotWritable(let p): "Can't write to \(p). Pick another location."
        case .worktreeMissing(let p): "The worktree folder \(p) doesn't exist."
        case .dirtyTree(let p): "\(p) has uncommitted changes. Commit or stash them first."
        case .mainWorktree(let p): "\(p) is the repository's main checkout. Wheelhouse never removes or replaces it."
        case .gitFailed(let s): "Git failed: \(s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s)"
        }
    }

    /// Next free name for branchExists / pathExists ("x" -> "x-2" -> "x-3"); nil for other errors.
    public var suggestion: String? {
        switch self {
        case .branchExists(let b): return Self.bumped(b)
        case .pathExists(let p):
            var candidate = Self.bumped(p)
            while FileManager.default.fileExists(atPath: candidate) { candidate = Self.bumped(candidate) }
            return candidate
        default: return nil
        }
    }

    /// "x" -> "x-2", "x-2" -> "x-3".
    private static func bumped(_ s: String) -> String {
        if let dash = s.lastIndex(of: "-"), let n = Int(s[s.index(after: dash)...]), n >= 2 {
            return "\(s[..<dash])-\(n + 1)"
        }
        return s + "-2"
    }
}
