import AppKit
import Foundation

struct RemovalResult {
    var removed: [FoundItem] = []
    var failed: [(FoundItem, String)] = []
    var cancelledAdmin = false
    var bytes: Int64 { removed.reduce(0) { $0 + $1.size } }
}

enum Remover {
    static let fm = FileManager.default
    static var uid: uid_t { getuid() }

    /// Quits the app if it is running. Returns false if it would not quit.
    static func quit(bundleID: String) async -> Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if running.isEmpty { return true }
        for r in running { r.terminate() }
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if running.allSatisfy({ $0.isTerminated }) { return true }
        }
        for r in running where !r.isTerminated { r.forceTerminate() }
        try? await Task.sleep(nanoseconds: 500_000_000)
        return running.allSatisfy { $0.isTerminated }
    }

    static func isRunning(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Moves the items to the Trash. Anything that needs administrator rights is handled in one password prompt.
    static func remove(_ items: [FoundItem]) -> RemovalResult {
        var result = RemovalResult()
        var needAdmin: [FoundItem] = []
        let home = fm.homeDirectoryForCurrentUser.path

        for item in items {
            if item.receiptID != nil { needAdmin.append(item); continue }
            let p = item.url.path
            if p.hasSuffix(".plist"), p.hasPrefix(home + "/Library/LaunchAgents/") {
                run("/bin/launchctl", ["bootout", "gui/\(uid)", p])
            }
            if p.hasPrefix("/Library/LaunchDaemons/") || p.hasPrefix("/Library/LaunchAgents/") || p.hasPrefix("/Library/PrivilegedHelperTools/") {
                needAdmin.append(item); continue
            }
            do {
                try fm.trashItem(at: item.url, resultingItemURL: nil)
                result.removed.append(item)
            } catch {
                if fm.fileExists(atPath: p) || isSymlink(p) { needAdmin.append(item) } else { result.removed.append(item) }
            }
        }

        if !needAdmin.isEmpty {
            let outcome = adminRemove(needAdmin)
            switch outcome {
            case .cancelled:
                result.cancelledAdmin = true
                for i in needAdmin { result.failed.append((i, "Needs your administrator password.")) }
            case .done(let failedPaths):
                for i in needAdmin {
                    if i.receiptID != nil || !(fm.fileExists(atPath: i.url.path) || isSymlink(i.url.path)) {
                        result.removed.append(i)
                    } else {
                        result.failed.append((i, failedPaths.contains(i.url.path)
                            ? "macOS blocked this. Give MickClean Full Disk Access and try again."
                            : "Couldn’t move it to the Trash."))
                    }
                }
            }
        }
        return result
    }

    private static func isSymlink(_ p: String) -> Bool {
        (try? fm.destinationOfSymbolicLink(atPath: p)) != nil
    }

    private enum AdminOutcome { case cancelled, done(Set<String>) }

    private static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private static func adminRemove(_ items: [FoundItem]) -> AdminOutcome {
        let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        var reserved = Set<String>()
        var lines = ["#!/bin/sh"]
        for item in items {
            if let id = item.receiptID {
                lines.append("/usr/sbin/pkgutil --forget \(q(id)) >/dev/null 2>&1 || true")
                continue
            }
            let p = item.url.path
            if p.hasSuffix(".plist") && p.hasPrefix("/Library/LaunchDaemons/") {
                lines.append("/bin/launchctl bootout system \(q(p)) >/dev/null 2>&1 || true")
            }
            if p.hasSuffix(".plist") && p.hasPrefix("/Library/LaunchAgents/") {
                lines.append("/bin/launchctl bootout gui/\(uid) \(q(p)) >/dev/null 2>&1 || true")
            }
            // Unique name in the user's Trash
            let name = item.url.lastPathComponent
            var dest = trash.appendingPathComponent(name).path
            var n = 2
            let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            while fm.fileExists(atPath: dest) || reserved.contains(dest) {
                dest = trash.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)").path
                n += 1
            }
            reserved.insert(dest)
            lines.append("if /bin/mv -f \(q(p)) \(q(dest)); then /usr/sbin/chown -R \(uid) \(q(dest)) 2>/dev/null; else echo \(q("FAIL:" + p)); fi")
        }
        let script = fm.temporaryDirectory.appendingPathComponent("mickclean-\(UUID().uuidString).sh")
        do { try lines.joined(separator: "\n").write(to: script, atomically: true, encoding: .utf8) } catch { return .done(Set(items.map { $0.url.path })) }
        defer { try? fm.removeItem(at: script) }
        let apple = "do shell script \"/bin/sh \" & quoted form of \"\(script.path)\" with prompt \"MickClean needs your password to remove files that belong to the system.\" with administrator privileges"
        let (code, out, err) = run("/usr/bin/osascript", ["-e", apple])
        if code != 0 && (err.contains("-128") || err.lowercased().contains("cancel")) { return .cancelled }
        let failed = out.split(separator: "\n").compactMap { $0.hasPrefix("FAIL:") ? String($0.dropFirst(5)) : nil }
        return .done(Set(failed))
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let o = Pipe(), e = Pipe()
        p.standardOutput = o
        p.standardError = e
        do { try p.run() } catch { return (-1, "", error.localizedDescription) }
        let od = o.fileHandleForReading.readDataToEndOfFile()
        let ed = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: od, as: UTF8.self), String(decoding: ed, as: UTF8.self))
    }
}
