import Foundation

/// Bundled helper binaries (Contents/Helpers: helmd, helm-hook, fake-agent).
public enum Helpers {
    public static func path(_ name: String) -> String { Bundle.main.bundlePath + "/Contents/Helpers/" + name }
}
