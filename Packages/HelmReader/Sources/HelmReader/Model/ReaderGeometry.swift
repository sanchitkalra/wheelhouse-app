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
    /// Contract 4.7. TODO(owner C): the stub gives the reader nothing.
    public static func frames(window: CGFloat, sidebar: CGFloat, preferredSide: CGFloat, size: ReaderSize, coveredFrom previous: ReaderSize) -> ReaderFrames {
        ReaderFrames(sidebar: sidebar, center: max(0, window - sidebar), reader: 0, readerCoversCenter: false)
    }
}
