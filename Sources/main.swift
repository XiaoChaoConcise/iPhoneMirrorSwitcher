import Cocoa
import ApplicationServices

Logger.info("iPhoneMirrorSwitcher starting")

// Request Accessibility permission
let opts = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary
if !AXIsProcessTrustedWithOptions(opts) {
    Logger.error("Accessibility permission not granted — running with limited functionality")
    // Don't exit — app can still be useful for managing devices
}

// Initialize menu bar
_ = MenuBarController.shared

// Register hotkeys
HotkeyManager.shared.register(devices: DeviceManager.shared.devices) { device in
    MenuBarController.shared.performSwitch(to: device)
}

Logger.info("Ready — \(DeviceManager.shared.devices.count) devices configured")

// Run the app
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
