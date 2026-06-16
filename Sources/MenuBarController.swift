import Cocoa

final class MenuBarController {
    static let shared = MenuBarController()

    private var statusItem: NSStatusItem?

    private init() {}

    func setup() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.title = "📱"
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "设置...", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    func performSwitch(to device: Device) {
        MirrorEngine.shared.switchToDevice(named: device.name) { success, error in
            if success {
                Logger.info("Switched to \(device.name)")
                if DeviceManager.shared.notifyOnSuccess {
                    self.showNotification(title: "切换成功", body: "已切换到 \(device.name)")
                }
            } else {
                Logger.error("Failed to switch: \(error ?? "unknown")")
            }
        }
    }

    private func showNotification(title: String, body: String) {
        let notification = NSUserNotification()
        notification.title = title
        notification.informativeText = body
        NSUserNotificationCenter.default.deliver(notification)
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.showWindow()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
