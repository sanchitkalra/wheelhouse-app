import Foundation

public enum ReaderSize: Equatable, Sendable { case hidden, side, focus, full }

/// Contract 4.6, pure value type: every cell of the table is one line below.
public struct ReaderSizeState: Equatable, Sendable {
    public var size: ReaderSize
    public var restore: ReaderSize        // `.side` or `.focus`: what full / hidden return to
    public init(size: ReaderSize = .hidden, restore: ReaderSize = .side) { self.size = size; self.restore = restore == .focus ? .focus : .side }

    public mutating func toggle() {       // ⌥⌘B
        switch size {
        case .hidden: size = restore
        case .side, .focus: restore = size; size = .hidden
        case .full: size = .hidden
        }
    }
    public mutating func cycle() {        // ⇧⌘↩: side -> focus -> full -> side; hidden opens at focus
        switch size {
        case .hidden: size = .focus; restore = .focus
        case .side: size = .focus
        case .focus: size = .full; restore = .focus
        case .full: size = .side; restore = .side
        }
    }
    public mutating func toggleFull() {   // header icon button
        switch size {
        case .hidden: size = .full; restore = .side
        case .side: size = .full; restore = .side
        case .focus: size = .full; restore = .focus
        case .full: size = restore
        }
    }
    public mutating func escape() { if size == .full { size = restore } }     // Esc inside the reader: only acts in .full
    public mutating func reveal() { if size == .hidden { size = restore } }   // opening a file
    public mutating func leaveFull() { if size == .full { size = restore } }  // selecting/focusing something in the center
}
