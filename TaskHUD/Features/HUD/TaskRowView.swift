import SwiftUI
import VikunjaKit

struct TaskRowView: View {
    static let rowHeight: CGFloat = 62

    let task: TaskSummary
    let isCompleting: Bool
    let isPinning: Bool
    let mutationBlocked: Bool
    let motionAnimation: Animation?
    let toggleCompletion: () -> Void
    let togglePinned: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            TaskCompletionButton(
                task: task,
                isCompleting: isCompleting,
                mutationBlocked: mutationBlocked,
                motionAnimation: motionAnimation,
                toggleCompletion: toggleCompletion
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.system(.body, design: .rounded, weight: .medium))
                    .foregroundStyle(task.isDone ? .secondary : .primary)
                    .strikethrough(task.isDone, color: .secondary)
                    .lineLimit(1)

                HStack(spacing: 7) {
                    Label(task.projectTitle ?? "Project \(task.projectID)", systemImage: "folder")
                        .lineLimit(1)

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
                            .accessibilityIdentifier("taskhud.completed.\(task.id)")
                        }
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
                    togglePinned: togglePinned
                )
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("taskhud.task.\(task.id)")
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
        .accessibilityIdentifier("taskhud.compactTask.\(task.id)")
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
        .accessibilityIdentifier("taskhud.complete.\(task.id)")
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
        .accessibilityIdentifier("taskhud.pin.\(task.id)")
    }

    private var helpText: String {
        guard task.canWrite else { return "This project is read-only" }
        return task.isPinned ? "Remove from current" : "Make current"
    }
}
