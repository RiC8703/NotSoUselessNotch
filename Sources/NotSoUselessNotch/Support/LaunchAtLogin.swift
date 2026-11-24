import Foundation
import ServiceManagement

/// Opens the app when you log in, through macOS's own login items (System Settings → General →
/// Login Items). macOS remembers the app by where it is, so it should live in /Applications.
final class LaunchAtLogin: ObservableObject {
    static let shared = LaunchAtLogin()

    @Published private(set) var isEnabled = false
    /// The user has to allow it in System Settings first (it was switched off there before).
    @Published private(set) var needsApproval = false

    private init() { refresh() }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        needsApproval = status == .requiresApproval
    }

    func set(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            Log.write("launch at login: \(on ? "on" : "off")")
        } catch {
            Log.write("launch at login: \(on ? "register" : "unregister") failed: \(error.localizedDescription)")
        }
        refresh()
        if on, needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    var isInApplications: Bool {
        Bundle.main.bundlePath.hasPrefix("/Applications/")
    }
}
