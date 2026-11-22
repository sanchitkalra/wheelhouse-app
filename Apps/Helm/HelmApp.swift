import SwiftUI

enum AppInfo { static let name = "Helm" } // single constant for the working name

@main
struct HelmApp: App {
    var body: some Scene {
        WindowGroup(AppInfo.name) { Text(AppInfo.name).frame(minWidth: 900, minHeight: 600) }
    }
}
