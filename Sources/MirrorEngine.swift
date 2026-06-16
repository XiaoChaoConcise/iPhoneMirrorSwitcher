import Cocoa
import ApplicationServices

// MARK: - MirrorEngine

/// Switches iPhone Mirroring device via System Settings Accessibility API.
///
/// Target: System Settings → General → AirDrop & Handoff → Widgets & iPhone Mirroring
///   The device switcher is an AXPopUpButton under the "小组件与iPhone镜像" heading.
///   Clicking it reveals an AXMenu with AXMenuItems for each available device.
final class MirrorEngine {
    static let shared = MirrorEngine()

    private let settingsBundleID = "com.apple.systemsettings"
    private var isSwitching = false
    private let lock = NSLock()

    private init() {}

    // MARK: - Public API

    /// Switch iPhone Mirroring to the named device via System Settings.
    func switchToDevice(named deviceName: String, completion: @escaping (Bool, String?) -> Void) {
        lock.lock()
        guard !isSwitching else { lock.unlock(); completion(false, "Already switching"); return }
        isSwitching = true
        lock.unlock()

        Logger.info("MirrorEngine: switching to '\(deviceName)' via System Settings")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                self?.lock.lock()
                self?.isSwitching = false
                self?.lock.unlock()
            }

            guard let self = self else { return }

            // 1. Open System Settings to Continuity pane
            guard let axApp = self.openContinuityPane() else {
                DispatchQueue.main.async { completion(false, "Could not open System Settings") }
                return
            }

            // 2. Find the device popup button
            guard let popup = self.findDevicePopup(in: axApp) else {
                Logger.error("MirrorEngine: device popup not found")
                Logger.dumpAXTree(axApp, label: "System Settings (popup not found)")
                DispatchQueue.main.async { completion(false, "Device list not found in System Settings") }
                return
            }

            // 3. Open the popup menu
            guard self.showPopupMenu(popup) else {
                DispatchQueue.main.async { completion(false, "Could not open device menu") }
                return
            }

            // 4. Find and click the target device
            guard self.clickMenuItem(named: deviceName, in: axApp) else {
                let found = self.collectMenuItems(in: axApp)
                Logger.error("MirrorEngine: device '\(deviceName)' not found. Available: \(found.joined(separator: ", "))")
                DispatchQueue.main.async { completion(false, "Device '\(deviceName)' not found. Available: \(found.joined(separator: ", "))") }
                return
            }

            Logger.info("MirrorEngine: switched to '\(deviceName)'")
            DispatchQueue.main.async { completion(true, nil) }
        }
    }

    /// Scan System Settings for available iPhone Mirroring devices.
    func scanAvailableDevices(timeout: TimeInterval = 10) -> [String] {
        Logger.info("MirrorEngine: scanning System Settings for devices...")

        guard let axApp = openContinuityPane() else {
            Logger.error("MirrorEngine: scan failed — could not open System Settings")
            return []
        }

        guard let popup = findDevicePopup(in: axApp) else {
            Logger.error("MirrorEngine: scan failed — popup not found")
            return []
        }

        guard showPopupMenu(popup) else {
            Logger.error("MirrorEngine: scan failed — could not open menu")
            return []
        }

        Thread.sleep(forTimeInterval: 0.5)
        let devices = collectMenuItems(in: axApp)
        Logger.info("MirrorEngine: found \(devices.count) device(s): \(devices.joined(separator: ", "))")
        return devices
    }

    // MARK: - Open System Settings

    private func openContinuityPane() -> AXUIElement? {
        // Try existing instance first
        if let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: settingsBundleID
        ).first {
            let axApp = AXUIElementCreateApplication(running.processIdentifier)
            if findDevicePopupQuick(in: axApp) != nil {
                Logger.debug("MirrorEngine: using existing System Settings instance")
                return axApp
            }
        }

        // Open fresh via URL scheme
        Logger.info("MirrorEngine: opening System Settings Continuity pane...")
        let url = URL(string: "x-apple.systempreferences:com.apple.preferences.continuity")!
        NSWorkspace.shared.open(url)

        // Wait for it to appear
        for _ in 0..<30 {
            Thread.sleep(forTimeInterval: 0.5)
            if let running = NSRunningApplication.runningApplications(
                withBundleIdentifier: settingsBundleID
            ).first {
                let axApp = AXUIElementCreateApplication(running.processIdentifier)
                if findDevicePopupQuick(in: axApp) != nil {
                    Logger.debug("MirrorEngine: System Settings ready with Continuity pane")
                    return axApp
                }
            }
        }

        Logger.error("MirrorEngine: timed out waiting for System Settings")
        return nil
    }

    // MARK: - Find Device Popup

    /// Quick check: does the popup exist in the current window?
    private func findDevicePopupQuick(in axApp: AXUIElement) -> AXUIElement? {
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windows) == .success,
              let ws = windows as? [AXUIElement],
              let win = ws.first else { return nil }
        return findElement(win, role: "AXPopUpButton", titleContains: "iPhone", depth: 0)
    }

    /// Full search with retries
    private func findDevicePopup(in axApp: AXUIElement) -> AXUIElement? {
        // Retry a few times — the pane may still be loading
        for attempt in 0..<10 {
            if let popup = findDevicePopupQuick(in: axApp) {
                var title: CFTypeRef?
                AXUIElementCopyAttributeValue(popup, kAXTitleAttribute as CFString, &title)
                Logger.debug("MirrorEngine: found device popup '\(title as? String ?? "")'")
                return popup
            }
            Logger.debug("MirrorEngine: popup not found, retry \(attempt + 1)/10...")
            Thread.sleep(forTimeInterval: 1.0)
        }
        return nil
    }

    private func findElement(_ el: AXUIElement, role targetRole: String, titleContains: String, depth: Int) -> AXUIElement? {
        guard depth < 20 else { return nil }

        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
        let roleStr = (role as? String) ?? ""

        if roleStr == targetRole {
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &title)
            if let t = title as? String, t.localizedCaseInsensitiveContains(titleContains) {
                return el
            }
        }

        var children: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children)
        if let kids = children as? [AXUIElement] {
            for child in kids {
                if let found = findElement(child, role: targetRole, titleContains: titleContains, depth: depth + 1) {
                    return found
                }
            }
        }
        return nil
    }

    // MARK: - Menu Actions

    private func showPopupMenu(_ popup: AXUIElement) -> Bool {
        let result = AXUIElementPerformAction(popup, kAXShowMenuAction as CFString)
        if result == .success {
            Thread.sleep(forTimeInterval: 0.8)
            return true
        }
        // Fallback: try regular press
        let pressResult = AXUIElementPerformAction(popup, kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 0.8)
        return pressResult == .success
    }

    private func clickMenuItem(named deviceName: String, in axApp: AXUIElement) -> Bool {
        // Menu items appear as children of AXMenu, which may be a child of the window or floating
        let menuItems = findAllMenuItems(in: axApp)

        for item in menuItems {
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &title)
            if let t = title as? String, t.localizedCaseInsensitiveCompare(deviceName) == .orderedSame {
                Logger.info("MirrorEngine: clicking menu item '\(t)'")
                let r = AXUIElementPerformAction(item, kAXPressAction as CFString)
                return r == .success
            }
        }

        // Partial match fallback
        for item in menuItems {
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &title)
            if let t = title as? String, t.localizedCaseInsensitiveContains(deviceName) {
                Logger.info("MirrorEngine: partial match click '\(t)' for '\(deviceName)'")
                let r = AXUIElementPerformAction(item, kAXPressAction as CFString)
                return r == .success
            }
        }

        return false
    }

    private func collectMenuItems(in axApp: AXUIElement) -> [String] {
        return findAllMenuItems(in: axApp).compactMap { item in
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &title)
            return title as? String
        }
    }

    private func findAllMenuItems(in axApp: AXUIElement) -> [AXUIElement] {
        var results: [AXUIElement] = []

        // Search in windows (menus may be floating children)
        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windows) == .success,
           let ws = windows as? [AXUIElement] {
            for win in ws {
                collectMenuItemsRecursive(win, depth: 0, results: &results)
            }
        }

        // Also search the menu bar
        var menuBar: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBar) == .success,
           let mb = menuBar {
            collectMenuItemsRecursive(mb as! AXUIElement, depth: 0, results: &results)
        }

        return results
    }

    private func collectMenuItemsRecursive(_ el: AXUIElement, depth: Int, results: inout [AXUIElement]) {
        guard depth < 10 else { return }

        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
        let roleStr = (role as? String) ?? ""

        if roleStr == "AXMenuItem" {
            results.append(el)
        }

        var children: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children)
        if let kids = children as? [AXUIElement] {
            for child in kids {
                collectMenuItemsRecursive(child, depth: depth + 1, results: &results)
            }
        }
    }
}
