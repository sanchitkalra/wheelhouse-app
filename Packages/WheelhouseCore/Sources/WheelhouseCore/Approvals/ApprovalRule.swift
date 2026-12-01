import Foundation

/// An exact-command allowlist rule (docs/contracts/m5.md 1.1/1.2). `lastUsedAt`/`useCount` are derived, never stored.
public struct ApprovalRule: Equatable, Sendable, Identifiable {
    public var id: String, tool: String, pattern: String   // exact command, raw
    public var createdAt: Int, lastUsedAt: Int?, useCount: Int
    public init(id: String, tool: String = "Bash", pattern: String, createdAt: Int, lastUsedAt: Int? = nil, useCount: Int = 0) {
        self.id = id; self.tool = tool; self.pattern = pattern
        self.createdAt = createdAt; self.lastUsedAt = lastUsedAt; self.useCount = useCount
    }
}

public enum ApprovalRuleError: Error, Equatable, Sendable {
    case notBash, empty, tooLong(bytes: Int), containsNUL, containsInvisible
    public var message: String {
        switch self {
        case .notBash: "Only Bash commands can be allowlisted."
        case .empty: "Nothing to allow: the command is empty."
        case .tooLong: "This command is longer than 4096 bytes, so it can't be allowlisted."
        case .containsNUL, .containsInvisible: "This command contains invisible or control characters, so it can't be allowlisted."
        }
    }
}

public enum ApprovalRules {
    public static let maxCommandBytes = 4096

    /// Category Cc (except "\n", "\t"), Cf, Zl, Zp, Cs, Co, Cn, Zs other than U+0020, default-ignorable code points
    /// (e.g. U+3164, U+115F/1160, variation selectors) and U+2800 (blank braille).
    static func isInvisible(_ s: Unicode.Scalar) -> Bool {
        if s.properties.isDefaultIgnorableCodePoint || s.value == 0x2800 { return true }
        switch s.properties.generalCategory {
        case .control: return s != "\n" && s != "\t"
        case .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: return true
        case .spaceSeparator: return s != " "
        default: return false
        }
    }

    /// nil = creatable.
    public static func validate(tool: String, command: String) -> ApprovalRuleError? {
        guard tool.utf8.elementsEqual("Bash".utf8) else { return .notBash }
        if command.unicodeScalars.allSatisfy({ $0.properties.isWhitespace }) { return .empty }
        let n = command.utf8.count
        if n > maxCommandBytes { return .tooLong(bytes: n) }
        if command.unicodeScalars.contains("\0") { return .containsNUL }
        if command.unicodeScalars.contains(where: isInvisible) { return .containsInvisible }
        return nil
    }

    /// Byte-exact on (tool, command). Swift `String ==` is canonical equivalence and MUST NOT be used (I8).
    public static func match(_ rules: [ApprovalRule], tool: String, command: String) -> ApprovalRule? {
        guard tool.utf8.elementsEqual("Bash".utf8), !command.isEmpty else { return nil }
        return rules.first { $0.tool.utf8.elementsEqual("Bash".utf8) && command.utf8.elementsEqual($0.pattern.utf8) }
    }
}
