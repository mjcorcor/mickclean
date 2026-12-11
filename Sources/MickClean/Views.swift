import SwiftUI
import AppKit

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var dropping = false

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                Section {
                    Label("Leftover Files", systemImage: "archivebox")
                        .tag(SidebarItem.leftovers)
                        .help("Files left behind by apps that are already gone")
                }
                Section(model.loadingApps && model.apps.isEmpty ? "Applications (loading…)" : "Applications") {
                    ForEach(model.filteredApps) { app in
                        AppRow(app: app, size: model.appSizes[app.id])
                            .tag(SidebarItem.app(app.id))
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                            }
                    }
                }
            }
            .searchable(text: $model.query, placement: .sidebar, prompt: "Search apps")
            .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 420)
            .toolbar {
                ToolbarItem {
                    Button { model.reloadApps() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .help("Look for apps again")
                }
            }
        } detail: {
            Group {
                switch model.selection {
                case .app:
                    if let app = model.currentApp { AppDetail(model: model, app: app) } else { EmptyState(model: model) }
                case .leftovers:
                    LeftoversDetail(model: model)
                case .none:
                    EmptyState(model: model)
                }
            }
            .frame(minWidth: 520)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
            return urls.contains { $0.pathExtension == "app" }
        } isTargeted: { dropping = $0 }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .alert("Done", isPresented: Binding(get: { model.report != nil }, set: { if !$0 { model.report = nil } })) {
            Button("OK") { model.report = nil }
            Button("Open Trash") {
                NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                model.report = nil
            }
        } message: {
            Text(model.report ?? "")
        }
    }
}

struct AppRow: View {
    let app: InstalledApp
    let size: Int64?

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(app.name).lineLimit(1)
                Text(size.map { AppModel.format($0) } ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if app.isProtected {
                Spacer()
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 1)
    }
}

struct EmptyState: View {
    @Bindable var model: AppModel
    var body: some View {
        ContentUnavailableView {
            Label("Choose an app to uninstall", systemImage: "trash.square")
        } description: {
            Text("Pick an app on the left, or drag one here from Finder or the Dock. MickClean finds the app and everything it left around your Mac, then moves it all to the Trash.")
        } actions: {
            Button("Find Leftover Files") { model.selection = .leftovers }
        }
    }
}

// MARK: - App detail

struct AppDetail: View {
    @Bindable var model: AppModel
    let app: InstalledApp

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).font(.title2.weight(.semibold))
                    Text([app.version.isEmpty ? nil : "Version \(app.version)", app.bundleID.isEmpty ? nil : app.bundleID]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text(app.url.deletingLastPathComponent().path)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
            }
            .padding(18)

            if app.isProtected {
                Notice(icon: "lock.fill", text: app.bundleID == Bundle.main.bundleIdentifier
                       ? "This is MickClean itself. To remove it, drag it from Applications to the Trash."
                       : "This app is part of macOS and can’t be removed.")
            } else if Remover.isRunning(app.bundleID) {
                Notice(icon: "exclamationmark.circle", text: "\(app.name) is open. MickClean will quit it before removing it.")
            }
            if model.blocked {
                Notice(icon: "hand.raised", text: "Some folders were off-limits, so a few files may be missing. Give MickClean Full Disk Access for a complete search.",
                       button: ("Open Settings", { model.openFullDiskAccess() }))
            }
            Divider()
            ItemList(model: model, emptyText: "Nothing found.")
                .disabled(app.isProtected)
            Divider()
            BottomBar(model: model, action: "Uninstall", disabled: app.isProtected)
        }
    }
}

struct LeftoversDetail: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Leftover Files").font(.title2.weight(.semibold))
                Text("Settings, caches and support files named after apps that are no longer on this Mac. Nothing is selected for you: check each group and choose what to remove.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            Divider()
            ItemList(model: model, emptyText: "No leftovers found. Your Mac is tidy.")
            Divider()
            BottomBar(model: model, action: "Move to Trash", disabled: false)
        }
    }
}

struct Notice: View {
    let icon: String
    let text: String
    var button: (String, () -> Void)? = nil
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
            Text(text).font(.callout)
            Spacer()
            if let button { Button(button.0, action: button.1) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 18).padding(.bottom, 10)
    }
}

struct ItemList: View {
    @Bindable var model: AppModel
    let emptyText: String

    var body: some View {
        if model.scanning {
            VStack(spacing: 10) {
                ProgressView()
                Text("Searching your Mac…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.items.isEmpty {
            Text(emptyText).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(model.groups, id: \.0) { group in
                    Section {
                        ForEach(group.1) { item in ItemRow(model: model, item: item) }
                    } header: {
                        HStack {
                            Text(group.0)
                            Spacer()
                            let allOn = group.1.allSatisfy(\.selected)
                            Button(allOn ? "Deselect All" : "Select All") { model.setAll(!allOn, in: group.0) }
                                .buttonStyle(.link)
                                .font(.caption)
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }
}

struct ItemRow: View {
    @Bindable var model: AppModel
    let item: FoundItem

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { item.selected }, set: { _ in model.toggle(item.id) }))
                .labelsHidden()
                .toggleStyle(.checkbox)
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.receiptID ?? item.url.lastPathComponent).lineLimit(1)
                Text(item.note ?? item.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption)
                    .foregroundStyle(item.confidence == .shared ? AnyShapeStyle(Color.orange) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(AppModel.format(item.size))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(item.id) }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
        }
        .help(item.url.path)
    }
}

struct BottomBar: View {
    @Bindable var model: AppModel
    let action: String
    let disabled: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button("Select All") { model.setAll(true) }.disabled(model.items.isEmpty)
            Button("Select None") { model.setAll(false) }.disabled(model.items.isEmpty)
            Spacer()
            if model.working { ProgressView().controlSize(.small) }
            Text("\(model.selectedItems.count) of \(model.items.count) selected · \(AppModel.format(model.selectedBytes))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Button(action + "…") { model.confirm = true }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(disabled || model.working || model.scanning || model.selectedItems.isEmpty)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .confirmationDialog(confirmTitle, isPresented: $model.confirm, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { model.remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(model.selectedItems.count) items (\(AppModel.format(model.selectedBytes))) will go to the Trash, so you can still get them back until you empty it. You may be asked for your password for system files.")
        }
    }

    private var confirmTitle: String {
        if let app = model.currentApp { return "Uninstall \(app.name)?" }
        return "Move leftover files to the Trash?"
    }
}
