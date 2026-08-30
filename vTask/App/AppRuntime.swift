import AppKit
import Foundation
import VikunjaKit

@MainActor
final class AppRuntime {
    static let shared = AppRuntime()

    let model: AppModel
    private let panelController: HUDPanelController
    private var hasStarted = false
    private var pendingContentResizeTask: Task<Void, Never>?
    private var pendingContentResizeShouldAnimate = false

    private init() {
        let preferences: PreferencesStore
        let credentials: any CredentialStoring
        let serviceFactory: AppModel.ServiceFactory

        if ProcessInfo.processInfo.arguments.contains("-ui-testing") {
            let defaults = UserDefaults(suiteName: "me.jfdoming.vTask.UITests")!
            defaults.removePersistentDomain(forName: "me.jfdoming.vTask.UITests")
            preferences = PreferencesStore(userDefaults: defaults)
            try? preferences.updateProjectSelection(
                selectedProjectIDs: [1],
                defaultProjectID: 1,
                writableProjectIDs: [1]
            )
            credentials = InMemoryCredentialStore(token: "tk_ui_testing")
            let testService = UITestVikunjaService()
            serviceFactory = { _, _ in testService }
        } else {
            preferences = PreferencesStore()
            credentials = KeychainTokenStore()
            serviceFactory = { origin, token in
                try VikunjaService(serverOrigin: origin, token: token)
            }
        }

        let model = AppModel(
            credentialStore: credentials,
            preferencesStore: preferences,
            applicationMonitor: ApplicationMonitor(),
            launchAtLoginService: SystemLaunchAtLoginService(),
            serviceFactory: serviceFactory
        )
        let panelController = HUDPanelController(
            rootView: HUDView(model: model),
            animationsAllowed: {
                MotionPolicy.allowsAnimations(
                    userEnabled: model.interfaceAnimationsEnabled,
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                )
            }
        )

        self.model = model
        self.panelController = panelController

        model.visibilityDidChange = { [weak panelController] visible in
            if visible {
                panelController?.show()
                panelController?.resizeToFitContent(animated: false)
            } else {
                panelController?.hide()
            }
        }
        model.keyInputDidChange = { [weak panelController] acceptsInput in
            panelController?.setAcceptsKeyInput(acceptsInput)
        }
        panelController.didBecomeKey = { [weak model] in
            model?.requestActiveEditorFocus()
        }
        model.contentDidChange = { [weak self] behavior in
            self?.scheduleContentResize(behavior: behavior)
        }
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        Task { await model.start() }
    }

    func stop() {
        pendingContentResizeTask?.cancel()
        pendingContentResizeTask = nil
        pendingContentResizeShouldAnimate = false
        model.stop()
    }

    private func scheduleContentResize(behavior: HUDContentResizeBehavior) {
        pendingContentResizeShouldAnimate =
            pendingContentResizeShouldAnimate || behavior == .animated
        pendingContentResizeTask?.cancel()
        pendingContentResizeTask = Task { @MainActor [weak self] in
            // Wait one run-loop turn for SwiftUI to publish its new intrinsic size.
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            let shouldAnimate = pendingContentResizeShouldAnimate
            pendingContentResizeShouldAnimate = false
            panelController.resizeToFitContent(animated: shouldAnimate)
            pendingContentResizeTask = nil
        }
    }
}

private actor InMemoryCredentialStore: CredentialStoring {
    private var tokenValue: String?

    init(token: String?) {
        tokenValue = token
    }

    func token(for origin: ServerOrigin) -> String? {
        tokenValue
    }

    func storeToken(_ token: String, for origin: ServerOrigin) {
        tokenValue = token
    }

    func removeToken(for origin: ServerOrigin) {
        tokenValue = nil
    }
}

private actor UITestVikunjaService: VikunjaServing {
    private var tasks: [TaskSummary] = [
        TaskSummary(
            id: 1,
            title: "Overdue design review",
            projectID: 1,
            projectTitle: "vTask",
            dueDate: Date(timeIntervalSince1970: 1_700_000_000),
            priority: 4,
            isPinned: true,
            canWrite: true
        ),
        TaskSummary(
            id: 2,
            title: "Wire the Vikunja client",
            projectID: 1,
            projectTitle: "vTask",
            dueDate: Date().addingTimeInterval(3_600),
            priority: 3,
            canWrite: true
        ),
        TaskSummary(
            id: 3,
            title: "Test visibility rules",
            projectID: 1,
            projectTitle: "vTask",
            priority: 2,
            canWrite: true
        ),
        TaskSummary(
            id: 4,
            title: "Prepare the first build",
            projectID: 1,
            projectTitle: "vTask",
            priority: 1,
            canWrite: true
        ),
    ]
    private var nextID: Int64 = 5

    func validateConnection() -> InstanceInfo {
        InstanceInfo(
            version: "v2.4.0-ui-test",
            frontendURL: nil,
            maxItemsPerPage: 50,
            supportsConcurrentWrites: false
        )
    }

    func fetchProjects() -> [ProjectSummary] {
        [ProjectSummary(id: 1, title: "vTask", permission: .admin)]
    }

    func fetchTaskQueue(projectIDs: Set<Int64>) -> [TaskSummary] {
        tasks.filter { projectIDs.contains($0.projectID) }
    }

    func createTask(_ task: NewTask, inProject projectID: Int64) -> TaskSummary {
        let created = TaskSummary(
            id: nextID,
            title: task.title,
            projectID: projectID,
            projectTitle: "vTask",
            dueDate: task.dueDate,
            canWrite: true
        )
        nextID += 1
        tasks.append(created)
        return created
    }

    func updateTask(id: Int64, with update: TaskUpdate) throws -> TaskSummary {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }
        let existing = tasks[index]
        var title = existing.title
        var projectID = existing.projectID
        var dueDate = existing.dueDate
        switch update {
        case .title(let value):
            title = value
        case .project(let value):
            projectID = value
        case .dueDate(let value):
            dueDate = value
        }
        let updated = TaskSummary(
            id: existing.id,
            title: title,
            projectID: projectID,
            projectTitle: "vTask",
            identifier: existing.identifier,
            dueDate: dueDate,
            priority: existing.priority,
            repeatAfter: existing.repeatAfter,
            repeatMode: existing.repeatMode,
            updatedAt: .now,
            completedAt: existing.completedAt,
            isDone: existing.isDone,
            isPinned: existing.isPinned,
            canWrite: existing.canWrite
        )
        tasks[index] = updated
        return updated
    }

    func setTaskCompletion(id: Int64, isDone: Bool) throws -> TaskSummary {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }
        let existing = tasks[index]
        let updated = TaskSummary(
            id: existing.id,
            title: existing.title,
            projectID: existing.projectID,
            projectTitle: existing.projectTitle,
            identifier: existing.identifier,
            dueDate: existing.dueDate,
            priority: existing.priority,
            repeatAfter: existing.repeatAfter,
            repeatMode: existing.repeatMode,
            updatedAt: .now,
            completedAt: isDone ? .now : nil,
            isDone: isDone,
            isPinned: existing.isPinned,
            canWrite: existing.canWrite
        )
        tasks[index] = updated
        return updated
    }

    func setTaskPinned(id: Int64, isPinned: Bool) throws -> TaskSummary {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }
        let existing = tasks[index]
        let updated = TaskSummary(
            id: existing.id,
            title: existing.title,
            projectID: existing.projectID,
            projectTitle: existing.projectTitle,
            identifier: existing.identifier,
            dueDate: existing.dueDate,
            priority: existing.priority,
            repeatAfter: existing.repeatAfter,
            repeatMode: existing.repeatMode,
            updatedAt: .now,
            isDone: existing.isDone,
            isPinned: isPinned,
            canWrite: existing.canWrite
        )
        tasks[index] = updated
        return updated
    }
}
