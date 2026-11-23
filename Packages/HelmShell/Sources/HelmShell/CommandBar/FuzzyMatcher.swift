import Foundation

/// Subsequence fuzzy matcher (docs/contracts/m5.md 2.4). Pure, deterministic, integer scores.
public enum FuzzyMatcher {
    static let maxScalars = 128

    /// nil = no match. Tokens: the query split on whitespace; ALL must match (AND, any order).
    /// Each token tries `title`; if it misses there it may match `subtitle` at half weight.
    public static func score(query: String, title: String, subtitle: String? = nil) -> Int? {
        score(Prepared(query), title: title, subtitle: subtitle)
    }

    /// The query folded once, for ranking many candidates.
    struct Prepared {
        var tokens: [Field]
        var ascii: [[UInt8]?]   // folded ASCII bytes of each token (nil = has non-ASCII), for the allocation-free reject
        var hasUpper: Bool
        init(_ q: String) {
            tokens = q.split(whereSeparator: \.isWhitespace).map { Field($0) }
            hasUpper = tokens.contains { $0.orig.contains { $0.properties.isUppercase } }
            ascii = tokens.map { t in t.folded.allSatisfy { $0.value < 128 } ? t.folded.map { UInt8($0.value) } : nil }
        }
    }

    static func score(_ q: Prepared, title: String, subtitle: String?) -> Int? {
        if q.tokens.isEmpty { return 0 }
        // cheap reject without allocating: every token must at least be a subsequence of the title or the subtitle
        for a in q.ascii {
            guard let a else { continue }
            if !quickSubsequence(a, title) && !(subtitle.map { quickSubsequence(a, $0) } ?? false) { return nil }
        }
        let tf = Field(title)
        let sf = subtitle.map { Field($0) }
        var total = 0
        for tok in q.tokens {
            if let v = tokenScore(tok, in: tf, hasUpper: q.hasUpper) { total += v }
            else if let sf, let v = tokenScore(tok, in: sf, hasUpper: q.hasUpper) { total += v / 2 }
            else { return nil }
        }
        return total
    }

    /// A string as original scalars plus folded scalars (same count, so indices line up).
    struct Field {
        var orig: [Unicode.Scalar], folded: [Unicode.Scalar]
        init<S: StringProtocol>(_ s: S) {
            var o = [Unicode.Scalar](); o.reserveCapacity(min(s.utf8.count, FuzzyMatcher.maxScalars))
            for u in s.unicodeScalars { if o.count == FuzzyMatcher.maxScalars { break }; o.append(u) }
            var f = o
            for i in f.indices { f[i] = FuzzyMatcher.fold(f[i]) }
            orig = o; folded = f
        }
    }

    static func fold(_ s: Unicode.Scalar) -> Unicode.Scalar {
        if s.value < 128 { return (65...90).contains(s.value) ? Unicode.Scalar(UInt8(s.value + 32)) : s }   // fast path: ASCII
        let f = String(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).unicodeScalars
        if f.count == 1, let one = f.first { return one }
        let l = String(s).lowercased().unicodeScalars
        if l.count == 1, let one = l.first { return one }
        return s
    }

    /// ASCII-only fast check; non-ASCII text answers "maybe" (the full path decides).
    private static func quickSubsequence(_ t: [UInt8], _ s: String) -> Bool {
        var s = s
        return s.withUTF8 { buf -> Bool in
            var i = 0
            for b in buf {
                if b >= 128 { return true }
                if (b >= 65 && b <= 90 ? b + 32 : b) == t[i] { i += 1; if i == t.count { return true } }
            }
            return false
        }
    }

    private static let separators = Set(" -_/.:\\()[]".unicodeScalars)
    private static let unreachable = Int.min / 2

    private static func isBoundary(_ f: Field, _ j: Int) -> Bool {
        if j == 0 { return true }
        if separators.contains(f.orig[j - 1]) { return true }
        return f.orig[j - 1].properties.isLowercase && f.orig[j].properties.isUppercase   // camelCase
    }

    private static func tokenScore(_ tok: Field, in f: Field, hasUpper: Bool) -> Int? {
        let m = tok.folded.count, n = f.folded.count
        guard m > 0, m <= n else { return nil }
        func here(_ i: Int, _ j: Int) -> Int {
            var v = 16
            if isBoundary(f, j) { v += 24; if j == 0 { v += 8 } }
            if hasUpper && tok.orig[i] == f.orig[j] { v += 2 }
            return v
        }
        // A contiguous occurrence always beats a scattered alignment of the same letters: score only the contiguous placements.
        var bestContiguous: Int?
        for s in 0...(n - m) where f.folded[s] == tok.folded[0] {
            var ok = true
            for i in 1..<max(m, 1) where f.folded[s + i] != tok.folded[i] { ok = false; break }
            if !ok { continue }
            let v = (0..<m).reduce(-min(s, 10) + 12 * (m - 1)) { $0 + here($1, s + $1) }
            if v > (bestContiguous ?? Int.min) { bestContiguous = v }
        }
        if let b = bestContiguous { return b + (f.folded.starts(with: tok.folded) ? (n == m ? 100 : 40) : 20) }

        // dp[a] = best score with token[i] matched at pos[i][a]
        let pos = tok.folded.map { c in f.folded.indices.filter { f.folded[$0] == c } }
        if pos.contains(where: \.isEmpty) { return nil }
        var prev = pos[0].map { here(0, $0) - min($0, 10) }
        for i in 1..<max(m, 1) {
            var cur = [Int](repeating: unreachable, count: pos[i].count)
            for (a, j) in pos[i].enumerated() {
                var best = unreachable
                for (b, k) in pos[i - 1].enumerated() where k < j && prev[b] > unreachable {
                    let gap = j - k - 1
                    best = max(best, prev[b] + (gap == 0 ? 12 : -min(3 * gap, 15)))
                }
                if best > unreachable { cur[a] = best + here(i, j) }
            }
            prev = cur
        }
        guard let best = prev.max(), best > unreachable else { return nil }
        return best   // not contiguous: no prefix/substring bonus
    }
}
