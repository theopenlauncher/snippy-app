// SPDX-License-Identifier: GPL-3.0-or-later

import Observation
import ServiceManagement

/// Launch at login via `SMAppService.mainApp` (macOS 13+; no helper app needed).
@Observable
final class LaunchAtLoginService {

    private(set) var status: SMAppService.Status
    private(set) var lastError: String?

    init() {
        status = SMAppService.mainApp.status
    }

    var isEnabled: Bool { status == .enabled }
    var requiresApproval: Bool { status == .requiresApproval }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = enabled
                ? "Couldn't turn on launch at login: \(error.localizedDescription)"
                : "Couldn't turn off launch at login: \(error.localizedDescription)"
        }
        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
