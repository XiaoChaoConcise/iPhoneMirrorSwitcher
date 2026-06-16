import Cocoa
import ApplicationServices

Logger.info("iPhoneMirrorSwitcher starting")

// Test DeviceManager
let dm = DeviceManager.shared
Logger.info("Devices: \(dm.devices.map { "\($0.name) (\($0.hotkeyDisplay))" }.joined(separator: ", "))")
print("DeviceManager test: check logs")
