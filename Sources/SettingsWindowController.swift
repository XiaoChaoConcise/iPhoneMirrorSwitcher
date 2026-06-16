import Cocoa

final class SettingsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = SettingsWindowController()

    private var tableView: NSTableView!
    private var refreshSpinner: NSProgressIndicator!
    private var devices: [Device] { DeviceManager.shared.devices }

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.center()
        super.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showWindow() {
        window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        tableView.reloadData()
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.spacing = 16
        mainStack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        // Section: Device List header
        let headerLabel = NSTextField(labelWithString: "设备列表")
        headerLabel.font = NSFont.boldSystemFont(ofSize: 14)
        mainStack.addArrangedSubview(headerLabel)

        let hintLabel = NSTextField(labelWithString: "📋 设备名称需与 iPhone Mirroring 中显示的名称完全一致")
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        mainStack.addArrangedSubview(hintLabel)

        // Table
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        tableView = NSTableView()
        tableView.dataSource = self
        tableView.delegate = self

        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameColumn.title = "设备名称"
        nameColumn.width = 200
        tableView.addTableColumn(nameColumn)

        let hotkeyColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("hotkey"))
        hotkeyColumn.title = "快捷键"
        hotkeyColumn.width = 120
        tableView.addTableColumn(hotkeyColumn)

        tableView.headerView = NSTableHeaderView()
        scrollView.documentView = tableView
        scrollView.heightAnchor.constraint(equalToConstant: 150).isActive = true
        mainStack.addArrangedSubview(scrollView)

        // Add/Remove buttons
        let buttonStack = NSStackView()
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 8

        let addButton = NSButton(title: "+ 添加", target: self, action: #selector(addDevice))
        addButton.bezelStyle = .rounded
        buttonStack.addArrangedSubview(addButton)

        let removeButton = NSButton(title: "− 移除", target: self, action: #selector(removeDevice))
        removeButton.bezelStyle = .rounded
        buttonStack.addArrangedSubview(removeButton)

        let refreshButton = NSButton(title: "⟳ 从 iPhone Mirroring 检索", target: self, action: #selector(refreshFromSystem))
        refreshButton.bezelStyle = .rounded
        refreshButton.toolTip = "打开 iPhone Mirroring 并自动获取可用设备列表"
        buttonStack.addArrangedSubview(refreshButton)

        refreshSpinner = NSProgressIndicator()
        refreshSpinner.style = .spinning
        refreshSpinner.controlSize = .small
        refreshSpinner.isDisplayedWhenStopped = false
        refreshSpinner.translatesAutoresizingMaskIntoConstraints = false
        buttonStack.addArrangedSubview(refreshSpinner)

        mainStack.addArrangedSubview(buttonStack)

        // Separator
        let sep = NSBox()
        sep.boxType = .separator
        mainStack.addArrangedSubview(sep)

        // Settings checkboxes
        let notifyCheck = NSButton(checkboxWithTitle: "切换成功后发送通知", target: self, action: #selector(toggleNotify(_:)))
        notifyCheck.state = DeviceManager.shared.notifyOnSuccess ? .on : .off
        mainStack.addArrangedSubview(notifyCheck)

        let loginCheck = NSButton(checkboxWithTitle: "开机自动启动", target: self, action: #selector(toggleLogin(_:)))
        loginCheck.state = DeviceManager.shared.launchAtLogin ? .on : .off
        mainStack.addArrangedSubview(loginCheck)

        // Timeout
        let timeoutStack = NSStackView()
        timeoutStack.orientation = .horizontal
        timeoutStack.spacing = 8
        timeoutStack.addArrangedSubview(NSTextField(labelWithString: "重试超时:"))

        let timeoutField = NSTextField()
        timeoutField.integerValue = DeviceManager.shared.timeoutSeconds
        timeoutField.target = self
        timeoutField.action = #selector(timeoutChanged(_:))
        timeoutStack.addArrangedSubview(timeoutField)

        let secondsLabel = NSTextField(labelWithString: "秒")
        timeoutStack.addArrangedSubview(secondsLabel)

        let timeoutStepper = NSStepper()
        timeoutStepper.minValue = 5
        timeoutStepper.maxValue = 60
        timeoutStepper.integerValue = DeviceManager.shared.timeoutSeconds
        timeoutStepper.target = self
        timeoutStepper.action = #selector(timeoutStepped(_:))
        timeoutStack.addArrangedSubview(timeoutStepper)

        mainStack.addArrangedSubview(timeoutStack)

        // Done button
        let doneSep = NSBox()
        doneSep.boxType = .separator
        mainStack.addArrangedSubview(doneSep)

        let doneButton = NSButton(title: "完成", target: self, action: #selector(closeWindow))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        mainStack.addArrangedSubview(doneButton)

        contentView.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mainStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    // MARK: - TableView

    func numberOfRows(in tableView: NSTableView) -> Int {
        return devices.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < devices.count else { return nil }
        let device = devices[row]

        if tableColumn?.identifier == NSUserInterfaceItemIdentifier("name") {
            let tf = NSTextField()
            tf.stringValue = device.name
            tf.isEditable = true
            tf.isBordered = false
            tf.backgroundColor = .clear
            tf.target = self
            tf.action = #selector(nameEdited(_:))
            tf.tag = row
            return tf
        } else if tableColumn?.identifier == NSUserInterfaceItemIdentifier("hotkey") {
            let label = NSTextField(labelWithString: device.hotkeyDisplay)
            return label
        }
        return nil
    }

    @objc private func nameEdited(_ sender: NSTextField) {
        let row = sender.tag
        guard row < devices.count else { return }
        var updated = devices[row]
        updated.name = sender.stringValue
        DeviceManager.shared.updateDevice(updated, at: row)
        HotkeyManager.shared.register(devices: DeviceManager.shared.devices) { device in
            MenuBarController.shared.performSwitch(to: device)
        }
    }

    // MARK: - Button Actions

    @objc private func addDevice() {
        DeviceManager.shared.addDevice(name: "新设备")
        tableView.reloadData()
        HotkeyManager.shared.register(devices: DeviceManager.shared.devices) { device in
            MenuBarController.shared.performSwitch(to: device)
        }
    }

    @objc private func removeDevice() {
        let selected = tableView.selectedRow
        guard selected >= 0, selected < devices.count else { return }
        DeviceManager.shared.removeDevice(at: selected)
        tableView.reloadData()
        HotkeyManager.shared.register(devices: DeviceManager.shared.devices) { device in
            MenuBarController.shared.performSwitch(to: device)
        }
    }

    @objc private func refreshFromSystem() {
        refreshSpinner.startAnimation(nil)
        DeviceManager.shared.refreshFromSystem { [weak self] updatedDevices in
            self?.refreshSpinner.stopAnimation(nil)
            self?.tableView.reloadData()
            HotkeyManager.shared.register(devices: updatedDevices) { device in
                MenuBarController.shared.performSwitch(to: device)
            }
        }
    }

    @objc private func toggleNotify(_ sender: NSButton) {
        DeviceManager.shared.notifyOnSuccess = (sender.state == .on)
    }

    @objc private func toggleLogin(_ sender: NSButton) {
        DeviceManager.shared.launchAtLogin = (sender.state == .on)
    }

    @objc private func timeoutChanged(_ sender: NSTextField) {
        DeviceManager.shared.timeoutSeconds = sender.integerValue
    }

    @objc private func timeoutStepped(_ sender: NSStepper) {
        DeviceManager.shared.timeoutSeconds = sender.integerValue
    }

    @objc private func closeWindow() {
        window?.close()
    }
}
