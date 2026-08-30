import AppKit
import SwiftUI
import VikunjaKit

struct TaskRowView: View {
    static let rowHeight: CGFloat = 62

    @Bindable var model: AppModel
    let task: TaskSummary
    let motionAnimation: Animation?

    @Environment(\.calendar) private var calendar
    @FocusState private var titleFocused: Bool
    @State private var isProjectPopoverPresented = false
    @State private var isDeadlinePopoverPresented = false
    @State private var deadlineDraft = Date()

    var body: some View {
        HStack(spacing: 10) {
            TaskCompletionButton(
                task: task,
                isCompleting: isCompleting,
                mutationBlocked: mutationBlocked,
                motionAnimation: motionAnimation,
                toggleCompletion: {
                    Task {
                        guard await model.commitTaskTitleEditIfNeeded() else { return }
                        await model.toggleCompletion(task)
                    }
                }
            )

            VStack(alignment: .leading, spacing: 4) {
                titleField

                HStack(spacing: 7) {
                    projectField

                    if task.isDone, let completedAt = task.completedAt {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Label(
                                CompletionStatusText.string(
                                    completedAt: completedAt,
                                    now: context.date
                                ),
                                systemImage: "clock"
                            )
                            .foregroundStyle(.green)
                            .accessibilityIdentifier("vtask.completed.\(task.id)")
                        }
                    } else if task.canWrite {
                        deadlineField
                    } else if let dueDate = task.dueDate {
                        Label(dueDate.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                            .foregroundStyle(dueDate < .now ? .red : .secondary)
                    }

                    if !task.isDone, task.priority > 0 {
                        Label("\(task.priority)", systemImage: "flag.fill")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if !task.isDone {
                TaskPinButton(
                    task: task,
                    isPinning: isPinning,
                    mutationBlocked: mutationBlocked,
                    motionAnimation: motionAnimation,
                    togglePinned: {
                        Task {
                            guard await model.commitTaskTitleEditIfNeeded() else { return }
                            await model.togglePinned(task)
                        }
                    }
                )
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vtask.task.\(task.id)")
    }

    @ViewBuilder
    private var titleField: some View {
        if model.titleEditingTaskID == task.id {
            TextField("Task title", text: $model.taskTitleDraft)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .rounded, weight: .medium))
                .focused($titleFocused)
                .disabled(model.mutatingTaskID != nil)
                .background {
                    TaskTitleClickAwayMonitor {
                        Task {
                            titleFocused = false
                            await model.submitTaskTitleEdit()
                        }
                    }
                }
                .onSubmit {
                    Task { await model.submitTaskTitleEdit() }
                }
                .onExitCommand(perform: model.cancelTaskTitleEdit)
                .onChange(of: titleFocused) { wasFocused, isFocused in
                    guard wasFocused,
                          !isFocused,
                          model.titleEditingTaskID == task.id
                    else { return }
                    Task { await model.submitTaskTitleEdit() }
                }
                .task(id: model.taskTitleFocusRequestID) {
                    await Task.yield()
                    guard !Task.isCancelled,
                          model.titleEditingTaskID == task.id
                    else { return }
                    titleFocused = true
                }
                .overlay(alignment: .trailing) {
                    if isUpdating(.title) {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .accessibilityHint("Press Return to save the title or Escape to cancel")
                .accessibilityIdentifier("vtask.task.\(task.id).titleEditor")
        } else {
            Text(task.title)
                .font(.system(.body, design: .rounded, weight: .medium))
                .foregroundStyle(task.isDone ? .secondary : .primary)
                .strikethrough(task.isDone, color: .secondary)
                .lineLimit(1)
                .overlay {
                    if task.canWrite, !task.isDone {
                        Button {
                            Task {
                                guard await model.commitTaskTitleEditIfNeeded() else { return }
                                model.presentTaskTitleEditor(task)
                            }
                        } label: {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(TaskFieldPressButtonStyle())
                        .disabled(mutationBlocked)
                        .help("Edit task title")
                        .accessibilityLabel("Edit task title")
                        .accessibilityIdentifier("vtask.task.\(task.id).title")
                    }
                }
        }
    }

    private var projectField: some View {
        HStack(spacing: 4) {
            if isUpdating(.project) {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "folder")
            }
            Text(task.projectTitle ?? "Project \(task.projectID)")
                .lineLimit(1)
        }
        .overlay {
            if task.canWrite, !task.isDone {
                Button {
                    Task {
                        guard await model.commitTaskTitleEditIfNeeded() else { return }
                        isDeadlinePopoverPresented = false
                        isProjectPopoverPresented = true
                    }
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TaskFieldPressButtonStyle())
                .disabled(mutationBlocked)
                .help("Change project")
                .accessibilityLabel("Change project")
                .accessibilityIdentifier("vtask.task.\(task.id).project")
            }
        }
        .popover(isPresented: $isProjectPopoverPresented, arrowEdge: .bottom) {
            projectPopover
        }
    }

    private var projectPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.writableQuickEntryProjects) { project in
                Button {
                    isProjectPopoverPresented = false
                    Task {
                        await model.updateTaskProject(
                            taskID: task.id,
                            projectID: project.id
                        )
                    }
                } label: {
                    HStack {
                        Text(project.title)
                            .lineLimit(1)
                        Spacer()
                        if project.id == task.projectID {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("vtask.task.\(task.id).project.\(project.id)")
            }
        }
        .padding(8)
        .frame(width: 220)
    }

    private var deadlineField: some View {
        HStack(spacing: 4) {
            if isUpdating(.dueDate) {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "calendar")
            }
            Text(deadlineTitle)
                .lineLimit(1)
        }
        .foregroundStyle(deadlineColor)
        .overlay {
            Button {
                Task {
                    guard await model.commitTaskTitleEditIfNeeded() else { return }
                    presentDeadlinePopover()
                }
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(TaskFieldPressButtonStyle())
            .disabled(mutationBlocked)
            .help(task.dueDate == nil ? "Add a due date" : "Change due date")
            .accessibilityLabel(task.dueDate == nil ? "Add a due date" : "Change due date")
            .accessibilityIdentifier("vtask.task.\(task.id).deadline")
        }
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
                .accessibilityIdentifier("vtask.task.\(task.id).deadlineDate")

            DatePicker("Time", selection: $deadlineDraft, displayedComponents: .hourAndMinute)
                .datePickerStyle(.compact)
                .accessibilityIdentifier("vtask.task.\(task.id).deadlineTime")

            Divider()

            HStack {
                if task.dueDate != nil {
                    Button("Remove") {
                        isDeadlinePopoverPresented = false
                        Task {
                            await model.updateTaskDueDate(taskID: task.id, dueDate: nil)
                        }
                    }
                    .accessibilityIdentifier("vtask.task.\(task.id).deadlineRemove")
                }

                Spacer()

                Button("Done") {
                    isDeadlinePopoverPresented = false
                    Task {
                        await model.updateTaskDueDate(
                            taskID: task.id,
                            dueDate: deadlineDraft
                        )
                    }
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("vtask.task.\(task.id).deadlineDone")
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
        .accessibilityIdentifier("vtask.task.\(task.id).deadlinePreset.\(identifier)")
    }

    private var deadlineTitle: String {
        guard let dueDate = task.dueDate else { return "Due date" }
        return dueDate.formatted(date: .abbreviated, time: .shortened)
    }

    private var deadlineColor: Color {
        guard let dueDate = task.dueDate else { return .secondary }
        return dueDate < .now ? .red : .secondary
    }

    private var mutationBlocked: Bool {
        model.mutatingTaskID != nil
    }

    private var isCompleting: Bool {
        model.mutatingTaskID == task.id
            && model.pinningTaskID != task.id
            && model.taskFieldMutation?.taskID != task.id
    }

    private var isPinning: Bool {
        model.pinningTaskID == task.id
    }

    private func isUpdating(_ field: EditableTaskField) -> Bool {
        model.taskFieldMutation == TaskFieldMutation(taskID: task.id, field: field)
    }

    private func presentDeadlinePopover() {
        isProjectPopoverPresented = false
        deadlineDraft = task.dueDate ?? Date().addingTimeInterval(60 * 60)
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

private struct TaskFieldPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.black.opacity(configuration.isPressed ? 0.08 : 0))
            }
    }
}

/// Watches only mouse clicks delivered to vTask's own window. This does not
/// install a global monitor or require a privacy-sensitive macOS permission.
private struct TaskTitleClickAwayMonitor: NSViewRepresentable {
    let commit: () -> Void

    func makeNSView(context: Context) -> ClickAwayMonitorView {
        let view = ClickAwayMonitorView()
        view.commit = commit
        return view
    }

    func updateNSView(_ nsView: ClickAwayMonitorView, context: Context) {
        nsView.commit = commit
        nsView.startMonitoringIfPossible()
    }

    static func dismantleNSView(_ nsView: ClickAwayMonitorView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    final class ClickAwayMonitorView: NSView {
        var commit: (() -> Void)?
        private var eventMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            startMonitoringIfPossible()
        }

        func startMonitoringIfPossible() {
            guard window != nil, eventMonitor == nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
                [weak self] event in
                guard let self,
                      event.window === window,
                      !bounds.contains(convert(event.locationInWindow, from: nil))
                else { return event }
                commit?()
                return event
            }
        }

        func stopMonitoring() {
            guard let eventMonitor else { return }
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}

enum CompletionStatusText {
    static func string(completedAt: Date, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(completedAt))
        guard elapsed >= 60 else { return "Completed just now" }
        let minutes = max(1, Int(elapsed / 60))
        return "Completed \(minutes) min ago"
    }
}

struct CompactTaskRowView: View {
    static let rowHeight: CGFloat = 40

    let task: TaskSummary
    let isCompleting: Bool
    let isPinning: Bool
    let mutationBlocked: Bool
    let motionAnimation: Animation?
    let toggleCompletion: () -> Void
    let togglePinned: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TaskCompletionButton(
                task: task,
                isCompleting: isCompleting,
                mutationBlocked: mutationBlocked,
                motionAnimation: motionAnimation,
                toggleCompletion: toggleCompletion
            )

            Text(task.title)
                .font(.system(.callout, design: .rounded, weight: .medium))
                .lineLimit(1)

            Spacer(minLength: 6)

            if let dueDate = task.dueDate {
                Label(
                    dueDate.formatted(.dateTime.month(.abbreviated).day()),
                    systemImage: "calendar"
                )
                .font(.caption2)
                .foregroundStyle(dueDate < .now ? .red : .secondary)
                .fixedSize()
            }

            TaskPinButton(
                task: task,
                isPinning: isPinning,
                mutationBlocked: mutationBlocked,
                motionAnimation: motionAnimation,
                togglePinned: togglePinned
            )
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vtask.compactTask.\(task.id)")
    }
}

private struct TaskCompletionButton: View {
    let task: TaskSummary
    let isCompleting: Bool
    let mutationBlocked: Bool
    let motionAnimation: Animation?
    let toggleCompletion: () -> Void

    var body: some View {
        Button(action: toggleCompletion) {
            Group {
                if isCompleting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .contentTransition(.opacity)
        }
        .buttonStyle(.plain)
        .foregroundStyle(controlColor)
        .disabled(mutationBlocked || !task.canWrite)
        .help(helpText)
        .animation(motionAnimation, value: isCompleting)
        .animation(motionAnimation, value: task.isDone)
        .accessibilityLabel(helpText)
        .accessibilityIdentifier("vtask.complete.\(task.id)")
    }

    private var controlColor: Color {
        guard task.canWrite else { return .secondary }
        return task.isDone ? .green : .accentColor
    }

    private var helpText: String {
        guard task.canWrite else { return "This project is read-only" }
        return task.isDone ? "Unmark complete" : "Mark complete"
    }
}

private struct TaskPinButton: View {
    let task: TaskSummary
    let isPinning: Bool
    let mutationBlocked: Bool
    let motionAnimation: Animation?
    let togglePinned: () -> Void

    var body: some View {
        Button(action: togglePinned) {
            Group {
                if isPinning {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: task.isPinned ? "pin.fill" : "pin")
                        .font(.body)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .contentTransition(.opacity)
        }
        .buttonStyle(.plain)
        .foregroundStyle(task.canWrite && task.isPinned ? Color.accentColor : Color.secondary)
        .disabled(mutationBlocked || !task.canWrite)
        .help(helpText)
        .animation(motionAnimation, value: isPinning)
        .animation(motionAnimation, value: task.isPinned)
        .accessibilityLabel(helpText)
        .accessibilityIdentifier("vtask.pin.\(task.id)")
    }

    private var helpText: String {
        guard task.canWrite else { return "This project is read-only" }
        return task.isPinned ? "Remove from current" : "Make current"
    }
}
