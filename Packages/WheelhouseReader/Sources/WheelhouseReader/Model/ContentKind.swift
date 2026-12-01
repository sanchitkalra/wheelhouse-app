import Foundation

public enum ContentKind: Equatable, Sendable {
    case markdown, html, image
    case code(language: String)        // highlight.js language id, "plaintext" if unknown
    case binary                        // NUL in the first 8 KiB, or not valid UTF-8
    case tooLarge(bytes: Int)          // text > 5 MiB (images: > 25 MiB); never read

    public static let maxTextBytes = 5 * 1024 * 1024, maxImageBytes = 25 * 1024 * 1024, sniffBytes = 8 * 1024

    /// Contract 4.1: extension / well-known file name, then a size gate, then a sniff of `head`. Pure.
    public static func detect(path: String, size: Int, head: Data) -> ContentKind {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        let byName = wellKnown[name] ?? (ext.isEmpty ? nil : byExtension(ext))
        if byName == .image { return size > maxImageBytes ? .tooLarge(bytes: size) : .image }
        if size > maxTextBytes { return .tooLarge(bytes: size) }
        if let byName { return byName }
        let probe = head.prefix(sniffBytes)
        if probe.contains(0) || !isUTF8(probe) { return .binary }
        return .code(language: "plaintext")
    }

    /// A multi-byte character cut by the sniff window is not invalid text: drop a trailing *incomplete* sequence before judging.
    private static func isUTF8(_ d: Data) -> Bool {
        guard !d.isEmpty else { return true }
        var end = d.endIndex
        for back in 1...min(3, d.count) {
            let b = d[d.endIndex - back]
            if b & 0xC0 == 0x80 { continue }                       // continuation byte: keep looking for its lead
            let need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
            if need > back { end = d.endIndex - back }             // lead byte whose sequence is cut short
            break
        }
        return String(data: d[d.startIndex..<end], encoding: .utf8) != nil
    }

    private static func byExtension(_ ext: String) -> ContentKind? {
        if ["md", "markdown", "mdown"].contains(ext) { return .markdown }
        if ["html", "htm", "xhtml"].contains(ext) { return .html }
        if ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "ico", "tif", "tiff", "avif", "heic"].contains(ext) { return .image }
        return languages[ext].map { .code(language: $0) }
    }

    private static let wellKnown: [String: ContentKind] = [
        "makefile": .code(language: "makefile"), "gnumakefile": .code(language: "makefile"), "dockerfile": .code(language: "dockerfile"),
        ".gitignore": .code(language: "plaintext"), ".gitattributes": .code(language: "plaintext"), ".dockerignore": .code(language: "plaintext"),
        ".editorconfig": .code(language: "ini"), ".env": .code(language: "plaintext"), "license": .code(language: "plaintext"),
        "podfile": .code(language: "ruby"), "gemfile": .code(language: "ruby"), "rakefile": .code(language: "ruby"),
        "package.swift": .code(language: "swift"), "cmakelists.txt": .code(language: "cmake"),
        ".zshrc": .code(language: "bash"), ".bashrc": .code(language: "bash"), ".zprofile": .code(language: "bash"),
    ]
    /// highlight.js "common" build ids.
    private static let languages: [String: String] = [
        "swift": "swift", "java": "java", "kt": "kotlin", "kts": "kotlin", "ts": "typescript", "tsx": "typescript", "js": "javascript",
        "jsx": "javascript", "mjs": "javascript", "cjs": "javascript", "json": "json", "jsonl": "json", "py": "python", "rb": "ruby",
        "go": "go", "rs": "rust", "c": "c", "h": "c", "cc": "cpp", "cpp": "cpp", "cxx": "cpp", "hpp": "cpp", "m": "objectivec",
        "mm": "objectivec", "cs": "csharp", "php": "php", "pl": "perl", "lua": "lua", "r": "r", "sql": "sql", "sh": "bash",
        "bash": "bash", "zsh": "bash", "command": "bash", "yaml": "yaml", "yml": "yaml", "toml": "ini", "ini": "ini", "cfg": "ini",
        "xml": "xml", "plist": "xml", "css": "css", "scss": "scss", "less": "less", "diff": "diff", "patch": "diff", "graphql": "graphql",
        "gradle": "gradle", "properties": "properties", "makefile": "makefile", "mk": "makefile", "txt": "plaintext", "log": "plaintext",
        "csv": "plaintext", "text": "plaintext", "wasm": "wasm", "vue": "xml", "svelte": "xml",
    ]
}
