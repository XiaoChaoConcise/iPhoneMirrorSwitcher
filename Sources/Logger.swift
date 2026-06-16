import Foundation
import os
import ApplicationServices

/// Daily-rolling file logger writing to ~/Library/Logs/iPhoneMirrorSwitcher/
enum Logger {
    private static let logDir: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/iPhoneMirrorSwitcher")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            os_log("Failed to create log directory: %{public}@", log: osLog, type: .error, error.localizedDescription)
        }
        return dir
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    private static let dateOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let osLog = OSLog(subsystem: "com.iphone-mirror-switcher", category: "main")

    static func info(_ message: String) {
        log(level: "INFO", message: message)
    }

    static func error(_ message: String) {
        log(level: "ERROR", message: message)
    }

    static func debug(_ message: String) {
        log(level: "DEBUG", message: message)
    }

    private static func log(level: String, message: String) {
        let now = Date()
        let timestamp = dateFormatter.string(from: now)
        let line = "[\(timestamp)] [\(level)] \(message)\n"

        // Always to os_log
        os_log("%{public}@", log: osLog, type: .default, line)

        // To daily file
        let fileName = "\(dateOnlyFormatter.string(from: now)).log"
        let fileURL = logDir.appendingPathComponent(fileName)

        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            handle.seekToEndOfFile()
            guard let data = line.data(using: .utf8) else { return }
            handle.write(data)
        } else {
            if let data = line.data(using: .utf8) {
                try? data.write(to: fileURL)
            }
        }
    }

    /// Dump full AX tree to log for debugging
    static func dumpAXTree(_ element: AXUIElement, label: String = "AX Tree") {
        debug("=== \(label) ===")
        dumpAXElement(element, depth: 0)
        debug("=== END \(label) ===")
    }

    private static func dumpAXElement(_ element: AXUIElement, depth: Int, maxDepth: Int = 20) {
        guard depth <= maxDepth else {
            debug("\(String(repeating: "  ", count: depth))... (max depth reached)")
            return
        }
        let indent = String(repeating: "  ", count: depth)

        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
        var desc: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &desc)
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)

        let roleStr = role as? String ?? "?"
        let titleStr = title as? String ?? ""
        let descStr = desc as? String ?? ""
        let subroleStr = subrole as? String ?? ""

        let parts = [roleStr, subroleStr, titleStr, descStr].filter { !$0.isEmpty }
        debug("\(indent)\(parts.joined(separator: " | "))")

        var children: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
        if result == .success, let kids = children as? [AXUIElement] {
            for child in kids {
                dumpAXElement(child, depth: depth + 1, maxDepth: maxDepth)
            }
        }
    }
}
