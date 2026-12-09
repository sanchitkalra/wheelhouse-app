import Foundation

/// Identity of a repo's throwaway project (docs/contracts/mt.md section 1). Id-based only: name, path, branch never decide.
public enum Throwaway {
    public static let idPrefix = "throwaway:", displayName = "Throwaway"
    public static func projectID(forRepo repoID: String) -> String { idPrefix + repoID }
    public static func isThrowaway(projectID: String) -> Bool { projectID.hasPrefix(idPrefix) }
    public static func repoID(ofThrowaway projectID: String) -> String? {
        isThrowaway(projectID: projectID) ? String(projectID.dropFirst(idPrefix.count)) : nil
    }
}

extension Project { public var isThrowaway: Bool { Throwaway.isThrowaway(projectID: id) } }
