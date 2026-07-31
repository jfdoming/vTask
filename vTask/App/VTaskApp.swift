import AppKit
import SwiftUI

@main
struct VTaskApp: App {
    @NSApplicationDelegateAdaptor(VTaskAppDelegate.self) private var appDelegate
    @State private var model = AppRuntime.shared.model

    var body: some Scene {
        MenuBarExtra("vTask", systemImage: "checklist") {
            MenuBarContent(model: model)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            VTaskSettingsView(model: model)
        }
    }
}

@MainActor
final class VTaskAppDelegate: NSObject, NSApplicationDelegate {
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
