import Foundation

public enum ReaderSize: Equatable, Sendable { case hidden, side, focus, full }

/// Contract 4.6, pure value type. TODO(owner C): every mutator is a no-op in the seam.
public struct ReaderSizeState: Equatable, Sendable {
    public var size: ReaderSize
    public var restore: ReaderSize        // `.side` or `.focus`: what full / hidden return to
    public init(size: ReaderSize = .hidden, restore: ReaderSize = .side) { self.size = size; self.restore = restore }
    public mutating func toggle() {}      // ⌥⌘B
    public mutating func cycle() {}       // ⇧⌘↩
    public mutating func toggleFull() {}  // header icon button
    public mutating func escape() {}      // Esc inside the reader: only acts in .full
    public mutating func reveal() {}      // opening a file: hidden -> restore
    public mutating func leaveFull() {}   // selecting/focusing something in the center
}
