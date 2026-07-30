import SwiftUI
import VikunjaKit

struct TaskRowView: View {
    static let rowHeight: CGFloat = 62

    let task: TaskSummary
    let isMutating: Bool
    let mutationBlocked: Bool
    let complete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: complete) {
                Group {
                    if isMutating {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "circle")
                            .font(.title3)
                    }
                }
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(task.canWrite ? Color.accentColor : Color.secondary)
            .disabled(mutationBlocked || !task.canWrite)
            .help(task.canWrite ? "Mark complete" : "This project is read-only")
            .accessibilityIdentifier("taskhud.complete.\(task.id)")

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
        }
        .padding(.horizontal, 14)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("taskhud.task.\(task.id)")
    }
}
