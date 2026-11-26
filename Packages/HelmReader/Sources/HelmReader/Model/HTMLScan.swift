import Foundation

public struct ExternalRef: Equatable, Sendable {
    public enum Kind: String, Sendable { case script, stylesheet, image, frame, media, font, `import`, form, metaRefresh }
    public var kind: Kind
    public var target: String
    public init(kind: Kind, target: String) { self.kind = kind; self.target = target }
}

public struct HTMLReport: Equatable, Sendable {
    public var needsScript: Bool
    public var externalRefs: [ExternalRef]
    public var inlineScriptCount: Int
    public init(needsScript: Bool = false, externalRefs: [ExternalRef] = [], inlineScriptCount: Int = 0) {
        self.needsScript = needsScript; self.externalRefs = externalRefs; self.inlineScriptCount = inlineScriptCount
    }
    /// Drives the notice bar (contract 6.4).
    public var isClean: Bool { !needsScript && externalRefs.isEmpty && inlineScriptCount == 0 }
}

public enum HTMLScan {
    /// Contract 6.4. TODO(owner C): the stub reports a clean page.
    public static func analyze(_ source: String) -> HTMLReport { HTMLReport() }
}
