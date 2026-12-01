import SwiftUI
import AppKit

/// The Wheelhouse beacon (design/logo/beacon.svg): the app's own mark, for sheets and empty states. Hidden from VoiceOver (decorative).
public struct BeaconMark: View {
    let size: CGFloat
    public init(size: CGFloat = 32) { self.size = size }
    public var body: some View {
        if let u = Bundle.module.url(forResource: "beacon", withExtension: "png"), let img = NSImage(contentsOf: u) {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}
