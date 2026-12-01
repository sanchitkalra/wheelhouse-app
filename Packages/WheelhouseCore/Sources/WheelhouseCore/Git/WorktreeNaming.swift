import Foundation

public enum WorktreeNaming {
    public static func slug(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var out = ""
        for u in folded.unicodeScalars {
            if (u.value >= 97 && u.value <= 122) || (u.value >= 48 && u.value <= 57) { out.unicodeScalars.append(u) }
            else if !out.hasSuffix("-") { out.append("-") }
        }
        let cut = String(out.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cut.isEmpty ? "project" : cut
    }
    public static func branch(forName name: String) -> String { slug(name) }
    public static func worktreePath(repoPath: String, slug: String) -> String {
        let repo = URL(fileURLWithPath: repoPath)
        return repo.deletingLastPathComponent().appendingPathComponent("\(repo.lastPathComponent)-\(slug)").path
    }
    public static func deduplicated(_ base: String, taken: (String) -> Bool) -> String {
        guard taken(base) else { return base }
        var n = 2
        while taken("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }
}
