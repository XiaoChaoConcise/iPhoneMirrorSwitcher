import Carbon
import Cocoa

final class HotkeyManager {
    static let shared = HotkeyManager()

    typealias HotkeyCallback = (Device) -> Void

    private var hotkeyRefs: [EventHotKeyRef] = []
    private var callback: HotkeyCallback?

    private static var gEventHandler: EventHandlerRef?

    private init() {}

    func register(devices: [Device], callback: @escaping HotkeyCallback) {
        unregisterAll()
        self.callback = callback

        // Install app-level Carbon event handler once
        if HotkeyManager.gEventHandler == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: OSType(kEventHotKeyPressed)
            )
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            InstallEventHandler(
                GetApplicationEventTarget(),
                { (_, event, userData) -> OSStatus in
                    guard let userData = userData, let event = event else { return -1 }
                    let mgr = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                    return mgr.handleEvent(event)
                },
                1, &eventType,
                selfPtr,
                &HotkeyManager.gEventHandler
            )
        }

        // Register each device as a hotkey
        for device in devices {
            var hotkeyRef: EventHotKeyRef?
            let mods = device.modifiers
            let key = UInt32(device.keyCode)

            var hotkeyID = EventHotKeyID()
            hotkeyID.signature = OSType(0x494D5357) // "IMSW"
            hotkeyID.id = key | (mods << 16)

            let status = RegisterEventHotKey(
                key,
                mods,
                hotkeyID,
                GetApplicationEventTarget(),
                0,
                &hotkeyRef
            )

            if status == noErr, let ref = hotkeyRef {
                hotkeyRefs.append(ref)
                Logger.info("Registered hotkey: \(device.hotkeyDisplay) for \(device.name)")
            } else {
                Logger.error("Failed to register hotkey \(device.hotkeyDisplay): \(status)")
            }
        }
    }

    private func handleEvent(_ event: EventRef) -> OSStatus {
        var hotkeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotkeyID
        )
        guard status == noErr else { return -1 }

        let modifiers = UInt32((hotkeyID.id >> 16) & 0xFFFF)
        let keyCode = UInt16(hotkeyID.id & 0xFFFF)

        if let device = DeviceManager.shared.deviceForHotkey(keyCode: keyCode, modifiers: modifiers) {
            Logger.info("Hotkey pressed: \(device.hotkeyDisplay) → \(device.name)")
            DispatchQueue.main.async {
                self.callback?(device)
            }
        }
        return noErr
    }

    func unregisterAll() {
        for ref in hotkeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotkeyRefs.removeAll()
    }

    deinit {
        unregisterAll()
    }
}
