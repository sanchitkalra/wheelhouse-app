import Foundation

public enum ContentKind: Equatable, Sendable {
    case markdown, html, image
    case code(language: String)        // highlight.js language id, "plaintext" if unknown
    case binary                        // NUL in the first 8 KiB, or not valid UTF-8
    case tooLarge(bytes: Int)          // text > 5 MiB (images: > 25 MiB); never read

    /// Contract 4.1. TODO(owner C): the stub says plain text.
    public static func detect(path: String, size: Int, head: Data) -> ContentKind { .code(language: "plaintext") }
}
