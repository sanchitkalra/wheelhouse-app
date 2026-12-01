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

/// Real loader: size gate, NUL / UTF-8 checks, reads off the main actor. Text is never logged.
public struct ReaderFileLoader: FileLoading {
    public init() {}
    public func load(canonicalPath: String, kind: ContentKind) async throws -> FileText {
        switch kind {
        case .tooLarge: throw FileLoadError.tooLarge
        case .binary: throw FileLoadError.binary
        default: break
        }
        return try await Task.detached(priority: .userInitiated) { try Self.read(canonicalPath) }.value
    }
    static func read(_ path: String) throws -> FileText {
        guard let h = FileHandle(forReadingAtPath: path) else { throw FileLoadError.unreadable }
        defer { try? h.close() }
        let data: Data
        do { data = try h.read(upToCount: ContentKind.maxTextBytes + 1) ?? Data() } catch { throw FileLoadError.unreadable }
        if data.count > ContentKind.maxTextBytes { throw FileLoadError.tooLarge }
        if data.prefix(ContentKind.sniffBytes).contains(0) { throw FileLoadError.binary }
        guard let text = String(data: data, encoding: .utf8) else { throw FileLoadError.notUTF8 }
        return FileText(text: text, bytes: data.count)
    }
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
