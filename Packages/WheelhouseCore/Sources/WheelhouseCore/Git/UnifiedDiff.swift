import Foundation

/// Pure parser for single-file `git diff` / `git diff --no-index` output (contract 5.2). Tolerant: unknown header lines are skipped.
public enum UnifiedDiff {
    public static func parse(_ text: String, path: String, baseLabel: String) -> FileDiff {
        var d = FileDiff(path: path, status: .unchanged, baseLabel: baseLabel)
        var sawHeader = false
        var hunk: DiffHunk?
        var oldLeft = 0, newLeft = 0, o = 0, n = 0   // declared lines still owed by the open hunk; running line numbers
        func closeHunk() { if let h = hunk { d.hunks.append(h) }; hunk = nil }

        for var line in lines(text) {
            if line.hasSuffix("\r") { line.removeLast() }   // CRLF diff text or CRLF file content: never part of the line
            if line.hasPrefix("@@"), let h = parseHunkHeader(line) {
                closeHunk()
                hunk = DiffHunk(header: line, oldStart: h.oldStart, newStart: h.newStart, lines: [])
                (o, n, oldLeft, newLeft) = (h.oldStart, h.newStart, h.oldCount, h.newCount)
                sawHeader = true; continue
            }
            let owed = oldLeft > 0 || newLeft > 0
            if hunk != nil, owed || !(line.hasPrefix("diff ") || line.hasPrefix("--- ") || line.hasPrefix("+++ ")) {
                switch line.first {
                case "+": hunk?.lines.append(DiffLine(k: .add, n: n, t: String(line.dropFirst()))); n += 1; newLeft = max(0, newLeft - 1); continue
                case "-": hunk?.lines.append(DiffLine(k: .del, o: o, t: String(line.dropFirst()))); o += 1; oldLeft = max(0, oldLeft - 1); continue
                case " ": hunk?.lines.append(DiffLine(k: .context, o: o, n: n, t: String(line.dropFirst()))); o += 1; n += 1
                          oldLeft = max(0, oldLeft - 1); newLeft = max(0, newLeft - 1); continue
                case "\\": hunk?.lines.append(DiffLine(k: .meta, t: line)); continue   // "\ No newline at end of file"
                case nil where owed:   // an editor stripped the single space of an empty context line
                    hunk?.lines.append(DiffLine(k: .context, o: o, n: n, t: "")); o += 1; n += 1
                    oldLeft = max(0, oldLeft - 1); newLeft = max(0, newLeft - 1); continue
                default: break
                }
            }
            // file header lines
            closeHunk()
            if line.hasPrefix("diff ") { sawHeader = true }
            else if line.hasPrefix("new file mode") { d.status = .added; sawHeader = true }
            else if line.hasPrefix("deleted file mode") { d.status = .deleted; sawHeader = true }
            else if line.hasPrefix("rename from ") { d.oldPath = String(line.dropFirst(12)); d.status = .renamed; sawHeader = true }
            else if line.hasPrefix("rename to ") { d.status = .renamed }
            else if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { d.binary = true; sawHeader = true }
            else if line.hasPrefix("--- /dev/null") { d.status = .added }
            else if line.hasPrefix("+++ /dev/null") { d.status = .deleted }
        }
        d.truncated = hunk != nil && (oldLeft > 0 || newLeft > 0)   // the text ended inside a hunk
        closeHunk()
        if sawHeader && d.status == .unchanged && (d.binary || !d.hunks.isEmpty) { d.status = .modified }
        return d
    }

    /// Splits on `\n` only (Swift's Character view would treat `\r\n` as one separator-less character).
    private static func lines(_ text: String) -> [String] {
        var out = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
        if out.last == "" { out.removeLast() }
        return out
    }

    /// `@@ -a[,b] +c[,d] @@ section`; a missing count is 1.
    private static func parseHunkHeader(_ s: String) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int)? {
        guard let m = s.firstMatch(of: #/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/#),
              let os = Int(m.1), let ns = Int(m.3) else { return nil }
        return (os, m.2.flatMap { Int($0) } ?? 1, ns, m.4.flatMap { Int($0) } ?? 1)
    }
}
