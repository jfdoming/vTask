import SwiftUI

struct OnboardingConnectionView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: "checklist")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Connect TaskHUD")
                        .font(.headline)
                    Text("Use a scoped Vikunja API token.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            TextField("Server origin", text: $model.connectionOriginDraft)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("taskhud.connection.origin")

            SecureField("API token (tk_…)", text: $model.connectionTokenDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit(connect)
                .accessibilityIdentifier("taskhud.connection.token")

            Text("Required scopes: tasks read_all/create/update and projects read_all. HTTPS is required.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                Spacer()
                Button("Connect") { connect() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isConnecting || model.connectionTokenDraft.isEmpty)
                    .accessibilityIdentifier("taskhud.connection.submit")
            }
        }
        .padding(18)
        .accessibilityIdentifier("taskhud.onboarding.connection")
    }

    private func connect() {
        guard !model.isConnecting else { return }
        Task { await model.testConnection() }
    }
}

struct ProjectSelectionView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose task projects")
                .font(.headline)
            Text("Select at least one project and choose a writable default for quick entry.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(model.availableProjects) { project in
                        Toggle(isOn: selectionBinding(for: project.id)) {
                            HStack {
                                Text(project.title)
                                Spacer()
                                if !project.canWrite {
                                    Text("Read only")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 2)
                    }
                }
            }
            .frame(maxHeight: 180)
            .accessibilityIdentifier("taskhud.projects.list")

            Picker("Quick-entry project", selection: $model.defaultProjectDraftID) {
                Text("Choose a project").tag(Int64?.none)
                ForEach(model.writableSelectedProjectDrafts) { project in
                    Text(project.title).tag(Optional(project.id))
                }
            }
            .accessibilityIdentifier("taskhud.projects.default")

            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                if model.canCancelProjectSelection {
                    Button("Cancel") { model.cancelPendingConnection() }
                }
                Spacer()
                Button("Save") {
                    Task { await model.saveProjectSelection() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.isProjectSelectionValid)
                .accessibilityIdentifier("taskhud.projects.save")
            }
        }
        .padding(18)
        .accessibilityIdentifier("taskhud.onboarding.projects")
    }

    private func selectionBinding(for projectID: Int64) -> Binding<Bool> {
        Binding(
            get: { model.selectedProjectDraftIDs.contains(projectID) },
            set: { isSelected in model.setProjectDraft(projectID, selected: isSelected) }
        )
    }
}
