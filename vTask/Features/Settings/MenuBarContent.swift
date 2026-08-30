import AppKit
import SwiftUI

struct MenuBarContent: View {
    @Environment(\.openSettings) private var openSettings
    @Bindable var model: AppModel

    var body: some View {
        Button(model.isHUDManuallyVisible ? "Hide HUD" : "Show HUD") {
            model.setHUDManuallyVisible(!model.isHUDManuallyVisible)
        }

        Button("Quick Add") {
            Task {
                guard await model.commitTaskTitleEditIfNeeded() else { return }
                model.presentQuickEntry()
            }
        }
        .disabled(model.setupPhase != .ready)

        Button("Refresh") {
            Task {
                guard await model.commitTaskTitleEditIfNeeded() else { return }
                await model.refresh(showProgress: true)
            }
        }
        .disabled(model.setupPhase != .ready || model.isRefreshing)

        if let application = model.lastExternalApplication {
            Button("Hide over \(application.displayName)") {
                model.excludeApplication(application)
            }
        }

        Divider()

        Button("Settings…") {
            SettingsWindowPresenter.present {
                openSettings()
            }
        }

        Divider()

        Button("Quit vTask") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

@MainActor
enum SettingsWindowPresenter {
    static func present(openSettings: () -> Void) {
        openSettings()
        foregroundSettingsWindow()

        Task { @MainActor in
            // Let SwiftUI finish opening the Settings scene and let the
            // menu-bar menu finish dismissing before asserting focus.
            for _ in 0..<3 {
                await Task.yield()
                if foregroundSettingsWindow() {
                    return
                }
            }
        }
    }

    @discardableResult
    private static func foregroundSettingsWindow() -> Bool {
        let application = NSApplication.shared
        application.activate(ignoringOtherApps: true)

        guard let window = application.windows.first(where: isSettingsWindow) else {
            return false
        }

        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private static func isSettingsWindow(_ window: NSWindow) -> Bool {
        if window.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" {
            return true
        }

        return window.isVisible && window.canBecomeKey && !(window is NSPanel)
    }
}
