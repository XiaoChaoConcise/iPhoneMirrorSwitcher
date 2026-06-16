import Cocoa

final class MenuBarController: NSObject, NSMenuDelegate {
    static let shared = MenuBarController()

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private var normalIcon: NSImage {
        if #available(macOS 11.0, *) {
            return NSImage(systemSymbolName: "iphone.gen2", accessibilityDescription: "iPhone Mirror Switcher")!
        } else {
            return NSImage(named: "AppIcon")!
        }
    }

    private override init() {
        super.init()
        setupMenuBar()
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = normalIcon
            button.image?.isTemplate = true
        }
        statusItem.menu = menu
        menu.delegate = self
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.button?.image = normalIcon
        statusItem.button?.image?.isTemplate = true
    }

    // MARK: - Menu Building

    private func rebuildMenu() {
        menu.removeAllItems()

        let devices = DeviceManager.shared.devices

        for (index, device) in devices.enumerated() {
            let item = NSMenuItem(
                title: device.name,
                action: #selector(deviceSelected(_:)),
                keyEquivalent: ""
            )
            item.representedObject = device
            item.tag = index
            item.image = NSImage(
                systemSymbolName: "iphone",
                accessibilityDescription: nil
            )

            let hotkeyStr = device.hotkeyDisplay
            let attrTitle = NSMutableAttributedString(string: "\(device.name)     \(hotkeyStr)")
            attrTitle.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                  range: NSRange(location: device.name.count + 5, length: hotkeyStr.count))
            attrTitle.addAttribute(.font, value: NSFont.menuBarFont(ofSize: 12),
                                   range: NSRange(location: device.name.count + 5, length: hotkeyStr.count))
            item.attributedTitle = attrTitle
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "打开 iPhone Mirroring", action: #selector(openMirrorApp), keyEquivalent: "").withTarget(self))
        menu.addItem(NSMenuItem(title: "设置...", action: #selector(openSettings), keyEquivalent: ",").withTarget(self))

        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "开机启动", action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.state = DeviceManager.shared.launchAtLogin ? .on : .off
        loginItem.target = self
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "关于 iPhone Mirror Switcher", action: #selector(showAbout), keyEquivalent: "").withTarget(self))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q").withTarget(self))
    }

    // MARK: - Actions

    @objc private func deviceSelected(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? Device else { return }
        Logger.info("Menu selected device: \(device.name)")
        performSwitch(to: device)
    }

    @objc private func openMirrorApp() {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iPhoneMirroring")
        if let url = url {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.showWindow()
    }

    @objc private func toggleLoginItem(_ sender: NSMenuItem) {
        DeviceManager.shared.launchAtLogin.toggle()
        sender.state = DeviceManager.shared.launchAtLogin ? .on : .off
    }

    @objc private func showAbout() {
        NSApplication.shared.orderFrontStandardAboutPanel(nil)
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Switch

    func performSwitch(to device: Device) {
        setIconStatus(.switching)
        MirrorEngine.shared.switchToDevice(named: device.name) { [weak self] success, error in
            DispatchQueue.main.async {
                if success {
                    self?.setIconStatus(.success)
                    let msg = "已切换到 \(device.name)"
                    Logger.info(msg)
                    if DeviceManager.shared.notifyOnSuccess {
                        self?.showNotification(title: "切换成功", body: msg)
                    }
                } else {
                    self?.setIconStatus(.error)
                    Logger.error("Switch failed: \(error ?? "unknown")")
                    self?.showNotification(
                        title: "切换失败",
                        body: error ?? "未知错误"
                    )
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    self?.setIconStatus(.normal)
                }
            }
        }
    }

    // MARK: - Icon Status

    enum IconStatus {
        case normal
        case switching
        case success
        case error
    }

    private func setIconStatus(_ status: IconStatus) {
        guard let button = statusItem.button else { return }
        switch status {
        case .normal:
            button.image = normalIcon
            button.image?.isTemplate = true
            button.contentTintColor = nil
        case .switching:
            button.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath.iphone",
                                   accessibilityDescription: nil)
            button.image?.isTemplate = true
            button.contentTintColor = .systemBlue
        case .success:
            button.image = NSImage(systemSymbolName: "iphone.gen2",
                                   accessibilityDescription: nil)
            button.image?.isTemplate = true
            button.contentTintColor = .systemGreen
        case .error:
            button.image = NSImage(systemSymbolName: "iphone.gen2.slash",
                                   accessibilityDescription: nil)
            button.image?.isTemplate = true
            button.contentTintColor = .systemRed
        }
    }

    // MARK: - Notification

    private func showNotification(title: String, body: String) {
        let notification = NSUserNotification()
        notification.title = title
        notification.informativeText = body
        notification.soundName = nil
        NSUserNotificationCenter.default.deliver(notification)
    }
}

private extension NSMenuItem {
    func withTarget(_ target: AnyObject) -> NSMenuItem {
        self.target = target
        return self
    }
}
