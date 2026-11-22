import Foundation

extension ShellModel {
    /// ⌘1–⌘9: the nth centre tab (Project is 1). Out-of-range numbers are ignored.
    public func selectTab(number n: Int) {
        if dockHasFocus { sendDock(.select(n)); return }   // focus decides: dock shell n, not agent tab n
        guard center.select(number: n) else { return }
        select(tab: center.selected)
    }
}
