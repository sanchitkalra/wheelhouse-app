import Foundation

public struct DocLink: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable { case plan, adr }
    public var id: String { path }
    public var kind: Kind, label: String, path: String
    public init(kind: Kind, label: String, path: String) { self.kind = kind; self.label = label; self.path = path }
}

/// Filesystem existence only; never reads contents.
public enum ProjectDocs {
    public static func detect(worktreeRoot: String, slug: String, branch: String?, planPath: String?) -> [DocLink] {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: worktreeRoot)
        var out: [DocLink] = []

        var plan: String?
        if let p = planPath, !p.isEmpty {
            // an absolute path is the user's explicit choice; a relative one may not climb out of the worktree with ".."
            let abs = p.hasPrefix("/") ? p : root.appendingPathComponent(p).path
            let inside = p.hasPrefix("/") || !p.split(separator: "/").contains("..")
            if inside, fm.fileExists(atPath: abs) { plan = abs }
        }
        if plan == nil {
            var candidates = ["PLAN.md", "docs/plans/\(slug).md"]
            if let b = branch, !b.isEmpty { candidates.append("docs/plans/\(b).md") }
            candidates.append("plans/\(slug).md")
            plan = candidates.map { root.appendingPathComponent($0).path }.first { fm.fileExists(atPath: $0) }
        }
        if let plan { out.append(DocLink(kind: .plan, label: URL(fileURLWithPath: plan).lastPathComponent, path: plan)) }

        let needles = [slug, branch ?? ""].filter { !$0.isEmpty }.map { $0.lowercased() }
        for dir in ["docs/adr", "docs/adrs", "docs/decisions", "adr"] {
            let url = root.appendingPathComponent(dir)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let names = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
            let hits = names.filter { n in !n.hasPrefix(".") && needles.contains { n.lowercased().contains($0) } }.prefix(2)
            out += hits.map { DocLink(kind: .adr, label: adrLabel($0), path: url.appendingPathComponent($0).path) }
            break
        }
        return out
    }

    private static func adrLabel(_ name: String) -> String {
        let digits = name.prefix { $0.isNumber }
        return digits.isEmpty ? URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent : "ADR \(digits)"
    }
}
