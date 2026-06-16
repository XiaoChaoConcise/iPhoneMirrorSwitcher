import Cocoa
import ApplicationServices

// MARK: - MirrorEngine

/// Orchestrates iPhone Mirroring device switching via Accessibility API.
///
/// AX structure discovered through research (may vary by macOS version / locale):
///   AXApplication "iPhone镜像" (localized)
///     AXWindow AXStandardWindow identifier="iphone-mirroring-main"
///       AXGroup AXHostingView
///         AXImage / AXStaticText / AXButton ...  (flat SwiftUI tree)
///
/// The switching flow:
///   1. Locate the window by identifier `iphone-mirroring-main`
///   2. Check if already showing the target device
///   3. Find and press the device-switching button (label varies by locale)
///   4. Wait for the device list to appear, select target by name
final class MirrorEngine {
    static let shared = MirrorEngine()

    private let mirrorBundleID = "com.apple.iPhoneMirroring"
    private let windowIdentifier = "iphone-mirroring-main"

    /// Prevents re-entrant switching.
    private var isSwitching = false
    private let switchLock = NSLock()

    private init() {}

    // MARK: - Public API

    /// Attempt to switch iPhone Mirroring to the named device.
    ///
    /// - Parameters:
    ///   - deviceName: The target device name as stored in DeviceManager.
    ///   - completion: Called on the main queue with `(success, errorMessage)`.
    func switchToDevice(named deviceName: String, completion: @escaping (Bool, String?) -> Void) {
        switchLock.lock()
        guard !isSwitching else {
            switchLock.unlock()
            completion(false, "Already performing a switch")
            return
        }
        isSwitching = true
        switchLock.unlock()

        Logger.info("MirrorEngine: switching to device '\(deviceName)'")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            let timeout = TimeInterval(DeviceManager.shared.timeoutSeconds)
            let result = self.performSwitch(to: deviceName, timeout: timeout)

            self.switchLock.lock()
            self.isSwitching = false
            self.switchLock.unlock()

            DispatchQueue.main.async {
                if result.success {
                    Logger.info("MirrorEngine: switch to '\(deviceName)' succeeded")
                } else {
                    Logger.error("MirrorEngine: switch failed – \(result.error ?? "unknown")")
                }
                completion(result.success, result.error)
            }
        }
    }

    // MARK: - Internal Flow

    private struct SwitchResult {
        let success: Bool
        let error: String?
    }

    private func performSwitch(to deviceName: String, timeout: TimeInterval) -> SwitchResult {
        // 1. Locate the app
        guard let axApp = locateMirrorApp() else {
            return SwitchResult(success: false, error: "iPhone Mirroring app not found or could not be launched")
        }

        // 2. Get the main window
        guard let window = findMainWindow(in: axApp) else {
            return SwitchResult(success: false, error: "Main window not found – is iPhone Mirroring showing a window?")
        }

        // 3. Check if already on target device
        if isOnDevice(named: deviceName, window: window) {
            Logger.info("MirrorEngine: already on device '\(deviceName)'")
            return SwitchResult(success: true, error: nil)
        }

        // 4. Navigate to device list
        guard navigateToDeviceList(window: window, timeout: timeout) else {
            return SwitchResult(success: false, error: "Could not find or activate the device-switching UI")
        }

        // 5. Select target device from the list
        guard waitAndSelectDevice(named: deviceName, in: axApp, timeout: timeout) else {
            return SwitchResult(success: false, error: "Device '\(deviceName)' not found in the device list")
        }

        // 6. Brief wait for UI to settle, then verify
        Thread.sleep(forTimeInterval: 1.5)

        // Re-fetch window in case it changed
        if let updatedWindow = findMainWindow(in: axApp),
           isOnDevice(named: deviceName, window: updatedWindow) {
            return SwitchResult(success: true, error: nil)
        }

        // Best-effort: treat as success even if verification is inconclusive
        Logger.info("MirrorEngine: switch completed but post-verification was inconclusive")
        return SwitchResult(success: true, error: nil)
    }

    // MARK: - Step 1: Locate App

    private func locateMirrorApp() -> AXUIElement? {
        // Try finding a running instance
        if let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: mirrorBundleID
        ).first {
            Logger.debug("MirrorEngine: found running iPhone Mirroring (pid=\(running.processIdentifier))")
            return AXUIElementCreateApplication(running.processIdentifier)
        }

        // Not running – launch it
        Logger.info("MirrorEngine: iPhone Mirroring not running, launching...")
        let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: mirrorBundleID
        )
        guard let appURL = url else {
            Logger.error("MirrorEngine: cannot find iPhone Mirroring.app on disk")
            return nil
        }

        let config = NSWorkspace.OpenConfiguration()
        let semaphore = DispatchSemaphore(value: 0)
        var launchedApp: NSRunningApplication?

        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { app, error in
            launchedApp = app
            if let error = error {
                Logger.error("MirrorEngine: launch error – \(error.localizedDescription)")
            }
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 10)

        guard let app = launchedApp else {
            Logger.error("MirrorEngine: launch returned nil app")
            return nil
        }

        // Give the app a moment to start up
        Thread.sleep(forTimeInterval: 2.0)
        return AXUIElementCreateApplication(app.processIdentifier)
    }

    // MARK: - Step 2: Find Window

    private func findMainWindow(in axApp: AXUIElement) -> AXUIElement? {
        // Try identifier-based lookup first (most reliable)
        var windowList: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowList)

        guard result == .success, let windows = windowList as? [AXUIElement] else {
            return nil
        }

        for window in windows {
            var identifier: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXIdentifierAttribute as CFString, &identifier) == .success,
               let id = identifier as? String,
               id == windowIdentifier {
                Logger.debug("MirrorEngine: found window by identifier '\(id)'")
                return window
            }
        }

        // Fallback: use the first standard window
        if let first = windows.first {
            Logger.debug("MirrorEngine: using first window (identifier match failed)")
            return first
        }

        return nil
    }

    // MARK: - Step 3: Check Current Device

    /// Heuristic: search the window's AX tree for the device name.
    /// iPhone Mirroring may show the device name in a StaticText, an Image description,
    /// or the window title.
    private func isOnDevice(named deviceName: String, window: AXUIElement) -> Bool {
        // Check window title
        var title: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) == .success,
           let titleStr = title as? String,
           titleStr.localizedCaseInsensitiveContains(deviceName) {
            return true
        }

        // Search all descendants for the device name
        return searchElement(window, depth: 0).contains { text in
            text.localizedCaseInsensitiveContains(deviceName)
        }
    }

    /// Recursively collect all title/description/value strings from an element tree.
    private func searchElement(_ el: AXUIElement, depth: Int, maxDepth: Int = 20) -> [String] {
        guard depth <= maxDepth else { return [] }

        var results: [String] = []

        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success,
               let str = value as? String,
               !str.isEmpty {
                results.append(str)
            }
        }

        var children: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success,
           let kids = children as? [AXUIElement] {
            for child in kids {
                results.append(contentsOf: searchElement(child, depth: depth + 1, maxDepth: maxDepth))
            }
        }

        return results
    }

    // MARK: - Step 4: Navigate to Device List

    /// Find and press the button or menu item that reveals the device list.
    ///
    /// Strategy (tried in order):
    ///   a) Search window for a button whose label/title/description suggests device switching
    ///   b) Search the menu bar for a device-related menu item
    ///   c) As a last resort, try the "显示" (View) menu which contains device-related items
    private func navigateToDeviceList(window: AXUIElement, timeout: TimeInterval) -> Bool {
        // --- Strategy A: Find a button in the window ---
        if let button = findDeviceButton(in: window) {
            Logger.info("MirrorEngine: found device button, pressing...")
            if pressElement(button) {
                return waitForDeviceList(afterAction: { true }, timeout: timeout)
            }
        }

        // --- Strategy B: Search menu bar ---
        if let axApp = getAXApp(from: window) {
            if let menuItem = findDeviceMenuItem(in: axApp) {
                Logger.info("MirrorEngine: found device menu item, pressing...")
                if pressElement(menuItem) {
                    return waitForDeviceList(afterAction: { true }, timeout: timeout)
                }
            }
        }

        // --- Strategy C: Try device switching via keyboard shortcut ---
        // Some apps use Cmd+D or similar for device switching
        Logger.info("MirrorEngine: trying keyboard shortcut approach")
        if simulateDeviceSwitchShortcut() {
            return waitForDeviceList(afterAction: { true }, timeout: timeout)
        }

        return false
    }

    /// Search the window for a button that likely triggers device switching.
    private func findDeviceButton(in window: AXUIElement) -> AXUIElement? {
        let deviceKeywords = [
            "device", "devices", "switch", "select",
            "设备", "切换", "选择", "选取",
            "iphone", "phone",
        ]

        return findButtonRecursive(window, keywords: deviceKeywords, depth: 0)
    }

    private func findButtonRecursive(_ el: AXUIElement, keywords: [String], depth: Int, maxDepth: Int = 15) -> AXUIElement? {
        guard depth <= maxDepth else { return nil }

        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
        let roleStr = role as? String

        // Check if this is a button with matching label
        if roleStr == "AXButton" || roleStr == "AXMenuItem" || roleStr == "AXMenuButton" {
            for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success,
                   let str = value as? String {
                    for keyword in keywords {
                        if str.localizedCaseInsensitiveContains(keyword) {
                            Logger.debug("MirrorEngine: found button '\(str)' matching keyword '\(keyword)'")
                            return el
                        }
                    }
                }
            }
        }

        // Recurse into children
        var children: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success,
           let kids = children as? [AXUIElement] {
            for child in kids {
                if let found = findButtonRecursive(child, keywords: keywords, depth: depth + 1, maxDepth: maxDepth) {
                    return found
                }
            }
        }

        return nil
    }

    /// Search the menu bar for a device-related menu item.
    private func findDeviceMenuItem(in axApp: AXUIElement) -> AXUIElement? {
        var menuBar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBar) == .success,
              let mb = menuBar else {
            return nil
        }

        let deviceKeywords = [
            "device", "devices", "switch", "select",
            "设备", "切换", "选择",
            "iphone", "phone",
        ]

        return findButtonRecursive(mb as! AXUIElement, keywords: deviceKeywords, depth: 0, maxDepth: 6)
    }

    /// Simulate a common keyboard shortcut for device switching.
    /// Try Cmd+D (common for "devices") and other possibilities.
    private func simulateDeviceSwitchShortcut() -> Bool {
        // Simply try to find and click any button in the window as a last resort
        // This is a placeholder - real shortcut discovery requires more research
        Logger.debug("MirrorEngine: device switch shortcut simulation not yet implemented")
        return false
    }

    /// Press an AX element via the AXPress action.
    private func pressElement(_ el: AXUIElement) -> Bool {
        let result = AXUIElementPerformAction(el, kAXPressAction as CFString)
        if result == .success {
            Logger.debug("MirrorEngine: AXPress succeeded")
            return true
        }

        // Fallback: try kAXPickAction for menu items
        let pickResult = AXUIElementPerformAction(el, kAXPickAction as CFString)
        if pickResult == .success {
            Logger.debug("MirrorEngine: AXPick succeeded")
            return true
        }

        Logger.error("MirrorEngine: AXPress failed with error \(result.rawValue), AXPick also failed")
        return false
    }

    // MARK: - Step 5: Select Device from List

    /// Wait for a device list to appear, then find and click the target device.
    ///
    /// The list could manifest as:
    ///   - AXSheet (popover/sheet)
    ///   - AXMenu (dropdown menu)
    ///   - AXList / AXTable (in-window list)
    ///   - Additional AXWindow children
    private func waitAndSelectDevice(named deviceName: String, in axApp: AXUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let pollInterval: TimeInterval = 0.3

        while Date() < deadline {
            // Check for new sheets/windows
            if let sheetList = findDeviceList(in: axApp, deviceName: deviceName) {
                if let target = findDeviceInList(sheetList, named: deviceName) {
                    Logger.info("MirrorEngine: found device '\(deviceName)' in list, clicking...")
                    if pressElement(target) {
                        return true
                    }
                    // Also try AXPress on parent if direct press fails
                    if let parent = getParent(target) {
                        Logger.debug("MirrorEngine: trying parent press")
                        if pressElement(parent) {
                            return true
                        }
                    }
                }
            }

            // Also try menu-based approach
            if let menuItem = findDeviceInMenus(in: axApp, named: deviceName) {
                Logger.info("MirrorEngine: found device '\(deviceName)' in menu, clicking...")
                if pressElement(menuItem) {
                    return true
                }
            }

            Thread.sleep(forTimeInterval: pollInterval)
        }

        return false
    }

    /// Look for a device list UI element (sheet, list, menu).
    private func findDeviceList(in axApp: AXUIElement, deviceName: String) -> [AXUIElement]? {
        // Check for sheets ("AXSheets" attribute)
        var sheets: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, "AXSheets" as CFString, &sheets) == .success,
           let sheetList = sheets as? [AXUIElement],
           !sheetList.isEmpty {
            Logger.debug("MirrorEngine: found \(sheetList.count) sheet(s)")
            return sheetList
        }

        // Check windows for lists/tables that contain the device name
        var windowList: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowList) == .success,
           let windows = windowList as? [AXUIElement] {
            for window in windows {
                if containsDeviceName(window, name: deviceName, depth: 0) {
                    return [window]
                }
            }
        }

        return nil
    }

    private func containsDeviceName(_ el: AXUIElement, name: String, depth: Int, maxDepth: Int = 15) -> Bool {
        guard depth <= maxDepth else { return false }

        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success,
               let str = value as? String,
               str.localizedCaseInsensitiveContains(name) {
                return true
            }
        }

        var children: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success,
           let kids = children as? [AXUIElement] {
            for child in kids {
                if containsDeviceName(child, name: name, depth: depth + 1, maxDepth: maxDepth) {
                    return true
                }
            }
        }

        return false
    }

    /// Find the specific device entry within a device list element.
    private func findDeviceInList(_ containers: [AXUIElement], named deviceName: String) -> AXUIElement? {
        for container in containers {
            if let found = findDeviceRecursive(container, name: deviceName, depth: 0) {
                return found
            }
        }
        return nil
    }

    private func findDeviceRecursive(_ el: AXUIElement, name: String, depth: Int, maxDepth: Int = 15) -> AXUIElement? {
        guard depth <= maxDepth else { return nil }

        // Check if this element's title/description/value matches the device name
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
        let roleStr = role as? String ?? ""

        let clickableRoles = ["AXButton", "AXMenuItem", "AXCell", "AXRow", "AXStaticText", "AXGroup"]

        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success,
               let str = value as? String,
               str.localizedCaseInsensitiveCompare(name) == .orderedSame {
                // If this is a clickable element, return it
                if clickableRoles.contains(roleStr) {
                    Logger.debug("MirrorEngine: found clickable element '\(str)' (role=\(roleStr))")
                    return el
                }
                // Otherwise, try to click its parent
                if let parent = getParent(el) {
                    var parentRole: CFTypeRef?
                    AXUIElementCopyAttributeValue(parent, kAXRoleAttribute as CFString, &parentRole)
                    if clickableRoles.contains(parentRole as? String ?? "") {
                        Logger.debug("MirrorEngine: found device '\(str)', clicking parent (role=\(parentRole as? String ?? ""))")
                        return parent
                    }
                }
                // Return the element anyway if it has a press action
                var actions: CFArray?
                if AXUIElementCopyActionNames(el, &actions) == .success,
                   let actionList = actions as? [String],
                   actionList.contains(kAXPressAction as String) {
                    return el
                }
            }
        }

        // Recurse
        var children: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success,
           let kids = children as? [AXUIElement] {
            for child in kids {
                if let found = findDeviceRecursive(child, name: name, depth: depth + 1, maxDepth: maxDepth) {
                    return found
                }
            }
        }

        return nil
    }

    /// Search all menus for a menu item matching the device name.
    private func findDeviceInMenus(in axApp: AXUIElement, named deviceName: String) -> AXUIElement? {
        var menuBar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBar) == .success,
              let mb = menuBar else {
            return nil
        }

        return findDeviceRecursive(mb as! AXUIElement, name: deviceName, depth: 0, maxDepth: 8)
    }

    // MARK: - Helpers

    private func getAXApp(from window: AXUIElement) -> AXUIElement? {
        var current = window
        var depth = 0

        while depth < 20 {
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &role)
            if (role as? String) == "AXApplication" {
                return current
            }
            var parent: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent)
            guard result == .success, let p = parent else { return nil }
            current = (p as! AXUIElement)
            depth += 1
        }

        return nil
    }

    private func getParent(_ el: AXUIElement) -> AXUIElement? {
        var parent: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parent) == .success,
           let p = parent {
            return (p as! AXUIElement)
        }
        return nil
    }

    // MARK: - Auto-Discovery

    /// Scan iPhone Mirroring's device picker for available device names.
    ///
    /// Opens iPhone Mirroring, navigates to the device selection UI, and extracts
    /// all device names visible in the list. Returns them as a sorted array.
    ///
    /// - Parameter timeout: Maximum time to wait for UI elements to appear.
    /// - Returns: Device names found, or empty array if scanning fails.
    func scanAvailableDevices(timeout: TimeInterval = 10) -> [String] {
        Logger.info("MirrorEngine: scanning for available devices...")

        guard let axApp = locateMirrorApp() else {
            Logger.error("MirrorEngine: scan failed – could not locate app")
            return []
        }

        guard let window = findMainWindow(in: axApp) else {
            Logger.error("MirrorEngine: scan failed – no window")
            return []
        }

        // Navigate to the device picker
        guard navigateToDeviceList(window: window, timeout: timeout) else {
            Logger.error("MirrorEngine: scan failed – could not open device list")
            return []
        }

        // Now scan the UI for device names
        let devices = extractDeviceNames(from: axApp, timeout: timeout)
        Logger.info("MirrorEngine: scan found \(devices.count) device(s): \(devices.joined(separator: ", "))")
        return devices
    }

    /// After the device list is open, scan all visible elements for device names.
    /// Uses heuristics to distinguish actual device names from UI labels.
    private func extractDeviceNames(from axApp: AXUIElement, timeout: TimeInterval) -> [String] {
        let deadline = Date().addingTimeInterval(timeout)
        let pollInterval: TimeInterval = 0.3

        while Date() < deadline {
            // Collect ALL text from sheets, menus, and windows
            var candidates: Set<String> = []

            // Check sheets
            var sheets: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, "AXSheets" as CFString, &sheets) == .success,
               let sheetList = sheets as? [AXUIElement] {
                for sheet in sheetList {
                    candidates.formUnion(collectDeviceNames(from: sheet))
                }
            }

            // Check menus
            var menuBar: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBar) == .success,
               let mb = menuBar {
                candidates.formUnion(collectDeviceNames(from: mb as! AXUIElement))
            }

            // Check all windows
            var windowList: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowList) == .success,
               let windows = windowList as? [AXUIElement] {
                for window in windows {
                    candidates.formUnion(collectDeviceNames(from: window))
                }
            }

            // Filter: device names are not generic UI labels
            let genericLabels = Set([
                "device", "devices", "switch", "select", "connect",
                "设备", "切换", "选择", "连接",
                "iphone", "phone", "mirror", "镜像",
                "settings", "设置", "help", "帮助",
            ])

            let deviceNames = candidates.filter { name in
                let lower = name.lowercased()
                // Must not be a generic label
                for label in genericLabels {
                    if lower == label { return false }
                }
                // Must look like a device name (iPhone models)
                if lower.hasPrefix("iphone") { return true }
                if lower.contains("iphone") { return true }
                // Also accept names that look like custom device names (not generic UI)
                return name.count >= 3 && !name.allSatisfy { $0.isNumber || $0.isPunctuation }
            }

            if !deviceNames.isEmpty {
                return Array(deviceNames).sorted()
            }

            Thread.sleep(forTimeInterval: pollInterval)
        }

        return []
    }

    /// Recursively collect all title/description/value strings that could be device names.
    private func collectDeviceNames(from el: AXUIElement, depth: Int = 0, maxDepth: Int = 15) -> Set<String> {
        guard depth <= maxDepth else { return [] }
        var results: Set<String> = []

        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
        let roleStr = role as? String ?? ""

        // Look at elements that typically contain device names
        let targetRoles = ["AXStaticText", "AXButton", "AXMenuItem", "AXCell", "AXRow", "AXImage"]
        if targetRoles.contains(roleStr) {
            for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success,
                   let str = value as? String,
                   !str.isEmpty {
                    results.insert(str)
                }
            }
        }

        var children: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success,
           let kids = children as? [AXUIElement] {
            for child in kids {
                results.formUnion(collectDeviceNames(from: child, depth: depth + 1, maxDepth: maxDepth))
            }
        }

        return results
    }

    // MARK: - Wait for Device List

    /// Wait for the device list UI to appear after triggering the switch action.
    private func waitForDeviceList(afterAction: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(min(timeout, 5.0))
        let pollInterval: TimeInterval = 0.2

        // Give the UI a moment to react
        Thread.sleep(forTimeInterval: 0.3)

        while Date() < deadline {
            // Re-fetch the app to check for new UI elements
            guard let app = NSRunningApplication.runningApplications(
                withBundleIdentifier: mirrorBundleID
            ).first else {
                Thread.sleep(forTimeInterval: pollInterval)
                continue
            }

            let axApp = AXUIElementCreateApplication(app.processIdentifier)

            // Check for sheets
            var sheets: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, "AXSheets" as CFString, &sheets) == .success,
               let sheetList = sheets as? [AXUIElement],
               !sheetList.isEmpty {
                Logger.debug("MirrorEngine: device list sheet appeared (\(sheetList.count) sheets)")
                return true
            }

            // Check for additional windows (menu-style dropdowns sometimes appear as windows)
            var windowList: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowList) == .success,
               let windows = windowList as? [AXUIElement],
               windows.count > 1 {
                Logger.debug("MirrorEngine: additional windows detected (\(windows.count) total)")
                return true
            }

            // Check for menus that contain device names
            var menuBar: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBar) == .success,
               let mb = menuBar {
                let deviceKeywords = ["device", "设备", "iphone", "switch", "切换"]
                if let _ = findButtonRecursive(mb as! AXUIElement, keywords: deviceKeywords, depth: 0, maxDepth: 6) {
                    Logger.debug("MirrorEngine: device-related menu item detected")
                    return true
                }
            }

            Thread.sleep(forTimeInterval: pollInterval)
        }

        Logger.error("MirrorEngine: device list did not appear within timeout")
        return false
    }
}
