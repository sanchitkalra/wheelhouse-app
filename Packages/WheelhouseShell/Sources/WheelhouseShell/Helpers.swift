import Foundation

/// Bundled helper binaries (Contents/Helpers: wheelhoused, wheelhouse-hook, fake-agent).
public enum Helpers {
    public static func path(_ name: String) -> String { Bundle.main.bundlePath + "/Contents/Helpers/" + name }
}
