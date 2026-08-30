import AppKit
import SwiftUI

struct MenuBarContent: View {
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

        SettingsLink {
            Text("Settings…")
        }

        Divider()

        Button("Quit vTask") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
