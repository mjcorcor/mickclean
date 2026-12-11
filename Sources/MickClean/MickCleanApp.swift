import SwiftUI
import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Apps dropped on MickClean's Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in AppModel.shared.open(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MickCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @MainActor private var model: AppModel { AppModel.shared }

    var body: some Scene {
        Window("MickClean", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose App…") { chooseApp() }
                    .keyboardShortcut("o")
                Button("Refresh App List") { model.reloadApps() }
                    .keyboardShortcut("r")
                Button("Find Leftover Files") { model.selection = .leftovers }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }
            CommandGroup(after: .sidebar) {
                Button("Full Disk Access Settings…") { model.openFullDiskAccess() }
            }
        }
    }

    @MainActor private func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose an App to Uninstall"
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url { model.open([url]) }
    }
}
