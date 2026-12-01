import Foundation

/// Folder chooser. The only real implementation (NSOpenPanel) lives in Apps/Wheelhouse; tests inject `FakeFolderPicker`.
public protocol FolderPicking {
    @MainActor func pickFolder(message: String) async -> URL?
}

@MainActor public final class FakeFolderPicker: FolderPicking {
    public var url: URL?
    public private(set) var messages: [String] = []
    public init(url: URL? = nil) { self.url = url }
    public func pickFolder(message: String) async -> URL? { messages.append(message); return url }
}
