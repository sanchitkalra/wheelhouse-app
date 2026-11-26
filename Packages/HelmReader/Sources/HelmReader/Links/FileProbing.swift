import Foundation

// M6 contract 3.1: the only file-system access of link resolution (fake in tests).

public enum FileProbeKind: Equatable, Sendable { case regular, directory, missing, other }

public protocol FileProbing: Sendable {
    /// Kind after resolving symlinks.
    func kind(atPath: String) -> FileProbeKind
    func realpath(_ path: String) -> String?
}

/// Real probe backed by the file system (stat follows symlinks; realpath canonicalises).
public struct FileManagerProbe: FileProbing {
    public init() {}
    public func kind(atPath path: String) -> FileProbeKind {
        var st = stat()
        guard stat(path, &st) == 0 else { return .missing }
        switch st.st_mode & S_IFMT {
        case S_IFREG: return .regular
        case S_IFDIR: return .directory
        default: return .other
        }
    }
    public func realpath(_ path: String) -> String? {
        guard let r = Darwin.realpath(path, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }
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
