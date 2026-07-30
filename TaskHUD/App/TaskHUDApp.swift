import AppKit
import SwiftUI

@main
struct TaskHUDApp: App {
    @NSApplicationDelegateAdaptor(TaskHUDAppDelegate.self) private var appDelegate
    @State private var model = AppRuntime.shared.model

    var body: some Scene {
        MenuBarExtra("TaskHUD", systemImage: "checklist") {
            MenuBarContent(model: model)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            TaskHUDSettingsView(model: model)
        }
    }
}

@MainActor
final class TaskHUDAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        AppRuntime.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppRuntime.shared.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
