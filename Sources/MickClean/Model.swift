import AppKit
import Observation

enum SidebarItem: Hashable {
    case app(String)
    case leftovers
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var apps: [InstalledApp] = []
    var extraApps: [InstalledApp] = []      // apps dropped in from other folders
    var appSizes: [String: Int64] = [:]
    var selection: SidebarItem? = nil {
        didSet { if selection != oldValue { selectionChanged() } }
    }
    var query = ""
    var items: [FoundItem] = []
    var scanning = false
    var blocked = false
    var working = false
    var confirm = false
    var report: String? = nil
    var loadingApps = false

    init() { reloadApps() }

    var allApps: [InstalledApp] { (extraApps + apps) }

    var filteredApps: [InstalledApp] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return allApps }
        return allApps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
    }

    var currentApp: InstalledApp? {
        if case .app(let id) = selection { return allApps.first { $0.id == id } }
        return nil
    }

    var selectedItems: [FoundItem] { items.filter(\.selected) }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }

    var groups: [(String, [FoundItem])] {
        var order: [String] = []
        var map: [String: [FoundItem]] = [:]
        let leftovers = selection == .leftovers
        for i in items {
            let key = leftovers ? i.group : i.category
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(i)
        }
        return order.map { ($0, map[$0]!) }
    }

    // MARK: Loading

    func reloadApps() {
        loadingApps = true
        Task {
            let list = await Task.detached(priority: .userInitiated) { Scanner.installedApps() }.value
            apps = list
            extraApps.removeAll { a in !FileManager.default.fileExists(atPath: a.url.path) }
            loadingApps = false
            if let id = currentApp?.id, !FileManager.default.fileExists(atPath: id) { selection = nil }
            let pending = list
            Task.detached(priority: .utility) {
                for a in pending {
                    let s = Scanner.size(of: a.url)
                    await MainActor.run { AppModel.shared.appSizes[a.id] = s }
                }
            }
        }
    }

    func open(_ urls: [URL]) {
        for url in urls where url.pathExtension == "app" {
            if let existing = allApps.first(where: { $0.url.path == url.path }) {
                selection = .app(existing.id)
            } else if let a = InstalledApp.load(url) {
                extraApps.insert(a, at: 0)
                selection = .app(a.id)
            }
        }
    }

    private var scanToken = 0

    private func selectionChanged() {
        items = []
        blocked = false
        scanToken += 1
        let token = scanToken
        switch selection {
        case .app:
            guard let app = currentApp else { return }
            scanning = true
            Task {
                let r = await Task.detached(priority: .userInitiated) { Scanner.scan(app) }.value
                guard token == scanToken else { return }
                items = r.items
                blocked = r.blocked
                scanning = false
            }
        case .leftovers:
            scanning = true
            let installed = allApps
            Task {
                let r = await Task.detached(priority: .userInitiated) { Scanner.leftovers(installed: installed) }.value
                guard token == scanToken else { return }
                items = r
                scanning = false
            }
        case .none:
            scanning = false
        }
    }

    func rescan() { selectionChanged() }

    func setAll(_ on: Bool, in group: String? = nil) {
        for i in items.indices {
            let key = selection == .leftovers ? items[i].group : items[i].category
            if group == nil || key == group { items[i].selected = on }
        }
    }

    func toggle(_ id: String) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].selected.toggle() }
    }

    // MARK: Removing

    func remove() {
        let chosen = selectedItems
        guard !chosen.isEmpty else { return }
        working = true
        let app = currentApp
        Task {
            if let app, Remover.isRunning(app.bundleID) {
                let ok = await Remover.quit(bundleID: app.bundleID)
                if !ok {
                    working = false
                    report = "\(app.name) wouldn’t quit. Quit it yourself and try again."
                    return
                }
            }
            let result = await Task.detached(priority: .userInitiated) { Remover.remove(chosen) }.value
            working = false
            var text = "Moved \(result.removed.count) item\(result.removed.count == 1 ? "" : "s") (\(Self.format(result.bytes))) to the Trash."
            if result.cancelledAdmin {
                text += "\n\n\(result.failed.count) item\(result.failed.count == 1 ? "" : "s") need your administrator password and were left in place."
            } else if !result.failed.isEmpty {
                text += "\n\nCouldn’t remove:\n" + result.failed.prefix(8).map { "• \($0.0.url.path) — \($0.1)" }.joined(separator: "\n")
                if result.failed.count > 8 { text += "\n…and \(result.failed.count - 8) more." }
            }
            report = text
            if let app, !FileManager.default.fileExists(atPath: app.url.path) {
                selection = nil
                reloadApps()
            } else {
                rescan()
            }
        }
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
