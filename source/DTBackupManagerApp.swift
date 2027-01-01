import SwiftUI
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Icon explizit setzen – umgeht macOS LaunchServices-Cache-Probleme
        if let icon = NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = icon
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

@main
struct DTBackupManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var backupConfig = BackupConfig()
    @StateObject private var launchAgentManager = LaunchAgentManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(backupConfig)
                .environmentObject(launchAgentManager)
                .frame(minWidth: 700, minHeight: 480)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .help) {
                Button("Versionshistorie…") {
                    NotificationCenter.default.post(name: .showChangelog, object: nil)
                }
            }
        }
    }
}
