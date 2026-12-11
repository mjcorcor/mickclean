import AppKit
import Foundation
import Security

// MARK: - Models

struct InstalledApp: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let teamID: String?

    var isProtected: Bool {
        url.path.hasPrefix("/System/") || bundleID.hasPrefix("com.apple.") || bundleID == Bundle.main.bundleIdentifier
    }

    static func load(_ url: URL) -> InstalledApp? {
        guard url.pathExtension == "app", let b = Bundle(url: url) else { return nil }
        let info = b.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
        return InstalledApp(url: url, name: name, bundleID: b.bundleIdentifier ?? "", version: version, teamID: teamIdentifier(url))
    }

    static func teamIdentifier(_ url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: UInt32(kSecCSSigningInformation)), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

enum Confidence: Int, Comparable {
    case shared = 0, likely = 1, certain = 2
    static func < (a: Confidence, b: Confidence) -> Bool { a.rawValue < b.rawValue }
}

struct FoundItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let category: String
    var size: Int64 = 0
    var confidence: Confidence
    var selected: Bool
    var note: String? = nil
    var receiptID: String? = nil      // pkgutil package id, forgotten with admin rights
    var group: String = ""            // used to group leftovers by owner
}

// MARK: - Scanning

enum Scanner {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let fm = FileManager.default

    /// Folders where apps are normally installed.
    static func installedApps() -> [InstalledApp] {
        let roots = ["/Applications", "/Applications/Utilities", home.appendingPathComponent("Applications").path]
        var seen = Set<String>(), out: [InstalledApp] = []
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for n in names {
                let url = URL(fileURLWithPath: root).appendingPathComponent(n)
                if n.hasSuffix(".app") {
                    if seen.insert(url.path).inserted, let a = InstalledApp.load(url) { out.append(a) }
                } else {
                    // One level of folders, e.g. /Applications/Adobe Photoshop 2025/Adobe Photoshop 2025.app
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue, !n.hasPrefix("."), root != "/Applications/Utilities" {
                        for m in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] where m.hasSuffix(".app") {
                            let u = url.appendingPathComponent(m)
                            if seen.insert(u.path).inserted, let a = InstalledApp.load(u) { out.append(a) }
                        }
                    }
                }
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// (category, folder) pairs searched one level deep.
    static var locations: [(String, URL)] {
        let L = home.appendingPathComponent("Library")
        let S = URL(fileURLWithPath: "/Library")
        var list: [(String, URL)] = [
            ("Application Support", L.appendingPathComponent("Application Support")),
            ("Application Support", S.appendingPathComponent("Application Support")),
            ("Containers", L.appendingPathComponent("Containers")),
            ("Group Containers", L.appendingPathComponent("Group Containers")),
            ("Application Scripts", L.appendingPathComponent("Application Scripts")),
            ("Caches", L.appendingPathComponent("Caches")),
            ("Caches", S.appendingPathComponent("Caches")),
            ("Preferences", L.appendingPathComponent("Preferences")),
            ("Preferences", L.appendingPathComponent("Preferences/ByHost")),
            ("Preferences", S.appendingPathComponent("Preferences")),
            ("Saved State", L.appendingPathComponent("Saved Application State")),
            ("Logs", L.appendingPathComponent("Logs")),
            ("Logs", S.appendingPathComponent("Logs")),
            ("Crash Reports", L.appendingPathComponent("Logs/DiagnosticReports")),
            ("Crash Reports", S.appendingPathComponent("Logs/DiagnosticReports")),
            ("Web Data", L.appendingPathComponent("HTTPStorages")),
            ("Web Data", L.appendingPathComponent("WebKit")),
            ("Web Data", L.appendingPathComponent("Cookies")),
            ("Launch Agents", L.appendingPathComponent("LaunchAgents")),
            ("Launch Agents", S.appendingPathComponent("LaunchAgents")),
            ("Launch Daemons", S.appendingPathComponent("LaunchDaemons")),
            ("Helper Tools", S.appendingPathComponent("PrivilegedHelperTools")),
            ("Plug-ins", L.appendingPathComponent("Internet Plug-Ins")),
            ("Plug-ins", S.appendingPathComponent("Internet Plug-Ins")),
            ("Plug-ins", L.appendingPathComponent("PreferencePanes")),
            ("Plug-ins", S.appendingPathComponent("PreferencePanes")),
            ("Plug-ins", L.appendingPathComponent("QuickLook")),
            ("Plug-ins", S.appendingPathComponent("QuickLook")),
            ("Plug-ins", L.appendingPathComponent("Spotlight")),
            ("Plug-ins", S.appendingPathComponent("Spotlight")),
            ("Plug-ins", L.appendingPathComponent("Services")),
            ("Plug-ins", S.appendingPathComponent("Audio/Plug-Ins/HAL")),
            ("Plug-ins", S.appendingPathComponent("Audio/Plug-Ins/Components")),
            ("Plug-ins", L.appendingPathComponent("Audio/Plug-Ins/Components")),
            ("Extensions", S.appendingPathComponent("Extensions")),
            ("Extensions", S.appendingPathComponent("SystemExtensions")),
        ]
        // Per-user temporary and cache folders under /var/folders
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        list.append(("Temporary Files", tmp))
        list.append(("Temporary Files", tmp.deletingLastPathComponent().appendingPathComponent("C")))
        return list
    }

    private static func stem(_ name: String) -> String {
        var n = name.lowercased()
        for ext in [".plist", ".savedstate", ".binarycookies", ".log", ".ips", ".crash", ".diag", ".lockfile", ".bundle", ".plugin", ".prefpane", ".kext", ".app", ".qlgenerator", ".mdimporter", ".driver", ".component"] where n.hasSuffix(ext) {
            n = String(n.dropLast(ext.count))
        }
        return n
    }

    /// Finds everything that belongs to `app`.
    static func scan(_ app: InstalledApp) -> (items: [FoundItem], blocked: Bool) {
        let bid = app.bundleID.lowercased()
        let fileName = app.url.deletingPathExtension().lastPathComponent
        let names = Set([app.name, fileName].map { $0.lowercased() }.filter { $0.count >= 3 })
        let squashed = Set(names.map { $0.replacingOccurrences(of: " ", with: "") }.filter { $0.count >= 3 })
        let team = app.teamID?.lowercased()
        var blocked = false
        var found: [String: FoundItem] = [:]

        func add(_ url: URL, _ cat: String, _ c: Confidence, note: String? = nil) {
            if url.path == app.url.path || url.path.hasPrefix(app.url.path + "/") { return }
            if let old = found[url.path], old.confidence >= c { return }
            found[url.path] = FoundItem(url: url, category: cat, confidence: c, selected: c >= .likely, note: note)
        }

        for (cat, dir) in locations {
            let entries: [String]
            do { entries = try fm.contentsOfDirectory(atPath: dir.path) } catch {
                if (error as NSError).code == NSFileReadNoPermissionError { blocked = true }
                continue
            }
            for e in entries where !e.hasPrefix(".") {
                let s = stem(e)
                let url = dir.appendingPathComponent(e)
                if !bid.isEmpty && (s == bid || s.hasPrefix(bid + ".") || s.hasPrefix(bid + "-") || s.hasPrefix(bid + "_") || s.hasSuffix("." + bid) || s == "group." + bid) {
                    add(url, cat, .certain)
                } else if !bid.isEmpty && bid.count >= 8 && s.contains(bid) {
                    add(url, cat, .certain)
                } else if names.contains(s) || squashed.contains(s) {
                    add(url, cat, .likely)
                } else if cat == "Crash Reports", names.contains(where: { s.hasPrefix($0 + "_") || s.hasPrefix($0 + "-") }) {
                    add(url, cat, .certain)
                } else if cat == "Group Containers", let team, s.hasPrefix(team + ".") {
                    let rest = String(s.dropFirst(team.count + 1))
                    if squashed.contains(where: { rest.contains($0) }) || (!bid.isEmpty && rest.contains(bid)) {
                        add(url, cat, .likely)
                    } else {
                        add(url, cat, .shared, note: "Shared with other apps from the same developer")
                    }
                }
            }
        }

        // Launch agents and daemons whose program lives inside the app
        for (cat, dir) in locations where cat == "Launch Agents" || cat == "Launch Daemons" {
            for e in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where e.hasSuffix(".plist") {
                let url = dir.appendingPathComponent(e)
                guard found[url.path] == nil, let d = NSDictionary(contentsOf: url) else { continue }
                var programs: [String] = []
                if let p = d["Program"] as? String { programs.append(p) }
                if let a = d["ProgramArguments"] as? [String], let first = a.first { programs.append(first) }
                if programs.contains(where: { $0.hasPrefix(app.url.path + "/") }) { add(url, cat, .certain) }
            }
        }

        // Installer receipts
        for id in receipts() {
            let l = id.lowercased()
            if !bid.isEmpty && (l == bid || l.hasPrefix(bid + ".")) || squashed.contains(where: { l.hasSuffix("." + $0) || l.contains("." + $0 + ".") }) {
                let url = URL(fileURLWithPath: "/private/var/db/receipts/\(id).plist")
                var item = FoundItem(url: url, category: "Installer Receipts", confidence: .likely, selected: true,
                                     note: "Tells macOS the package is installed")
                item.receiptID = id
                found[url.path] = item
            }
        }

        var items = Array(found.values)
        items.append(FoundItem(url: app.url, category: "Application", confidence: .certain, selected: true))
        for i in items.indices { items[i].size = size(of: items[i].url) }
        items.sort { ($0.category == "Application" ? 0 : 1, $0.category, $0.url.path) < ($1.category == "Application" ? 0 : 1, $1.category, $1.url.path) }
        return (items, blocked)
    }

    static func receipts() -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil")
        p.arguments = ["--pkgs"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).filter { !$0.hasPrefix("com.apple.") }
    }

    /// Files named like a bundle ID whose app is no longer on this Mac.
    static func leftovers(installed: [InstalledApp]) -> [FoundItem] {
        let known = Set(installed.map { $0.bundleID.lowercased() }).subtracting([""])
        let pattern = try! NSRegularExpression(pattern: "^(?:group\\.)?([a-z0-9][a-z0-9-]*\\.[a-z0-9-]+\\.[a-z0-9._-]+)$", options: [.caseInsensitive])
        let skipPrefixes = ["com.apple.", "apple.", "group.com.apple.", "systemgroup.", "org.cups.", "com.openssh."]
        let cats: Set<String> = ["Application Support", "Containers", "Application Scripts", "Caches", "Preferences", "Saved State",
                                 "Web Data", "Launch Agents", "Launch Daemons", "Helper Tools", "Logs"]
        var cacheOwner: [String: Bool] = [:]

        func ownerInstalled(_ id: String) -> Bool {
            if let v = cacheOwner[id] { return v }
            var parts = id.split(separator: ".").map(String.init)
            var result = false
            while parts.count >= 2 {
                let candidate = parts.joined(separator: ".")
                if known.contains(candidate) || known.contains(where: { $0.hasPrefix(candidate + ".") })
                    || NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) != nil {
                    result = true; break
                }
                parts.removeLast()
                if parts.count < 3 { break }
            }
            cacheOwner[id] = result
            return result
        }

        var out: [FoundItem] = []
        for (cat, dir) in locations where cats.contains(cat) {
            for e in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !e.hasPrefix(".") {
                let s = stem(e)
                if skipPrefixes.contains(where: { s.hasPrefix($0) }) { continue }
                let range = NSRange(s.startIndex..., in: s)
                guard let m = pattern.firstMatch(in: s, range: range), let r = Range(m.range(at: 1), in: s) else { continue }
                let id = String(s[r])
                if ownerInstalled(id) { continue }
                let url = dir.appendingPathComponent(e)
                var item = FoundItem(url: url, category: cat, confidence: .shared, selected: false)
                item.group = id.split(separator: ".").prefix(3).joined(separator: ".")
                item.size = size(of: url)
                out.append(item)
            }
        }
        return out.sorted { ($0.group, $0.url.path) < ($1.group, $1.url.path) }
    }

    static func size(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        if v.isSymbolicLink == true || v.isDirectory != true {
            return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) {
            for case let f as URL in e {
                if let r = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]) {
                    total += Int64(r.totalFileAllocatedSize ?? r.fileAllocatedSize ?? 0)
                }
            }
        }
        return total
    }
}
