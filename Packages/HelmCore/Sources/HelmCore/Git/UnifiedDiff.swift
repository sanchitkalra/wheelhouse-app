import Foundation

public enum UnifiedDiff {
    /// Pure parse of `git diff` output. TODO(owner A): real parser; the stub reports an unchanged file.
    public static func parse(_ text: String, path: String, baseLabel: String) -> FileDiff {
        FileDiff(path: path, status: .unchanged, baseLabel: baseLabel)
    }
}
