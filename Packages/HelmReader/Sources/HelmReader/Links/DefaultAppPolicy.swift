import Foundation
import UniformTypeIdentifiers

public enum DefaultAppPolicy {
    public enum Action: Equatable, Sendable { case open, reveal }
    /// Contract 3.4. TODO(owner A): the stub always reveals (the safe answer: never launches anything).
    public static func action(forPath path: String, uti: UTType?) -> Action { .reveal }
}
