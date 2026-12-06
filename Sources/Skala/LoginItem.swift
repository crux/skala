import Observation
import ServiceManagement
import os

/// Starts Skala at login, through the Login Items of System Settings.
/// The item points to the copy of Skala that registers it.
@Observable
final class LoginItem {
    private(set) var isEnabled = false
    private let log = Logger(subsystem: Log.subsystem, category: "login")

    init() {
        refresh()
    }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            log.error("login item: \(error.localizedDescription, privacy: .public)")
        }
        // The user can block login items. Then System Settings must approve it.
        if SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        refresh()
    }
}
