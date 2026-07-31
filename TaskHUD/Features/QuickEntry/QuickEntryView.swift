import SwiftUI

struct QuickEntryView: View {
    @Bindable var model: AppModel
    let motionAnimation: Animation?
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Task title", text: $model.quickEntryTitle)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .onSubmit(submit)
                .accessibilityIdentifier("taskhud.quickEntry.title")

            Toggle("Add a deadline", isOn: $model.quickEntryHasDeadline)
                .font(.caption)

            if model.quickEntryHasDeadline {
                DatePicker(
                    "Deadline",
                    selection: $model.quickEntryDeadline,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityIdentifier("taskhud.quickEntry.deadline")
            }

            HStack {
                if let project = model.defaultProject {
                    Label("Creates in \(project.title)", systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button("Cancel") {
                    model.cancelQuickEntry()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSubmitQuickEntry)
                .accessibilityIdentifier("taskhud.quickEntry.submit")
            }
        }
        .padding(12)
        .animation(motionAnimation, value: model.quickEntryHasDeadline)
        .onAppear { titleFocused = true }
        .onExitCommand { model.cancelQuickEntry() }
        .accessibilityIdentifier("taskhud.quickEntry")
    }

    private func submit() {
        guard model.canSubmitQuickEntry else { return }
        Task { await model.submitQuickEntry() }
    }
}
