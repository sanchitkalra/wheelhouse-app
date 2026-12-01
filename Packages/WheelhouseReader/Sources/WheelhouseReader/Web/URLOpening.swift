import Foundation

public protocol URLOpening: Sendable {
    @MainActor func openInBrowser(_ u: URL)
    @MainActor func openInDefaultApp(_ path: String)
    @MainActor func reveal(_ path: String)
}

/// Records calls; opens nothing.
public final class FakeURLOpener: URLOpening, @unchecked Sendable {
    public enum Call: Equatable, Sendable { case browser(URL), defaultApp(String), reveal(String) }
    private let lock = NSLock()
    private var _calls: [Call] = []
    public init() {}
    public var calls: [Call] { lock.lock(); defer { lock.unlock() }; return _calls }
    private func add(_ c: Call) { lock.lock(); _calls.append(c); lock.unlock() }
    @MainActor public func openInBrowser(_ u: URL) { add(.browser(u)) }
    @MainActor public func openInDefaultApp(_ path: String) { add(.defaultApp(path)) }
    @MainActor public func reveal(_ path: String) { add(.reveal(path)) }
}
