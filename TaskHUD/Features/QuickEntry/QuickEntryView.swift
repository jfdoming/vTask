import SwiftUI

enum QuickEntryLayout {
    static let titleRowHeight: CGFloat = 40
    static let horizontalPadding: CGFloat = 14
    static let leadingControlSize: CGFloat = 30
    static let titleSpacing: CGFloat = 10
}

struct QuickEntryView: View {
    @Bindable var model: AppModel
    let motionAnimation: Animation?
    @Environment(\.calendar) private var calendar
    @FocusState private var titleFocused: Bool
    @State private var isProjectPopoverPresented = false
    @State private var isDeadlinePopoverPresented = false
    @State private var deadlineDraft = Date()
    @State private var accessoryControlsVisible = false

    var body: some View {
        titleRow
            .animation(motionAnimation, value: isSubmitting)
            .animation(motionAnimation, value: model.quickEntryHasDeadline)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                accessoryControlsVisible = true
            }
            .task(id: model.quickEntryFocusRequestID) {
                // This task also runs on insertion, covering the case where the panel
                // became key before SwiftUI installed the text field.
                await Task.yield()
                guard !Task.isCancelled else { return }
                titleFocused = true
            }
            .onExitCommand { model.cancelQuickEntry() }
            .accessibilityElement(children: .contain)
            .accessibilityHint("Press Return to add the task or Escape to cancel")
            .accessibilityIdentifier("taskhud.quickEntry")
    }

    private var titleRow: some View {
        HStack(spacing: QuickEntryLayout.titleSpacing) {
            Group {
                if isSubmitting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "circle")
                        .font(.title3)
                }
            }
            .frame(
                width: QuickEntryLayout.leadingControlSize,
                height: QuickEntryLayout.leadingControlSize
            )
            .foregroundStyle(.tint)
            .contentTransition(.opacity)
            .opacity(accessoryControlsVisible ? 1 : 0)
            .scaleEffect(accessoryControlsVisible ? 1 : 0.85)
            .animation(motionAnimation, value: accessoryControlsVisible)

            TextField("Add task…", text: $model.quickEntryTitle)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($titleFocused)
                .disabled(isSubmitting)
                .onSubmit(submit)
                .accessibilityIdentifier("taskhud.quickEntry.title")

            HStack(spacing: 8) {
                projectButton
                deadlineButton
            }
            .opacity(accessoryControlsVisible ? 1 : 0)
            .offset(x: accessoryControlsVisible ? 0 : 4)
            .allowsHitTesting(accessoryControlsVisible)
            .animation(motionAnimation, value: accessoryControlsVisible)
        }
        .padding(.horizontal, QuickEntryLayout.horizontalPadding)
        .frame(height: QuickEntryLayout.titleRowHeight)
    }

    private var projectButton: some View {
        Button {
            isDeadlinePopoverPresented = false
            isProjectPopoverPresented = true
        } label: {
            Label {
                Text(model.quickEntryProject?.title ?? "Project")
                    .lineLimit(1)
            } icon: {
                Image(systemName: "folder")
            }
            .font(.caption)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(.secondary)
        .disabled(isSubmitting)
        .help("Choose a project")
        .accessibilityIdentifier("taskhud.quickEntry.projectButton")
        .popover(isPresented: $isProjectPopoverPresented, arrowEdge: .bottom) {
            projectPopover
        }
    }

    private var projectPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.writableQuickEntryProjects) { project in
                Button {
                    model.quickEntryProjectID = project.id
                    isProjectPopoverPresented = false
                    titleFocused = true
                } label: {
                    HStack {
                        Text(project.title)
                            .lineLimit(1)
                        Spacer()
                        if project.id == model.quickEntryProjectID {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("taskhud.quickEntry.project.\(project.id)")
            }
        }
        .padding(8)
        .frame(width: 220)
    }

    private var deadlineButton: some View {
        Button(action: presentDeadlinePopover) {
            Label {
                Text(deadlineButtonTitle)
                    .lineLimit(1)
            } icon: {
                Image(systemName: "calendar")
            }
            .font(.caption)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.quickEntryHasDeadline ? Color.accentColor : Color.secondary)
        .disabled(isSubmitting)
        .help(model.quickEntryHasDeadline ? "Change due date" : "Add a due date")
        .accessibilityIdentifier("taskhud.quickEntry.deadlineButton")
        .popover(isPresented: $isDeadlinePopoverPresented, arrowEdge: .bottom) {
            deadlinePopover
        }
    }

    private var deadlinePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                deadlinePresetButton("Today", dayOffset: 0, identifier: "today")
                deadlinePresetButton("Tomorrow", dayOffset: 1, identifier: "tomorrow")
                deadlinePresetButton("Next week", dayOffset: 7, identifier: "nextWeek")
            }

            Divider()

            DatePicker(
                "Date",
                selection: $deadlineDraft,
                displayedComponents: .date
            )
            .datePickerStyle(.compact)
            .accessibilityIdentifier("taskhud.quickEntry.deadlineDate")

            DatePicker(
                "Time",
                selection: $deadlineDraft,
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.compact)
            .accessibilityIdentifier("taskhud.quickEntry.deadlineTime")

            Divider()

            HStack {
                if model.quickEntryHasDeadline {
                    Button("Remove") {
                        model.quickEntryHasDeadline = false
                        isDeadlinePopoverPresented = false
                        titleFocused = true
                    }
                    .accessibilityIdentifier("taskhud.quickEntry.deadlineRemove")
                }

                Spacer()

                Button("Done") {
                    model.quickEntryDeadline = deadlineDraft
                    model.quickEntryHasDeadline = true
                    isDeadlinePopoverPresented = false
                    titleFocused = true
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("taskhud.quickEntry.deadlineDone")
            }
        }
        .padding(12)
        .frame(width: 270)
    }

    private func deadlinePresetButton(
        _ title: String,
        dayOffset: Int,
        identifier: String
    ) -> some View {
        Button(title) {
            applyDeadlinePreset(dayOffset: dayOffset)
        }
        .controlSize(.small)
        .accessibilityIdentifier("taskhud.quickEntry.deadlinePreset.\(identifier)")
    }

    private var deadlineButtonTitle: String {
        guard model.quickEntryHasDeadline else { return "Due date" }
        return model.quickEntryDeadline.formatted(
            .dateTime.month(.abbreviated).day().hour().minute()
        )
    }

    private var isSubmitting: Bool {
        model.mutatingTaskID == -1
    }

    private func presentDeadlinePopover() {
        isProjectPopoverPresented = false
        deadlineDraft = model.quickEntryHasDeadline
            ? model.quickEntryDeadline
            : Date().addingTimeInterval(60 * 60)
        isDeadlinePopoverPresented = true
    }

    private func applyDeadlinePreset(dayOffset: Int) {
        let now = Date()
        let targetDay = calendar.date(
            byAdding: .day,
            value: dayOffset,
            to: calendar.startOfDay(for: now)
        ) ?? now
        let time = calendar.dateComponents([.hour, .minute], from: deadlineDraft)
        deadlineDraft = calendar.date(
            bySettingHour: time.hour ?? 0,
            minute: time.minute ?? 0,
            second: 0,
            of: targetDay
        ) ?? targetDay
    }

    private func submit() {
        guard model.canSubmitQuickEntry else { return }
        Task { await model.submitQuickEntry() }
    }
}
