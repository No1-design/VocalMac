import SwiftUI
import ServiceManagement

class LaunchManager: ObservableObject {
    @Published var launchAtLogin: Bool = false
    @Published var statusMessage: String = ""

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            refreshStatus()
            statusMessage = enabled ? "MacPilot will start automatically on reboot." : "Launch at login disabled."
        } catch {
            refreshStatus()
            statusMessage = "Note: Move MacPilot.app to /Applications for automatic login startup."
        }
    }
}
