import Foundation

/// M6 contract 3.2. Pure apart from the injected `FileProbing`. Everything that is not an existing regular file or an http(s) URL
/// is a silent `.ignored`.
public enum LinkResolver {
    static let maxBytes = 4096

    public static func resolve(_ raw: String, cwd: String, home: String, files: FileProbing) -> LinkTarget {
        guard raw.utf8.count <= maxBytes else { return .ignored(.tooLong) }
        let s = clean(raw)
        guard !s.isEmpty else { return .ignored(.empty) }

        var path = s
        if let scheme = scheme(of: s) {
            switch scheme.name.lowercased() {
            case "http", "https":
                guard let url = URL(string: s), let host = url.host, !host.isEmpty else { return .ignored(.unsupportedScheme) }
                return .web(url)
            case "file":
                guard let p = filePath(fromFileURL: scheme.rest) else { return .ignored(.unsupportedScheme) }
                path = p
            default: return .ignored(.unsupportedScheme)
            }
        }
        return resolveFile(path, cwd: cwd, home: home, files: files)
    }

    // MARK: cleaning (3.2.1)

    private static let pairs: [Character: Character] = ["(": ")", "[": "]", "<": ">", "\"": "\"", "'": "'", "`": "`"]

    static func clean(_ raw: String) -> String {
        var s = stripTrailing(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if let f = s.first, let l = s.last, s.count >= 2, pairs[f] == l { s = String(s.dropFirst().dropLast()) }
        return stripTrailing(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Drops trailing `. , ; :` and a `)` that has no matching `(` in the string.
    private static func stripTrailing(_ str: String) -> String {
        var s = Substring(str)
        while let l = s.last {
            if ".,;:".contains(l) { s = s.dropLast() }
            else if l == ")", s.filter({ $0 == ")" }).count > s.filter({ $0 == "(" }).count { s = s.dropLast() }
            else { break }
        }
        return String(s)
    }

    // MARK: scheme (3.2.2)

    /// A scheme is `[A-Za-z][A-Za-z0-9+.-]+:` (two characters or more: `C:\` is a drive, not a scheme) unless what follows the colon is only a line (and column) number: `Foo.swift:42`.
    static func scheme(of s: String) -> (name: String, rest: String)? {
        guard let m = s.firstMatch(of: #/^([A-Za-z][A-Za-z0-9+.\-]+):(.*)$/#.dotMatchesNewlines()) else { return nil }
        let rest = String(m.2)
        if rest.wholeMatch(of: #/\d{1,9}(:\d{1,9})?/#) != nil { return nil }
        return (String(m.1), rest)
    }

    /// `file:///a/b%20c`, `file://localhost/a`, `file:/a`. Host must be empty or `localhost`.
    private static func filePath(fromFileURL rest: String) -> String? {
        var p = rest
        if p.hasPrefix("//") {
            let after = p.dropFirst(2)
            let slash = after.firstIndex(of: "/") ?? after.endIndex
            let host = after[..<slash].lowercased()
            guard host.isEmpty || host == "localhost" else { return nil }
            p = String(after[slash...])
        }
        guard p.hasPrefix("/") else { return nil }
        return p.removingPercentEncoding
    }

    // MARK: paths (3.2.3 to 3.2.5)

    private static func resolveFile(_ input: String, cwd: String, home: String, files: FileProbing) -> LinkTarget {
        // A `#fragment` is dropped (`#L42` / `#L42C3` become the location) but a file literally named `a#b` is tried first.
        var bases: [(String, Int?, Int?)] = [(input, nil, nil)]
        if let hash = input.lastIndex(of: "#") {
            let head = String(input[..<hash]), frag = input[input.index(after: hash)...]
            let m = frag.wholeMatch(of: #/L(\d{1,9})(?:C(\d{1,9}))?/#)
            if !head.isEmpty { bases.append((head, m.flatMap { Int($0.1) }, m.flatMap { $0.2 }.flatMap { Int($0) })) }
        }
        // Candidates in order: the whole string (a file literally named `x:12`), then without the `:line[:col]` suffix; the
        // `a/` `b/` diff prefix variants only after every plain one has failed.
        var plain: [(String, Int?, Int?)] = []
        for (p, l0, c0) in bases {
            plain.append((p, l0, c0))
            if let m = p.wholeMatch(of: #/(.+?):(\d{1,9})(?::(\d{1,9}))?/#) { plain.append((String(m.1), Int(m.2), m.3.flatMap { Int($0) })) }
        }
        let stripped = plain.compactMap { c -> (String, Int?, Int?)? in
            (c.0.hasPrefix("a/") || c.0.hasPrefix("b/")) && c.0.count > 2 ? (String(c.0.dropFirst(2)), c.1, c.2) : nil
        }
        var sawNonRegular = false
        for (cand, l, c) in plain + stripped {
            guard let abs = absolute(cand, cwd: cwd, home: home), let real = files.realpath(abs) else { continue }
            guard files.kind(atPath: real) == .regular else { sawNonRegular = true; continue }
            return .file(path: real, line: l.flatMap { $0 > 0 ? $0 : nil }, column: c.flatMap { $0 > 0 ? $0 : nil })
        }
        return .ignored(sawNonRegular ? .notRegularFile : .notFound)
    }

    /// `~` and `~/x` use `home`, absolute stays, anything else is relative to `cwd`; lexically normalised (`.` and `..`).
    static func absolute(_ p: String, cwd: String, home: String) -> String? {
        guard !p.isEmpty else { return nil }
        let full: String
        if p == "~" { full = home }
        else if p.hasPrefix("~/") { full = home + "/" + p.dropFirst(2) }
        else if p.hasPrefix("/") { full = p }
        else { full = cwd + "/" + p }
        guard full.hasPrefix("/") else { return nil }
        var out: [Substring] = []
        for c in full.split(separator: "/", omittingEmptySubsequences: true) {
            if c == "." { continue }
            if c == ".." { _ = out.popLast(); continue }
            out.append(c)
        }
        return "/" + out.joined(separator: "/")
    }
}
