import Foundation

/// Implemented by WebReaderHost; faked in tests. Main-actor because the real one owns a WKWebView.
@MainActor public protocol ReaderBridge: AnyObject {
    /// Queues until the page has posted `ready`.
    func send(_ m: HostMessage)
    var onMessage: ((WebMessage) -> Void)? { get set }
}

/// Records `sent`; `receive(_:)` simulates a JS -> Swift message.
@MainActor public final class FakeReaderBridge: ReaderBridge {
    public private(set) var sent: [HostMessage] = []
    public var onMessage: ((WebMessage) -> Void)?
    public init() {}
    public func send(_ m: HostMessage) { sent.append(m) }
    public func receive(_ m: WebMessage) { onMessage?(m) }
}
