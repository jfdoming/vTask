import SwiftUI
import VikunjaKit

struct HUDView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            switch model.setupPhase {
            case .loading:
                loadingView
            case .connection:
                OnboardingConnectionView(model: model)
            case .projects:
                ProjectSelectionView(model: model)
            case .ready:
                queueView
            }
        }
        .frame(width: 400)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.14), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .accessibilityIdentifier("taskhud.root")
    }

    private var loadingView: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("Loading TaskHUD…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
    }

    private var queueView: some View {
        VStack(spacing: 0) {
            header

            if !model.isCollapsed {
                Divider().opacity(0.45)

                if !model.hasLoadedTasks {
                    initialTaskLoadState
                } else if model.tasks.isEmpty {
                    emptyState
                } else {
                    taskQueue
                }

                if model.isQuickEntryPresented {
                    Divider().opacity(0.45)
                    QuickEntryView(model: model)
                }

                if let message = model.errorMessage {
                    ErrorBanner(message: message) {
                        model.errorMessage = nil
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "checklist")
                .foregroundStyle(.tint)

            Text(taskCountTitle)
                .font(.headline)

            Spacer(minLength: 8)

            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Refreshing tasks")
            }

            HUDIconButton(systemName: "plus", help: "Add task") {
                model.presentQuickEntry()
            }
            .accessibilityIdentifier("taskhud.add")

            HUDIconButton(systemName: "arrow.clockwise", help: "Refresh") {
                Task { await model.refresh() }
            }
            .disabled(model.isRefreshing || model.mutatingTaskID != nil)
            .accessibilityIdentifier("taskhud.refresh")

            HUDIconButton(
                systemName: model.isCollapsed ? "chevron.down" : "chevron.up",
                help: model.isCollapsed ? "Expand" : "Collapse"
            ) {
                model.isCollapsed.toggle()
            }
            .accessibilityIdentifier("taskhud.collapse")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var taskQueue: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(model.tasks) { task in
                    TaskRowView(
                        task: task,
                        isMutating: model.mutatingTaskID == task.id,
                        mutationBlocked: model.mutatingTaskID != nil,
                        complete: { Task { await model.complete(task) } }
                    )
                    .overlay(alignment: .bottom) {
                        if task.id != model.tasks.last?.id {
                            Divider()
                                .padding(.leading, 50)
                                .opacity(0.35)
                        }
                    }
                }
            }
        }
        .scrollIndicators(model.tasks.count > 3 ? .visible : .hidden)
        .frame(height: queueHeight)
        .accessibilityIdentifier("taskhud.queue")
    }

    private var queueHeight: CGFloat {
        HUDLayout.queueHeight(taskCount: model.tasks.count, rowHeight: TaskRowView.rowHeight)
    }

    private var taskCountTitle: String {
        guard model.hasLoadedTasks else { return "Tasks" }
        return model.tasks.count == 1 ? "1 task" : "\(model.tasks.count) tasks"
    }

    private var initialTaskLoadState: some View {
        HStack(spacing: 10) {
            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            Text(model.isRefreshing ? "Loading tasks…" : "Tasks could not be loaded.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityIdentifier("taskhud.tasks-loading")
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
            Text("All clear")
                .font(.headline)
            Text("No incomplete tasks in the selected projects.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityIdentifier("taskhud.empty")
    }
}

enum HUDLayout {
    static let maximumVisibleTaskRows = 3

    static func queueHeight(taskCount: Int, rowHeight: CGFloat) -> CGFloat {
        CGFloat(min(max(taskCount, 1), maximumVisibleTaskRows)) * rowHeight
    }
}

private struct HUDIconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .frame(width: 18, height: 18)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss error")
        }
        .padding(10)
        .background(.orange.opacity(0.10))
        .accessibilityIdentifier("taskhud.error")
    }
}
