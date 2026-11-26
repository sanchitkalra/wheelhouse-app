import Foundation

// M6 contract 3.1. Owner: A.

public enum LinkIgnoreReason: Equatable, Sendable { case unsupportedScheme, notFound, notRegularFile, empty, tooLong }

public enum LinkTarget: Equatable, Sendable {
    case web(URL)                                         // http / https only
    case file(path: String, line: Int?, column: Int?)     // canonical (realpath) regular file
    case ignored(LinkIgnoreReason)                        // silent no-op; the reason is for logs/tests only
}
