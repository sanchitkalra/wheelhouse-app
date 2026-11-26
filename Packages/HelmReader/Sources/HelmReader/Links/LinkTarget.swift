import Foundation

// M6 contract 3.1. Owner: A.

public enum LinkIgnoreReason: Equatable, Sendable { case unsupportedScheme, notFound, notRegularFile, empty, tooLong }

public enum LinkTarget: Equatable, Sendable {
    case web(URL)                                         // http / https only
    case file(path: String, line: Int?, column: Int?)     // canonical (realpath) regular file
    case ignored(LinkIgnoreReason)                        // silent no-op; the reason is for logs/tests only
}

public enum FileProbeKind: Equatable, Sendable { case regular, directory, missing, other }

public protocol FileProbing: Sendable {
    /// Kind after resolving symlinks.
    func kind(atPath: String) -> FileProbeKind
    func realpath(_ path: String) -> String?
}

/// Real probe backed by the file system. TODO(owner A): stub reports everything missing.
public struct FileManagerProbe: FileProbing {
    public init() {}
    public func kind(atPath: String) -> FileProbeKind { .missing }
    public func realpath(_ path: String) -> String? { nil }
}

/// Dictionary-backed probe: `files[path] = kind`; `links[path] = canonical`. Paths not listed are missing.
public final class FakeFileProbe: FileProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var _kinds: [String: FileProbeKind], _links: [String: String]
    public init(files: [String: FileProbeKind] = [:], links: [String: String] = [:]) { _kinds = files; _links = links }
    public var files: [String: FileProbeKind] { get { sync { _kinds } } set { sync { _kinds = newValue } } }
    public var links: [String: String] { get { sync { _links } } set { sync { _links = newValue } } }
    public func kind(atPath p: String) -> FileProbeKind { sync { _kinds[_links[p] ?? p] ?? .missing } }
    public func realpath(_ p: String) -> String? { sync { let c = _links[p] ?? p; return _kinds[c] == nil ? nil : c } }
    private func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
}
