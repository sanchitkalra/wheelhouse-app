import Foundation
import Observation

/// The panel behind a protocol (AppKit lives in Apps/Wheelhouse/CommandBarPanelController.swift), like `FolderPicking`.
@MainActor public protocol CommandBarPresenting: AnyObject {
    var isVisible: Bool { get }
    /// Shows the pre-built panel and focuses its text field. Remembers the window + first responder that had focus (never a view in the panel).
    func present(model: CommandBarModel)
    /// restoreFocus true: hand focus back to the remembered responder if it is still in its window, else call `onFocusFallback`.
    func dismiss(restoreFocus: Bool)
    var onFocusFallback: (@MainActor () -> Void)? { get set }   // ShellModel sets it to focusSelectedTerminal()
}

/// Records calls; `isVisible` toggles. For tests and previews.
@MainActor @Observable
public final class FakeCommandBarPresenter: CommandBarPresenting {
    public private(set) var isVisible = false
    public private(set) var presented = 0
    public private(set) var dismissals: [Bool] = []   // restoreFocus of each dismiss
    @ObservationIgnored public var onFocusFallback: (@MainActor () -> Void)?
    public init() {}
    public func present(model: CommandBarModel) { presented += 1; isVisible = true }
    public func dismiss(restoreFocus: Bool) {
        guard isVisible else { return }
        isVisible = false; dismissals.append(restoreFocus)
        if restoreFocus { onFocusFallback?() }   // a fake has no remembered responder, so the fallback is what restores focus
    }
}
