import SwiftUI

struct TaskHUDSettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    var body: some View {
        TabView {
            connectionTab
                .tabItem { Label("Connection", systemImage: "network") }

            projectsTab
                .tabItem { Label("Projects", systemImage: "folder") }

            visibilityTab
                .tabItem { Label("Visibility", systemImage: "eye") }
        }
        .frame(width: 540, height: 410)
        .padding(14)
    }

    private var connectionTab: some View {
        Form {
            Section("Vikunja") {
                TextField("Server origin", text: $model.connectionOriginDraft)
                SecureField("New API token", text: $model.connectionTokenDraft)
                Text("Leave the token blank to keep the current token when the origin is unchanged.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    Button("Test Connection") {
                        Task { await model.testConnection(allowStoredToken: true) }
                    }
                    .disabled(model.isConnecting)
                }
            }

            if let message = model.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var projectsTab: some View {
        Form {
            Section("Included projects") {
                if model.availableProjects.isEmpty {
                    ContentUnavailableView(
                        "No projects loaded",
                        systemImage: "folder.badge.questionmark",
                        description: Text("Connect to Vikunja first.")
                    )
                } else {
                    ForEach(model.availableProjects) { project in
                        Toggle(project.title, isOn: settingsSelectionBinding(for: project.id))
                            .toggleStyle(.checkbox)
                    }
                }
            }

            Section("Quick entry") {
                Picker("Default project", selection: $model.settingsDefaultProjectID) {
                    Text("Choose a project").tag(Int64?.none)
                    ForEach(model.writableSettingsProjects) { project in
                        Text(project.title).tag(Optional(project.id))
                    }
                }

                HStack {
                    Spacer()
                    Button("Save Project Settings") {
                        Task { await model.saveSettingsProjectSelection() }
                    }
                    .disabled(!model.isSettingsProjectSelectionValid)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var visibilityTab: some View {
        Form {
            Section("Behavior") {
                Toggle(
                    "Hide when the foreground app declares itself as a game",
                    isOn: Binding(
                        get: { model.autoHideGames },
                        set: { model.setAutoHideGames($0) }
                    )
                )

                Toggle(
                    "Launch TaskHUD at login",
                    isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    )
                )

                if let message = model.launchAtLoginStatusMessage {
                    Label(message, systemImage: "gear.badge.questionmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle(
                    "Animate HUD changes",
                    isOn: Binding(
                        get: { model.interfaceAnimationsEnabled },
                        set: { model.setInterfaceAnimationsEnabled($0) }
                    )
                )

                if accessibilityReduceMotion {
                    Text("macOS Reduce Motion is currently suppressing HUD animations.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Hidden applications") {
                if model.excludedApplications.isEmpty {
                    Text("No applications are excluded.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.excludedApplications) { application in
                        HStack {
                            Image(nsImage: application.icon)
                                .resizable()
                                .frame(width: 20, height: 20)
                            Text(application.displayName)
                            Spacer()
                            Button("Remove") { model.removeExcludedApplication(application) }
                        }
                    }
                }

                Menu("Add Running Application") {
                    ForEach(model.runningApplications) { application in
                        Button(application.displayName) {
                            model.excludeApplication(application)
                        }
                    }
                }
            }

            if let message = model.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func settingsSelectionBinding(for projectID: Int64) -> Binding<Bool> {
        Binding(
            get: { model.settingsSelectedProjectIDs.contains(projectID) },
            set: { selected in model.setSettingsProject(projectID, selected: selected) }
        )
    }
}
