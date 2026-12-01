import AppKit
import SwiftUI
import GhosttyKit

/// The only module that imports GhosttyKit. The rest of the app sees `TerminalLaunch` + `TerminalView`.
public struct TerminalLaunch {
    public var command: String?          // shell command line; nil = user's login shell
    public var cwd: String?
    public var env: [String: String]
    public init(command: String? = nil, cwd: String? = nil, env: [String: String] = [:]) {
        self.command = command; self.cwd = cwd; self.env = env
    }
}

/// Called for every key equivalent the terminal sees BEFORE it is sent to the pty.
/// Return true if the app handled it (main-menu shortcut). Defaults to the main menu.
public enum TerminalKeyRouting {
    public static var appHandles: (NSEvent) -> Bool = { NSApp.mainMenu?.performKeyEquivalent(with: $0) ?? false }
}

final class GhosttyRuntime {
    static let shared = GhosttyRuntime()
    var app: ghostty_app_t?

    /// Set before the first terminal is created; later changes go through `update(theme:)`.
    nonisolated(unsafe) static var theme = TerminalTheme()

    /// Wheelhouse-owned config (never `~/.config/ghostty`): a temp file built from `theme`.
    private static func makeConfig(_ theme: TerminalTheme) -> ghostty_config_t? {
        guard let cfg = ghostty_config_new() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-ghostty-\(UUID().uuidString).conf")
        if (try? theme.configText.write(to: url, atomically: true, encoding: .utf8)) != nil {
            ghostty_config_load_file(cfg, url.path)
            try? FileManager.default.removeItem(at: url)
        }
        ghostty_config_finalize(cfg)
        return cfg
    }
    func update(theme: TerminalTheme) {
        Self.theme = theme
        guard let app, let cfg = Self.makeConfig(theme) else { return }
        ghostty_app_update_config(app, cfg)
    }

    private init() {
        _ = ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv)
        guard let cfg = Self.makeConfig(Self.theme) else { return }
        var rt = ghostty_runtime_config_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            supports_selection_clipboard: false,
            wakeup_cb: { ud in
                let me = Unmanaged<GhosttyRuntime>.fromOpaque(ud!).takeUnretainedValue()
                DispatchQueue.main.async { if let a = me.app { ghostty_app_tick(a) } }
            },
            action_cb: { _, target, action in
                // Only per-surface actions; the view is the surface userdata. Return false = not handled.
                guard target.tag == GHOSTTY_TARGET_SURFACE, let surf = target.target.surface,
                      let ud = ghostty_surface_userdata(surf) else { return false }
                let v = Unmanaged<TerminalSurfaceView>.fromOpaque(ud).takeUnretainedValue()
                switch action.tag {
                case GHOSTTY_ACTION_SHOW_CHILD_EXITED:
                    let code = Int32(truncatingIfNeeded: action.action.child_exited.exit_code)
                    DispatchQueue.main.async { v.reportChildExit(code) }
                    return true
                case GHOSTTY_ACTION_SET_TITLE:
                    let t = String(cString: action.action.set_title.title)
                    DispatchQueue.main.async { v.onTitle?(t) }
                    return true
                case GHOSTTY_ACTION_OPEN_URL: return v.receiveOpenURL(action.action.open_url)
                case GHOSTTY_ACTION_MOUSE_OVER_LINK: v.receiveHover(action.action.mouse_over_link); return true
                default: return false
                }
            },
            read_clipboard_cb: { ud, _, state, _, _, _ in
                guard let ud else { return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE }
                let v = Unmanaged<TerminalSurfaceView>.fromOpaque(ud).takeUnretainedValue()
                let s = NSPasteboard.general.string(forType: .string) ?? ""
                v.completeClipboard(s, state: state)
                return GHOSTTY_CLIPBOARD_READ_STARTED
            },
            confirm_read_clipboard_cb: { ud, _, state, _ in
                guard let ud else { return }
                let v = Unmanaged<TerminalSurfaceView>.fromOpaque(ud).takeUnretainedValue()
                v.completeClipboard(NSPasteboard.general.string(forType: .string) ?? "", state: state, confirmed: true)
            },
            write_clipboard_cb: { _, _, content, len, _ in
                guard len > 0 else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(cString: content.pointee.data), forType: .string)
            },
            close_surface_cb: { ud, _ in
                guard let ud else { return }
                let v = Unmanaged<TerminalSurfaceView>.fromOpaque(ud).takeUnretainedValue()
                DispatchQueue.main.async { v.reportChildExit(nil); v.onExit?() }
            })
        app = ghostty_app_new(&rt, cfg)
    }
}

public final class TerminalSurfaceView: NSView {
    var surface: ghostty_surface_t?
    public var onExit: (() -> Void)?
    /// Exit code of the child when ghostty reports it (child-exited action); nil if it only reported the surface closing.
    /// Fires once. ponytail: ghostty may skip the action for clean fast exits, then code is nil.
    public var onChildExit: ((Int32?) -> Void)?
    public var onTitle: ((String) -> Void)?
    /// M6: cmd-click link activation / hover (nil = pointer left the link). Fed from action_cb (TerminalLink.swift), delivered on main.
    public var onOpenLink: ((TerminalLink) -> Void)?
    /// Host-set liveness check for the handler behind `onOpenLink`; nil = assume live. False makes receiveOpenURL decline (Ghostty default).
    public var linkHandlerIsLive: (() -> Bool)?
    public var onHoverLink: ((String?) -> Void)?
    private var exitReported = false
    func reportChildExit(_ code: Int32?) {
        guard !exitReported else { return }
        exitReported = true; onChildExit?(code)
    }
    /// Makes this terminal the key view (e.g. when its pane/tab is focused).
    public func focusTerminal() { window?.makeFirstResponder(self) }

    public init(_ launch: TerminalLaunch) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        registerForDraggedTypes(Self.dropTypes)
        guard let app = GhosttyRuntime.shared.app else { return }
        var cfg = ghostty_surface_config_new()
        cfg.platform_tag = GHOSTTY_PLATFORM_MACOS
        cfg.platform = ghostty_platform_u(macos: ghostty_platform_macos_s(nsview: Unmanaged.passUnretained(self).toOpaque()))
        cfg.userdata = Unmanaged.passUnretained(self).toOpaque()
        cfg.scale_factor = Double(NSScreen.main?.backingScaleFactor ?? 2)
        // C strings must outlive ghostty_surface_new.
        let cmd = launch.command.flatMap { strdup($0) }, cwd = launch.cwd.flatMap { strdup($0) }
        let envs: [(UnsafeMutablePointer<CChar>, UnsafeMutablePointer<CChar>)] = launch.env.map { (strdup($0.key)!, strdup($0.value)!) }
        defer { free(cmd); free(cwd); envs.forEach { free($0.0); free($0.1) } }
        cfg.command = UnsafePointer(cmd); cfg.working_directory = UnsafePointer(cwd)
        var cenv: [ghostty_env_var_s] = envs.map { ghostty_env_var_s(key: UnsafePointer($0.0), value: UnsafePointer($0.1)) }
        cenv.withUnsafeMutableBufferPointer { buf in
            cfg.env_vars = buf.baseAddress; cfg.env_var_count = buf.count
            surface = ghostty_surface_new(app, &cfg)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let s = surface { ghostty_surface_free(s) } }

    func completeClipboard(_ s: String, state: UnsafeMutableRawPointer?, confirmed: Bool = false) {
        guard let surface else { return }
        s.withCString { c in
            var item = ghostty_clipboard_content_s(mime: "text/plain", data: c, len: strlen(c))
            withUnsafePointer(to: &item) { p in
                var done = ghostty_clipboard_complete_s(contents: p, contents_len: 1, available: nil, available_len: 0, confirmed: confirmed, remember: false)
                ghostty_surface_complete_clipboard_request(surface, &done, state!)
            }
        }
    }

    // MARK: drag and drop (files, images, text) — typed at the prompt via paste, never with a newline
    private static let dropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .tiff, .png, .string]
    private func dropText(_ pb: NSPasteboard) -> String? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return DropText.text(forPaths: urls.map(\.path))
        }
        if let png = pb.data(forType: .png) ?? pb.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-drop-\(UUID().uuidString.prefix(8)).png")
            if (try? png.write(to: u)) != nil { return DropText.text(forPaths: [u.path]) }
        }
        return pb.string(forType: .string)
    }
    public override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { surface == nil ? [] : .copy }
    public override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { surface == nil ? [] : .copy }
    public override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let surface, let text = dropText(s.draggingPasteboard), !text.isEmpty else { return false }
        window?.makeFirstResponder(self)
        text.withCString { ghostty_surface_paste_text(surface, $0, UInt(strlen($0))) }
        return true
    }

    // MARK: layout
    public override var acceptsFirstResponder: Bool { true }
    public override func becomeFirstResponder() -> Bool { surface.map { ghostty_surface_set_focus($0, true) }; return true }
    public override func resignFirstResponder() -> Bool { surface.map { ghostty_surface_set_focus($0, false) }; return true }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); syncSize()
        surface.map { ghostty_surface_set_focus($0, window?.firstResponder === self) }   // a fresh surface must not claim focus (two blinking carets)
    }
    public override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); syncSize() }
    public override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); syncSize() }
    private func syncSize() {
        guard let surface else { return }
        let b = convertToBacking(bounds)
        let sc = window?.backingScaleFactor ?? 2
        ghostty_surface_set_content_scale(surface, sc, sc)
        ghostty_surface_set_size(surface, UInt32(max(b.width, 1)), UInt32(max(b.height, 1)))
    }

    // MARK: keys
    private func mods(_ f: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        var m: UInt32 = 0
        if f.contains(.shift) { m |= GHOSTTY_MODS_SHIFT.rawValue }
        if f.contains(.control) { m |= GHOSTTY_MODS_CTRL.rawValue }
        if f.contains(.option) { m |= GHOSTTY_MODS_ALT.rawValue }
        if f.contains(.command) { m |= GHOSTTY_MODS_SUPER.rawValue }
        if f.contains(.capsLock) { m |= GHOSTTY_MODS_CAPS.rawValue }
        return ghostty_input_mods_e(m)
    }
    private func send(_ e: NSEvent, _ action: ghostty_input_action_e) -> Bool {
        guard let surface else { return false }
        var k = ghostty_input_key_s()
        k.action = action
        k.keycode = UInt32(e.keyCode)
        k.mods = mods(e.modifierFlags)
        // Which modifiers take part in producing the text: Ghostty strips Option here when `macos-option-as-alt` is on, so ⌥F types
        // "f" with Alt still pressed (→ ESC f) instead of the composed "ƒ".
        let translation = ghostty_surface_key_translation_mods(surface, k.mods)
        var tflags = e.modifierFlags
        if tflags.contains(.option) && translation.rawValue & GHOSTTY_MODS_ALT.rawValue == 0 { tflags.remove(.option) }
        k.consumed_mods = mods(tflags.subtracting([.control, .command]))
        k.unshifted_codepoint = e.characters(byApplyingModifiers: [])?.unicodeScalars.first?.value ?? 0
        var text: String?
        let chars = tflags == e.modifierFlags ? e.characters : e.characters(byApplyingModifiers: tflags)
        if action != GHOSTTY_ACTION_RELEASE, var c = chars, let sc = c.unicodeScalars.first {
            if c.unicodeScalars.count == 1, sc.value < 0x20 { c = e.characters(byApplyingModifiers: tflags.subtracting(.control)) ?? "" }
            // Control characters (Tab, Esc, Return, shift+Tab = 0x19, ...) are NOT sent as text: Ghostty encodes them from the keycode
            // (shift+Tab must become ESC [ Z, not a raw ^Y) and function keys (0xF700…) likewise.
            let isControl = c.unicodeScalars.count == 1 && (c.unicodeScalars.first.map { $0.value < 0x20 || $0.value == 0x7F } ?? false)
            if !(sc.value >= 0xF700 && sc.value <= 0xF8FF) && !c.isEmpty && !isControl { text = c }
        }
        if let text { return text.withCString { k.text = $0; return ghostty_surface_key(surface, k) } }
        return ghostty_surface_key(surface, k)
    }
    public override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.type == .keyDown, window?.firstResponder === self else { return false }
        // App shortcuts first (⌘K/⌘J/⌘B/...). Then ⌘V/⌘C for the terminal itself.
        if e.modifierFlags.contains(.command), TerminalKeyRouting.appHandles(e) { return true }
        return false
    }
    public override func keyDown(with e: NSEvent) {
        if e.modifierFlags.contains(.command) && e.charactersIgnoringModifiers == "v", let s = NSPasteboard.general.string(forType: .string), let surface {
            s.withCString { ghostty_surface_paste_text(surface, $0, UInt(strlen($0))) }; return
        }
        if e.modifierFlags.contains(.command) && e.charactersIgnoringModifiers == "c", let surface, ghostty_surface_has_selection(surface) {
            _ = ghostty_surface_binding_action(surface, "copy_to_clipboard", 17); return
        }
        _ = send(e, e.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS)
    }
    public override func keyUp(with e: NSEvent) { _ = send(e, GHOSTTY_ACTION_RELEASE) }
    /// Modifier-only presses/releases (needed by terminal apps that use the kitty keyboard protocol): press when the key's flag is now set.
    public override func flagsChanged(with e: NSEvent) {
        let flag: NSEvent.ModifierFlags
        switch e.keyCode {
        case 0x38, 0x3C: flag = .shift
        case 0x3B, 0x3E: flag = .control
        case 0x3A, 0x3D: flag = .option
        case 0x37, 0x36: flag = .command
        case 0x39: flag = .capsLock
        default: return
        }
        _ = send(e, e.modifierFlags.contains(flag) ? GHOSTTY_ACTION_PRESS : GHOSTTY_ACTION_RELEASE)
    }

    // MARK: mouse
    // While an app (Claude Code) has mouse reporting on, Ghostty only treats a click as a link click when Shift is held too,
    // so cmd-click adds Shift then. With reporting off, cmd+shift finds NO link (MouseCaptureLinkTests), so plain shells stay as they are.
    private func mouseMods(_ f: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        let base = mods(f)
        guard f.contains(.command), let surface, ghostty_surface_mouse_captured(surface) else { return base }
        return ghostty_input_mods_e(base.rawValue | GHOSTTY_MODS_SHIFT.rawValue)
    }
    private func pos(_ e: NSEvent) {
        guard let surface else { return }
        let p = convert(e.locationInWindow, from: nil)
        ghostty_surface_mouse_pos(surface, p.x, bounds.height - p.y, mouseMods(e.modifierFlags))
    }
    private func button(_ e: NSEvent, _ st: ghostty_input_mouse_state_e, _ b: ghostty_input_mouse_button_e) {
        guard let surface else { return }
        pos(e); _ = ghostty_surface_mouse_button(surface, st, b, mouseMods(e.modifierFlags))
    }
    public override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT) }
    public override func mouseUp(with e: NSEvent) { button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT) }
    public override func rightMouseDown(with e: NSEvent) { button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT) }
    public override func rightMouseUp(with e: NSEvent) { button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT) }
    public override func mouseMoved(with e: NSEvent) { pos(e) }
    public override func mouseDragged(with e: NSEvent) { pos(e) }
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    public override func scrollWheel(with e: NSEvent) {
        guard let surface else { return }
        var x = e.scrollingDeltaX, y = e.scrollingDeltaY
        var m: Int32 = e.hasPreciseScrollingDeltas ? 1 : 0
        if e.hasPreciseScrollingDeltas { x *= 2; y *= 2 }
        m |= Int32(e.momentumPhase.rawValue & 0x7) << 1
        ghostty_surface_mouse_scroll(surface, x, y, m)
    }
}

public struct TerminalView: NSViewRepresentable {
    let launch: TerminalLaunch
    public init(_ launch: TerminalLaunch) { self.launch = launch }
    public func makeNSView(context: Context) -> TerminalSurfaceView { TerminalSurfaceView(launch) }
    public func updateNSView(_ v: TerminalSurfaceView, context: Context) {}
}
