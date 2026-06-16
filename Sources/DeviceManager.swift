import Foundation
import Carbon

struct Device: Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var keyCode: UInt16   // Carbon keyCode (e.g. kVK_ANSI_1 = 18)
    var modifiers: UInt32 // Carbon modifier flags

    var hotkeyDisplay: String {
        var parts: [String] = []
        if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }

        let keyMap: [UInt16: String] = [
            18: "1", 19: "2", 20: "3", 21: "4", 22: "5",
            23: "6", 24: "7", 25: "8", 28: "9", 29: "0",
            0:  "A", 1: "S", 2: "D", 3: "F", 4: "H",
            5:  "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 31: "O", 32: "U", 33: "[",
            34: "I", 35: "P", 37: "L", 38: "J", 39: "'",
            40: "K", 41: ";", 43: ",", 44: "/", 45: "N",
            46: "M", 47: ".", 50: "`",
            122: "F1", 120: "F2", 99: "F3", 118: "F4",
            96: "F5", 97: "F6", 98: "F7", 100: "F8",
            101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        if let key = keyMap[keyCode] {
            parts.append(key)
        } else {
            parts.append("key(\(keyCode))")
        }
        return parts.joined()
    }
}

final class DeviceManager {
    static let shared = DeviceManager()

    private let defaultsKey = "devices"

    var devices: [Device] = []

    private init() {
        load()
        if devices.isEmpty {
            // Sensible defaults
            devices = [
                Device(name: "iPhone 1", keyCode: 18, modifiers: UInt32(cmdKey | shiftKey)),
                Device(name: "iPhone 2", keyCode: 19, modifiers: UInt32(cmdKey | shiftKey)),
                Device(name: "iPhone 3", keyCode: 20, modifiers: UInt32(cmdKey | shiftKey)),
            ]
            save()
        }
    }

    func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([Device].self, from: data)
        else {
            devices = []
            return
        }
        devices = decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
        Logger.info("Saved \(devices.count) devices")
    }

    func addDevice(name: String) {
        // Pick next available hotkey combo
        let usedKeyCodes = Set(devices.map { $0.keyCode })
        let defaultKeys: [UInt16] = [18, 19, 20, 21, 22, 23, 24, 25, 28, 29]
        let nextKey = defaultKeys.first(where: { !usedKeyCodes.contains($0) }) ?? UInt16(devices.count + 18)

        let newDevice = Device(
            name: name,
            keyCode: nextKey,
            modifiers: UInt32(cmdKey | shiftKey)
        )
        devices.append(newDevice)
        save()
        Logger.info("Added device: \(name)")
    }

    func removeDevice(at index: Int) {
        guard index < devices.count else { return }
        let removed = devices.remove(at: index)
        save()
        Logger.info("Removed device: \(removed.name)")
    }

    func updateDevice(_ device: Device, at index: Int) {
        guard index < devices.count else { return }
        devices[index] = device
        save()
    }

    func deviceForHotkey(keyCode: UInt16, modifiers: UInt32) -> Device? {
        return devices.first { $0.keyCode == keyCode && $0.modifiers == modifiers }
    }

    /// Scan iPhone Mirroring for available devices and merge into the device list.
    /// Adds new devices for names that aren't already configured.
    /// - Parameter completion: Called on main thread with the full updated device list.
    func refreshFromSystem(completion: @escaping ([Device]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = MirrorEngine.shared.scanAvailableDevices()
            DispatchQueue.main.async {
                guard !found.isEmpty else {
                    Logger.info("DeviceManager: system scan found no devices")
                    completion(self.devices)
                    return
                }

                // Merge: add new devices, skip ones we already have
                let existingNames = Set(self.devices.map { $0.name.lowercased() })
                let usedKeyCodes = Set(self.devices.map { $0.keyCode })
                let defaultKeys: [UInt16] = [18, 19, 20, 21, 22, 23, 24, 25, 28, 29]

                for name in found {
                    let lower = name.lowercased()
                    if !existingNames.contains(lower) {
                        let nextKey = defaultKeys.first(where: { !usedKeyCodes.contains($0) })
                            ?? UInt16(self.devices.count + 18)
                        let newDevice = Device(
                            name: name,
                            keyCode: nextKey,
                            modifiers: UInt32(cmdKey | shiftKey)
                        )
                        self.devices.append(newDevice)
                        Logger.info("DeviceManager: added discovered device '\(name)'")
                    }
                }
                self.save()
                completion(self.devices)
            }
        }
    }

    var launchAtLogin: Bool {
        get { UserDefaults.standard.bool(forKey: "launchAtLogin") }
        set { UserDefaults.standard.set(newValue, forKey: "launchAtLogin") }
    }

    var notifyOnSuccess: Bool {
        get {
            if UserDefaults.standard.object(forKey: "notifyOnSuccess") == nil { return true }
            return UserDefaults.standard.bool(forKey: "notifyOnSuccess")
        }
        set { UserDefaults.standard.set(newValue, forKey: "notifyOnSuccess") }
    }

    var timeoutSeconds: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "timeoutSeconds")
            return v > 0 ? v : 15
        }
        set { UserDefaults.standard.set(newValue, forKey: "timeoutSeconds") }
    }
}
