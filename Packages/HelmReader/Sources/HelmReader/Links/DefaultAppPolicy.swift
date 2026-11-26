import Foundation
import UniformTypeIdentifiers

/// M6 contract 3.4 (R11): "Open in default app" never launches anything runnable; those are revealed in Finder instead.
public enum DefaultAppPolicy {
    public enum Action: Equatable, Sendable { case open, reveal }

    static let revealExtensions: Set<String> = ["command", "terminal", "app", "pkg", "dmg", "jar", "workflow", "scpt",
                                                "sh", "zsh", "bash", "csh", "ksh", "fish", "tool", "action", "mpkg", "bundle"]
    static let revealTypes: [UTType] = [.executable, .application, .unixExecutable, .shellScript, .script, .package, .bundle]

    /// `uti` is the file's type if the caller has one; when nil it is derived from the extension.
    public static func action(forPath path: String, uti: UTType?) -> Action {
        let ext = (path as NSString).pathExtension.lowercased()
        if revealExtensions.contains(ext) { return .reveal }
        let type = uti ?? (ext.isEmpty ? nil : UTType(filenameExtension: ext))
        if let type, revealTypes.contains(where: { type.conforms(to: $0) }) { return .reveal }
        // An execute bit with no recognised document type: a binary or a script without an extension.
        if type == nil || type == .data, FileManager.default.isExecutableFile(atPath: path) { return .reveal }
        return .open
    }
}
