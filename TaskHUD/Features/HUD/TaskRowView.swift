import SwiftUI
import VikunjaKit

struct TaskRowView: View {
    static let rowHeight: CGFloat = 62

    let task: TaskSummary
    let isCompleting: Bool
    let isPinning: Bool
    let mutationBlocked: Bool
    let motionAnimation: Animation?
    let complete: () -> Void
    let togglePinned: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            TaskCompletionButton(
                task: task,
                isCompleting: isCompleting,
                mutationBlocked: mutationBlocked,
                motionAnimation: motionAnimation,
                complete: complete
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.system(.body, design: .rounded, weight: .medium))
                    .lineLimit(1)

                HStack(spacing: 7) {
                    Label(task.projectTitle ?? "Project \(task.projectID)", systemImage: "folder")
                        .lineLimit(1)

                    if let dueDate = task.dueDate {
                        Label(dueDate.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                            .foregroundStyle(dueDate < .now ? .red : .secondary)
                    }

                    if task.priority > 0 {
                        Label("\(task.priority)", systemImage: "flag.fill")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            TaskPinButton(
                task: task,
                isPinning: isPinning,
                mutationBlocked: mutationBlocked,
                motionAnimation: motionAnimation,
                togglePinned: togglePinned
            )
        }
        .padding(.horizontal, 14)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("taskhud.task.\(task.id)")
    }
}

struct CompactTaskRowView: View {
    static let rowHeight: CGFloat = 40

    let task: TaskSummary
    let isCompleting: Bool
    let isPinning: Bool
    let mutationBlocked: Bool
    let motionAnimation: Animation?
    let complete: () -> Void
    let togglePinned: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TaskCompletionButton(
                task: task,
                isCompleting: isCompleting,
                mutationBlocked: mutationBlocked,
                motionAnimation: motionAnimation,
                complete: complete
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
    let complete: () -> Void

    var body: some View {
        Button(action: complete) {
            Group {
                if isCompleting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "circle")
                        .font(.title3)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .contentTransition(.opacity)
        }
        .buttonStyle(.plain)
        .foregroundStyle(task.canWrite ? Color.accentColor : Color.secondary)
        .disabled(mutationBlocked || !task.canWrite)
        .help(task.canWrite ? "Mark complete" : "This project is read-only")
        .animation(motionAnimation, value: isCompleting)
        .accessibilityIdentifier("taskhud.complete.\(task.id)")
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
