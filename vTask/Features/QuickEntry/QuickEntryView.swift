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

    var body: some View {
        TaskEntryRow(
            title: $model.quickEntryTitle,
            projectID: $model.quickEntryProjectID,
            projects: model.writableQuickEntryProjects,
            hasDeadline: $model.quickEntryHasDeadline,
            deadline: $model.quickEntryDeadline,
            isSubmitting: model.mutatingTaskID == -1,
            focusRequestID: model.quickEntryFocusRequestID,
            titlePlaceholder: "Add task…",
            rowHeight: QuickEntryLayout.titleRowHeight,
            accessibilityPrefix: "vtask.quickEntry",
            accessibilityHint: "Press Return to add the task or Escape to cancel",
            motionAnimation: motionAnimation,
            submit: submit,
            cancel: model.cancelQuickEntry
        )
    }

    private func submit() {
        guard model.canSubmitQuickEntry else { return }
        Task { await model.submitQuickEntry() }
    }
}
