import Cocoa
import ApplicationServices

Logger.info("iPhoneMirrorSwitcher starting")

let dm = DeviceManager.shared
Logger.info("Devices: \(dm.devices.map { "\($0.name) (\($0.hotkeyDisplay))" }.joined(separator: ", "))")

// Test hotkey registration (hotkeys won't fire in CLI mode, but registration should log)
HotkeyManager.shared.register(devices: dm.devices) { device in
    Logger.info("Hotkey callback: \(device.name)")
}
Logger.info("Hotkeys registered: \(dm.devices.count)")

// Keep alive briefly for async operations
Thread.sleep(forTimeInterval: 0.5)
print("Test complete — check logs")
