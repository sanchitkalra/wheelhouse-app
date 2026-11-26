import Foundation

public struct FileText: Equatable, Sendable {
    public var text: String
    public var bytes: Int
    public init(text: String, bytes: Int) { self.text = text; self.bytes = bytes }
}

public protocol FileLoading: Sendable {
    /// Size / UTF-8 checks happen here; text is never logged.
    func load(canonicalPath: String, kind: ContentKind) async throws -> FileText
}

/// Real loader. TODO(owner C): the stub is unreadable.
public struct ReaderFileLoader: FileLoading {
    public init() {}
    public func load(canonicalPath: String, kind: ContentKind) async throws -> FileText { throw FileLoadError.unreadable }
}

public enum FileLoadError: Error, Equatable, Sendable { case unreadable, notUTF8, tooLarge, binary }

/// Dictionary-backed loader for tests: `texts[path]`, or `errors[path]`; missing = unreadable.
public final class FakeLoader: FileLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var _texts: [String: String] = [:], _errors: [String: FileLoadError] = [:], _loads: [String] = []
    public init(texts: [String: String] = [:]) { _texts = texts }
    public var texts: [String: String] { get { sync { _texts } } set { sync { _texts = newValue } } }
    public var errors: [String: FileLoadError] { get { sync { _errors } } set { sync { _errors = newValue } } }
    public var loads: [String] { sync { _loads } }
    public func load(canonicalPath: String, kind: ContentKind) async throws -> FileText {
        let r = sync { () -> Result<String, FileLoadError> in
            _loads.append(canonicalPath)
            if let e = _errors[canonicalPath] { return .failure(e) }
            return _texts[canonicalPath].map { .success($0) } ?? .failure(.unreadable)
        }
        let t = try r.get()
        return FileText(text: t, bytes: t.utf8.count)
    }
    private func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
}
