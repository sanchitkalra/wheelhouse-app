import CoreGraphics

public struct ReaderFrames: Equatable, Sendable {
    public var sidebar: CGFloat, center: CGFloat, reader: CGFloat
    public var readerCoversCenter: Bool
    public init(sidebar: CGFloat, center: CGFloat, reader: CGFloat, readerCoversCenter: Bool) {
        self.sidebar = sidebar; self.center = center; self.reader = reader; self.readerCoversCenter = readerCoversCenter
    }
}

public enum ReaderGeometry {
    public static let focusFraction: CGFloat = 0.5, sideDefault: CGFloat = 380, sideRange: ClosedRange<CGFloat> = 320...720, centerMin: CGFloat = 320

    /// Contract 4.7. `full` keeps the sidebar and center of `previous` (the last non-full size) so no terminal is resized (R6);
    /// the reader then spans the whole window and covers them.
    public static func frames(window: CGFloat, sidebar: CGFloat, preferredSide: CGFloat, size: ReaderSize, coveredFrom previous: ReaderSize) -> ReaderFrames {
        if size == .full {
            let under = frames(window: window, sidebar: sidebar, preferredSide: preferredSide, size: previous == .full ? .side : previous, coveredFrom: .side)
            return ReaderFrames(sidebar: under.sidebar, center: under.center, reader: window, readerCoversCenter: true)
        }
        let avail = max(0, window - sidebar)
        let side = min(max(preferredSide, sideRange.lowerBound), sideRange.upperBound)
        let reader: CGFloat
        switch size {
        case .hidden, .full: reader = 0
        case .side: reader = side
        case .focus: reader = max(side, min(focusFraction * window, avail - centerMin))
        }
        let r = min(reader, avail)
        return ReaderFrames(sidebar: sidebar, center: avail - r, reader: r, readerCoversCenter: false)
    }
}
