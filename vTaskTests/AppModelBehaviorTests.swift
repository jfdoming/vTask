import Foundation
import XCTest
import VikunjaKit
@testable import vTask

@MainActor
final class AppModelBehaviorTests: XCTestCase {
    func testInitialLoadStaysInLoadingPhaseUntilFirstTaskFetchCompletes() async throws {
        let gate = AsyncGate()
        let service = BehaviorFakeVikunjaService(
            tasks: [makeTask(id: 1)],
            fetchGate: gate
        )
        let model = try makeConfiguredModel(service: service)
        defer { model.stop() }

        let startTask = Task { await model.start() }
        while await service.fetchCount() == 0 {
            await Task.yield()
        }

        XCTAssertEqual(model.setupPhase, .loading)
        XCTAssertFalse(model.hasLoadedTasks)

        await gate.open()
        await startTask.value

        XCTAssertEqual(model.setupPhase, .ready)
        XCTAssertTrue(model.hasLoadedTasks)
        XCTAssertEqual(model.tasks.map(\.id), [1])
    }

    func testReadOnlyTaskCannotStartCompletionMutation() async throws {
        let readOnlyTask = makeTask(id: 10, canWrite: false)
        let service = BehaviorFakeVikunjaService(tasks: [readOnlyTask])
        let model = try makeConfiguredModel(service: service)
        defer { model.stop() }
        await model.start()

        await model.toggleCompletion(try XCTUnwrap(model.tasks.first))

        let completedTaskIDs = await service.completedTaskIDs()
        XCTAssertEqual(model.tasks, [readOnlyTask])
        XCTAssertNil(model.mutatingTaskID)
        XCTAssertTrue(completedTaskIDs.isEmpty)
    }

    func testReadOnlyTaskCannotStartPinningMutation() async throws {
        let readOnlyTask = makeTask(id: 11, canWrite: false)
        let service = BehaviorFakeVikunjaService(tasks: [readOnlyTask])
        let model = try makeConfiguredModel(service: service)
        defer { model.stop() }
        await model.start()

        await model.togglePinned(try XCTUnwrap(model.tasks.first))

        let requests = await service.pinnedTaskRequests()
        XCTAssertEqual(model.tasks, [readOnlyTask])
        XCTAssertNil(model.mutatingTaskID)
        XCTAssertNil(model.pinningTaskID)
        XCTAssertTrue(requests.isEmpty)
    }

    func testReadOnlyOrCompletedTaskCannotEditTitle() async throws {
        let readOnly = makeTask(id: 12, canWrite: false)
        let completed = makeTask(id: 13, completedAt: .now, isDone: true)
        let service = BehaviorFakeVikunjaService(tasks: [readOnly, completed])
        let model = try makeConfiguredModel(service: service)
        defer { model.stop() }
        await model.start()

        model.presentTaskTitleEditor(readOnly)
        XCTAssertNil(model.titleEditingTaskID)

        model.presentTaskTitleEditor(completed)
        XCTAssertNil(model.titleEditingTaskID)
    }

    func testFailedRefreshPreservesLastResultAndLaterRefreshRecovers() async throws {
        let original = makeTask(id: 20)
        let recovered = makeTask(id: 21)
        let service = BehaviorFakeVikunjaService(tasks: [original])
        let model = try makeConfiguredModel(service: service)
        defer { model.stop() }
        await model.start()
        XCTAssertEqual(model.tasks.map(\.id), [original.id])

        await service.replaceTasks(with: [recovered])
        await service.setFetchError(.networkUnavailable)
        await model.refresh()

        XCTAssertEqual(model.tasks.map(\.id), [original.id])
        XCTAssertNotNil(model.errorMessage)

        await service.setFetchError(nil)
        await model.refresh()

        XCTAssertEqual(model.tasks.map(\.id), [recovered.id])
        XCTAssertNil(model.errorMessage)
    }

    func testFailedRefreshStillExpiresCompletedTasksLocally() async throws {
        var now = Date(timeIntervalSince1970: 1_900_000_000)
        let open = makeTask(id: 22)
        let completed = makeTask(
            id: 23,
            completedAt: now.addingTimeInterval(-299),
            isDone: true
        )
        let service = BehaviorFakeVikunjaService(tasks: [open, completed])
        let model = try makeConfiguredModel(service: service, now: { now })
        defer { model.stop() }
        await model.start()
        XCTAssertEqual(model.tasks.map(\.id), [open.id, completed.id])

        now.addTimeInterval(2)
        await service.setFetchError(.networkUnavailable)
        await model.refresh()

        XCTAssertEqual(model.tasks.map(\.id), [open.id])
        XCTAssertNotNil(model.errorMessage)
    }

    func testOnlyUserInitiatedRefreshShowsRefreshIndicator() async throws {
        let gate = AsyncGate()
        await gate.open()
        let service = BehaviorFakeVikunjaService(
            tasks: [makeTask(id: 24)],
            fetchGate: gate
        )
        let model = try makeConfiguredModel(service: service)
        defer { model.stop() }
        await model.start()

        await gate.close()
        let automaticRefresh = Task { await model.refresh() }
        while await service.fetchCount() < 2 {
            await Task.yield()
        }

        XCTAssertTrue(model.isRefreshing)
        XCTAssertFalse(model.isRefreshIndicatorVisible)

        await gate.open()
        await automaticRefresh.value
        XCTAssertFalse(model.isRefreshing)
        XCTAssertFalse(model.isRefreshIndicatorVisible)

        await gate.close()
        let manualRefresh = Task { await model.refresh(showProgress: true) }
        while await service.fetchCount() < 3 {
            await Task.yield()
        }

        XCTAssertTrue(model.isRefreshing)
        XCTAssertTrue(model.isRefreshIndicatorVisible)

        await gate.open()
        await manualRefresh.value
        XCTAssertFalse(model.isRefreshing)
        XCTAssertFalse(model.isRefreshIndicatorVisible)
    }

    func testWhitespaceQuickEntryTitleIsRejectedWithoutMutation() async throws {
        let original = makeTask(id: 30)
        let service = BehaviorFakeVikunjaService(tasks: [original])
        let model = try makeConfiguredModel(service: service)
        defer { model.stop() }
        await model.start()
        model.presentQuickEntry()
        model.quickEntryTitle = "  \n\t  "

        await model.submitQuickEntry()

        let creationCount = await service.creationCount()
        XCTAssertEqual(creationCount, 0)
        XCTAssertEqual(model.tasks.map(\.id), [original.id])
        XCTAssertNil(model.mutatingTaskID)
        XCTAssertTrue(model.isQuickEntryPresented)
        XCTAssertEqual(model.quickEntryTitle, "  \n\t  ")
        XCTAssertNotNil(model.errorMessage)
    }

    func testNarrowingProjectSelectionRemovesStaleTasksWhenRefreshFails() async throws {
        let retained = makeTask(id: 40, projectID: 1)
        let stale = makeTask(id: 41, projectID: 2)
        let service = BehaviorFakeVikunjaService(tasks: [retained, stale])
        let model = try makeConfiguredModel(
            service: service,
            selectedProjectIDs: [1, 2]
        )
        defer { model.stop() }
        await model.start()
        XCTAssertEqual(Set(model.tasks.map(\.id)), [retained.id, stale.id])

        await service.setFetchError(.networkUnavailable)
        model.setSettingsProject(2, selected: false)
        await model.saveSettingsProjectSelection()

        let fetchCount = await service.fetchCount()
        XCTAssertEqual(model.tasks.map(\.id), [retained.id])
        XCTAssertEqual(model.settingsSelectedProjectIDs, [1])
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(fetchCount, 2)
    }

    func testVisibilityCallbackIsDeduplicatedAndMissingForegroundKeepsLastExternalApp() async throws {
        let service = BehaviorFakeVikunjaService(tasks: [])
        let monitor = BehaviorFakeApplicationMonitor()
        let model = try makeConfiguredModel(service: service, applicationMonitor: monitor)
        defer { model.stop() }
        var visibilityChanges: [Bool] = []
        model.visibilityDidChange = { visibilityChanges.append($0) }

        await model.start()
        monitor.emit(monitor.state)
        monitor.emit(monitor.state)

        let externalApp = ApplicationIdentity(
            processIdentifier: 400,
            displayName: "Editor",
            bundleIdentifier: "com.example.Editor",
            fallbackPath: "/Applications/Editor.app",
            supportsGameMode: false,
            applicationCategory: nil
        )
        monitor.emit(.init(
            foregroundApplication: externalApp,
            isSessionActive: true,
            areScreensAwake: true
        ))
        monitor.emit(.init(
            foregroundApplication: nil,
            isSessionActive: true,
            areScreensAwake: true
        ))

        XCTAssertEqual(visibilityChanges, [true])
        XCTAssertEqual(model.lastExternalIdentity, externalApp)

        let inactive = ApplicationMonitor.State(
            foregroundApplication: externalApp,
            isSessionActive: false,
            areScreensAwake: true
        )
        monitor.emit(inactive)
        monitor.emit(inactive)
        monitor.emit(.init(
            foregroundApplication: externalApp,
            isSessionActive: true,
            areScreensAwake: true
        ))

        XCTAssertEqual(visibilityChanges, [true, false, true])
    }

    private func makeConfiguredModel(
        service: BehaviorFakeVikunjaService,
        selectedProjectIDs: Set<Int64> = [1],
        defaultProjectID: Int64 = 1,
        applicationMonitor: BehaviorFakeApplicationMonitor = BehaviorFakeApplicationMonitor(),
        now: @escaping () -> Date = Date.init
    ) throws -> AppModel {
        let suiteName = "AppModelBehaviorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let preferences = PreferencesStore(userDefaults: defaults)
        try preferences.updateProjectSelection(
            selectedProjectIDs: selectedProjectIDs,
            defaultProjectID: defaultProjectID,
            writableProjectIDs: [1, 2]
        )

        return AppModel(
            credentialStore: BehaviorFakeCredentialStore(token: "tk_behavior_test"),
            preferencesStore: preferences,
            applicationMonitor: applicationMonitor,
            launchAtLoginService: BehaviorFakeLaunchAtLoginService(),
            now: now,
            serviceFactory: { _, _ in service }
        )
    }

    private func makeTask(
        id: Int64,
        projectID: Int64 = 1,
        canWrite: Bool = true,
        completedAt: Date? = nil,
        isDone: Bool = false
    ) -> TaskSummary {
        TaskSummary(
            id: id,
            title: "Task \(id)",
            projectID: projectID,
            projectTitle: "Project \(projectID)",
            completedAt: completedAt,
            isDone: isDone,
            canWrite: canWrite
        )
    }
}

private actor BehaviorFakeCredentialStore: CredentialStoring {
    private var storedToken: String?

    init(token: String?) {
        storedToken = token
    }

    func token(for origin: ServerOrigin) async throws -> String? {
        storedToken
    }

    func storeToken(_ token: String, for origin: ServerOrigin) async throws {
        storedToken = token
    }

    func removeToken(for origin: ServerOrigin) async throws {
        storedToken = nil
    }
}

@MainActor
private final class BehaviorFakeApplicationMonitor: ApplicationMonitoring {
    var state = ApplicationMonitor.State(
        foregroundApplication: nil,
        isSessionActive: true,
        areScreensAwake: true
    )
    var onChange: ((ApplicationMonitor.State) -> Void)?

    func start() {}
    func stop() {}
    func runningApplications() -> [ApplicationIdentity] { [] }

    func emit(_ newState: ApplicationMonitor.State) {
        state = newState
        onChange?(newState)
    }
}

@MainActor
private final class BehaviorFakeLaunchAtLoginService: LaunchAtLoginServicing {
    var status: LaunchAtLoginStatus = .disabled

    func setEnabled(_ enabled: Bool) {
        status = enabled ? .enabled : .disabled
    }
}

private actor BehaviorFakeVikunjaService: VikunjaServing {
    private var tasks: [TaskSummary]
    private let fetchGate: AsyncGate?
    private var fetchError: ServiceError?
    private var numberOfFetches = 0
    private var numberOfCreations = 0
    private var completionIDs: [Int64] = []
    private var pinningRequests: [(id: Int64, isPinned: Bool)] = []

    init(tasks: [TaskSummary], fetchGate: AsyncGate? = nil) {
        self.tasks = tasks
        self.fetchGate = fetchGate
    }

    func replaceTasks(with tasks: [TaskSummary]) {
        self.tasks = tasks
    }

    func setFetchError(_ error: ServiceError?) {
        fetchError = error
    }

    func fetchCount() -> Int {
        numberOfFetches
    }

    func creationCount() -> Int {
        numberOfCreations
    }

    func completedTaskIDs() -> [Int64] {
        completionIDs
    }

    func pinnedTaskRequests() -> [(id: Int64, isPinned: Bool)] {
        pinningRequests
    }

    func validateConnection() async throws -> InstanceInfo {
        InstanceInfo(
            version: "v2.4.0-test",
            frontendURL: nil,
            maxItemsPerPage: 50,
            supportsConcurrentWrites: false
        )
    }

    func fetchProjects() async throws -> [ProjectSummary] {
        [
            ProjectSummary(id: 1, title: "Project 1", permission: .write),
            ProjectSummary(id: 2, title: "Project 2", permission: .write),
        ]
    }

    func fetchTaskQueue(projectIDs: Set<Int64>) async throws -> [TaskSummary] {
        numberOfFetches += 1
        if let fetchGate {
            await fetchGate.wait()
        }
        if let fetchError { throw fetchError }
        return tasks.filter { projectIDs.contains($0.projectID) }
    }

    func createTask(_ task: NewTask, inProject projectID: Int64) async throws -> TaskSummary {
        numberOfCreations += 1
        let created = TaskSummary(
            id: 1_000 + Int64(numberOfCreations),
            title: task.title,
            projectID: projectID,
            projectTitle: "Project \(projectID)",
            dueDate: task.dueDate,
            canWrite: true
        )
        tasks.append(created)
        return created
    }

    func updateTask(id: Int64, with update: TaskUpdate) async throws -> TaskSummary {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }
        let task = tasks[index]
        var title = task.title
        var projectID = task.projectID
        var dueDate = task.dueDate
        switch update {
        case .title(let value):
            title = value
        case .project(let value):
            projectID = value
        case .dueDate(let value):
            dueDate = value
        }
        let updated = TaskSummary(
            id: task.id,
            title: title,
            projectID: projectID,
            projectTitle: "Project \(projectID)",
            dueDate: dueDate,
            priority: task.priority,
            updatedAt: .now,
            isDone: task.isDone,
            isPinned: task.isPinned,
            canWrite: task.canWrite
        )
        tasks[index] = updated
        return updated
    }

    func setTaskCompletion(id: Int64, isDone: Bool) async throws -> TaskSummary {
        completionIDs.append(id)
        guard let task = tasks.first(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }
        let updated = TaskSummary(
            id: task.id,
            title: task.title,
            projectID: task.projectID,
            projectTitle: task.projectTitle,
            dueDate: task.dueDate,
            priority: task.priority,
            updatedAt: .now,
            completedAt: isDone ? .now : nil,
            isDone: isDone,
            isPinned: task.isPinned,
            canWrite: task.canWrite
        )
        if let index = tasks.firstIndex(where: { $0.id == id }) {
            tasks[index] = updated
        }
        return updated
    }

    func setTaskPinned(id: Int64, isPinned: Bool) async throws -> TaskSummary {
        pinningRequests.append((id, isPinned))
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }
        let task = tasks[index]
        let updated = TaskSummary(
            id: task.id,
            title: task.title,
            projectID: task.projectID,
            projectTitle: task.projectTitle,
            identifier: task.identifier,
            dueDate: task.dueDate,
            priority: task.priority,
            repeatAfter: task.repeatAfter,
            repeatMode: task.repeatMode,
            updatedAt: .now,
            isDone: task.isDone,
            isPinned: isPinned,
            canWrite: task.canWrite
        )
        tasks[index] = updated
        return updated
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pendingWaiters = waiters
        waiters.removeAll()
        pendingWaiters.forEach { $0.resume() }
    }

    func close() {
        isOpen = false
    }
}
