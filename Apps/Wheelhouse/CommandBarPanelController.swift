import AppKit
import SwiftUI
import Observation
import WheelhouseShell
import WheelhouseUI

/// The ⌘K panel (WHEELHOUSE_PLAN.md §4.1: the one NSPanel). Built once shortly after launch, then only ordered in and out; it never takes the
/// app's activation, and remembers which window and responder had focus so esc can hand it straight back (m5.md 2.7).
@MainActor
final class CommandBarPanelController: NSObject, CommandBarPresenting, NSWindowDelegate, Observable {
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private weak var shell: ShellModel?
    private let registrar = ObservationRegistrar()
    private var visible = false
    private var panel: KeyPanel?
    private var host: NSHostingView<AnyView>?
    private weak var returnWindow: NSWindow?
    private weak var returnResponder: NSResponder?
    private var monitor: Any?
    private var anchorTop: CGFloat = 0
    var onFocusFallback: (@MainActor () -> Void)?

    /// Observable (the menu's enabled state follows it).
    var isVisible: Bool {
        registrar.access(self, keyPath: \.isVisible)
        return visible
    }
    private func setVisible(_ v: Bool) { registrar.withMutation(of: self, keyPath: \.isVisible) { visible = v } }

    init(shell: ShellModel) {
        self.shell = shell
        super.init()
        #if DEBUG
        shell.commandBar.onOpenBegin = { PerfProbe.beginOpen() }
        #endif
        // pre-build once the first window has settled, so the first open is no slower than the rest
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.prebuild() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak shell] _ in
            MainActor.assumeIsolated { shell?.reloadCommandBarCaches() }
        }
    }

    func prebuild() {
        guard panel == nil else { return }
        guard let shell else { return }
        let h = NSHostingView(rootView: AnyView(CommandBarView(model: shell.commandBar) { [weak self] in self?.resize(height: $0) }.wheelhouseTheme()))
        h.frame = NSRect(x: 0, y: 0, width: CommandBarView.width, height: 200)
        let p = KeyPanel(contentRect: h.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = h
        p.isFloatingPanel = true; p.level = .floating; p.hasShadow = true; p.isOpaque = false; p.backgroundColor = .clear
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.isMovable = false
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.setAccessibilityLabel("Command bar"); p.delegate = self
        panel = p; host = h
        h.layoutSubtreeIfNeeded()   // lays the view out (and loads fonts) while nobody is waiting
    }

    // MARK: CommandBarPresenting
    func present(model: CommandBarModel) {
        guard !visible else { return }
        prebuild()
        guard let panel, let host else { return }
        let key = NSApp.keyWindow
        returnWindow = key; returnResponder = key?.firstResponder
        host.layoutSubtreeIfNeeded()
        let h = min(host.fittingSize.height, CommandBarView.maxHeight)
        let base = key?.frame ?? NSApp.mainWindow?.frame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        anchorTop = base.maxY - 88
        panel.setFrame(NSRect(x: base.midX - CommandBarView.width / 2, y: anchorTop - h, width: CommandBarView.width, height: h), display: false)
        setVisible(true)
        installMonitor()
        panel.makeKeyAndOrderFront(nil)
        model.requestFocus()
        #if DEBUG
        DispatchQueue.main.async { CATransaction.begin(); CATransaction.setCompletionBlock { PerfProbe.endOpen() }; CATransaction.commit() }
        #endif
    }

    func dismiss(restoreFocus: Bool) {
        guard visible else { return }
        setVisible(false)
        removeMonitor()
        panel?.orderOut(nil)
        if restoreFocus { restore() }
        returnWindow = nil; returnResponder = nil
    }

    /// Re-key the original window and responder; if either is gone, ShellModel's fallback focuses the selected terminal.
    private func restore() {
        if let w = returnWindow, w.isVisible {
            w.makeKey()
            if let r = returnResponder, (r as? NSView)?.window === w, w.makeFirstResponder(r) { return }
        }
        onFocusFallback?()
    }

    // MARK: window
    /// Losing key status by a click elsewhere dismisses without restoring: the click chose the new focus.
    func windowDidResignKey(_ notification: Notification) {
        if visible { dismiss(restoreFocus: false) }
    }

    private func resize(height: CGFloat) {
        guard let panel, height > 0 else { return }
        let h = min(height, CommandBarView.maxHeight)
        guard abs(panel.frame.height - h) > 0.5 else { return }
        panel.setFrame(NSRect(x: panel.frame.minX, y: anchorTop - h, width: CommandBarView.width, height: h), display: true)
    }

    // MARK: keys
    /// Keys go to the model, not to SwiftUI's text field (which would swallow ↩, ⌘↩ and the arrows). Typing still reaches the field.
    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let consumed = MainActor.assumeIsolated { self?.handle(e) ?? false }
            return consumed ? nil : e
        }
    }
    private func removeMonitor() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }

    private func handle(_ e: NSEvent) -> Bool {
        guard visible, e.window === panel else { return false }
        if (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }   // IME composition owns these keys
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let key: CommandBarKey
        switch (e.keyCode, mods) {
        case (126, []): key = .up
        case (125, []): key = .down
        case (36, []), (76, []): key = .return
        case (36, .command), (76, .command): key = .commandReturn
        case (53, []): key = .escape
        case (48, []): key = .tab
        case (48, .shift): key = .backtab
        case (42, .command): key = .commandBackslash
        default: return false
        }
        if key == .commandReturn && e.isARepeat { return true }   // a held ⌘↩ must not repeat an approve / bypass start
        return shell?.commandBar.handle(key) ?? false
    }
}
