import ServiceManagement

/// Registers the app with macOS's own Login Items list, so the setting also
/// shows up (and can be changed) in System Settings.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            // Once switched off in System Settings, only the user can switch it
            // back on there.
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
                return
            }
            try service.register()
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } else {
            try service.unregister()
        }
    }
}
