import SwiftUI
import VikunjaKit

/// The compact title, project, and deadline editor used by Quick Entry.
struct TaskEntryRow: View {
    @Binding var title: String
    @Binding var projectID: Int64?
    let projects: [ProjectSummary]
    @Binding var hasDeadline: Bool
    @Binding var deadline: Date
    let isSubmitting: Bool
    let focusRequestID: Int
    let titlePlaceholder: String
    let rowHeight: CGFloat
    let accessibilityPrefix: String
    let accessibilityHint: String
    let motionAnimation: Animation?
    let submit: () -> Void
    let cancel: () -> Void

    @Environment(\.calendar) private var calendar
    @FocusState private var titleFocused: Bool
    @State private var isProjectPopoverPresented = false
    @State private var isDeadlinePopoverPresented = false
    @State private var deadlineDraft = Date()
    @State private var accessoryControlsVisible = false

    var body: some View {
        titleRow
            .animation(motionAnimation, value: isSubmitting)
            .animation(motionAnimation, value: hasDeadline)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                accessoryControlsVisible = true
            }
            .task(id: focusRequestID) {
                // This also runs on insertion when the panel became key before
                // SwiftUI installed the text field.
                await Task.yield()
                guard !Task.isCancelled else { return }
                titleFocused = true
            }
            .onExitCommand(perform: cancel)
            .accessibilityElement(children: .contain)
            .accessibilityHint(accessibilityHint)
            .accessibilityIdentifier(accessibilityPrefix)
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

            TextField(titlePlaceholder, text: $title)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($titleFocused)
                .disabled(isSubmitting)
                .onSubmit(submit)
                .accessibilityIdentifier("\(accessibilityPrefix).title")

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
        .frame(height: rowHeight)
    }

    private var selectedProject: ProjectSummary? {
        projects.first { $0.id == projectID }
    }

    private var projectButton: some View {
        Button {
            isDeadlinePopoverPresented = false
            isProjectPopoverPresented = true
        } label: {
            Label {
                Text(selectedProject?.title ?? "Project")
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
        .accessibilityIdentifier("\(accessibilityPrefix).projectButton")
        .popover(isPresented: $isProjectPopoverPresented, arrowEdge: .bottom) {
            projectPopover
        }
    }

    private var projectPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(projects) { project in
                Button {
                    projectID = project.id
                    isProjectPopoverPresented = false
                    titleFocused = true
                } label: {
                    HStack {
                        Text(project.title)
                            .lineLimit(1)
                        Spacer()
                        if project.id == projectID {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(accessibilityPrefix).project.\(project.id)")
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
        .foregroundStyle(hasDeadline ? Color.accentColor : Color.secondary)
        .disabled(isSubmitting)
        .help(hasDeadline ? "Change due date" : "Add a due date")
        .accessibilityIdentifier("\(accessibilityPrefix).deadlineButton")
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

            DatePicker("Date", selection: $deadlineDraft, displayedComponents: .date)
                .datePickerStyle(.compact)
                .accessibilityIdentifier("\(accessibilityPrefix).deadlineDate")

            DatePicker("Time", selection: $deadlineDraft, displayedComponents: .hourAndMinute)
                .datePickerStyle(.compact)
                .accessibilityIdentifier("\(accessibilityPrefix).deadlineTime")

            Divider()

            HStack {
                if hasDeadline {
                    Button("Remove") {
                        hasDeadline = false
                        isDeadlinePopoverPresented = false
                        titleFocused = true
                    }
                    .accessibilityIdentifier("\(accessibilityPrefix).deadlineRemove")
                }

                Spacer()

                Button("Done") {
                    deadline = deadlineDraft
                    hasDeadline = true
                    isDeadlinePopoverPresented = false
                    titleFocused = true
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("\(accessibilityPrefix).deadlineDone")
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
        .accessibilityIdentifier("\(accessibilityPrefix).deadlinePreset.\(identifier)")
    }

    private var deadlineButtonTitle: String {
        guard hasDeadline else { return "Due date" }
        return deadline.formatted(
            .dateTime.month(.abbreviated).day().hour().minute()
        )
    }

    private func presentDeadlinePopover() {
        isProjectPopoverPresented = false
        deadlineDraft = hasDeadline ? deadline : Date().addingTimeInterval(60 * 60)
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
}
