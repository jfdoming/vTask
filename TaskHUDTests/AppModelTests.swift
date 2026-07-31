import Foundation
import XCTest
import VikunjaKit
@testable import TaskHUD

@MainActor
final class AppModelTests: XCTestCase {
    func testStartLoadsPinnedTasksFirstThenUsesDeadlinePriorityOrder() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let service = FakeVikunjaService(tasks: [
            task(id: 4, dueDate: nil, priority: 5),
            task(id: 3, dueDate: now.addingTimeInterval(600), priority: 1, isPinned: true),
            task(id: 2, dueDate: now, priority: 2),
            task(id: 1, dueDate: now, priority: 4),
            task(id: 99, projectID: 99, dueDate: now.addingTimeInterval(-600), priority: 5),
        ])
        let model = try makeConfiguredModel(service: service)

        await model.start()

        XCTAssertEqual(model.tasks.map(\.id), [3, 1, 2, 4])
        XCTAssertEqual(model.pinnedTasks.map(\.id), [3])
        XCTAssertEqual(model.setupPhase, .ready)
        model.stop()
    }

    func testFailedCompletionPreservesTaskAndSurfacesSafeError() async throws {
        let service = FakeVikunjaService(tasks: [task(id: 1)])
        await service.setCompletionError(.networkUnavailable)
        let model = try makeConfiguredModel(service: service)
        await model.start()

        let original = try XCTUnwrap(model.tasks.first)
        await model.complete(original)

        XCTAssertEqual(model.tasks.map(\.id), [1])
        XCTAssertEqual(model.errorMessage, ServiceError.networkUnavailable.errorDescription)
        XCTAssertNil(model.mutatingTaskID)
        model.stop()
    }

    func testPinningReconcilesReturnedStateAndMovesTaskToCurrentGroup() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let service = FakeVikunjaService(tasks: [
            task(id: 1, dueDate: now),
            task(id: 2, dueDate: now.addingTimeInterval(600)),
        ])
        let model = try makeConfiguredModel(service: service)
        await model.start()

        await model.togglePinned(try XCTUnwrap(model.tasks.last))

        let pinningRequests = await service.lastPinningRequest()
        XCTAssertEqual(pinningRequests?.id, 2)
        XCTAssertEqual(pinningRequests?.isPinned, true)
        XCTAssertEqual(model.tasks.map(\.id), [2, 1])
        XCTAssertEqual(model.pinnedTasks.map(\.id), [2])
        XCTAssertNil(model.mutatingTaskID)
        XCTAssertNil(model.pinningTaskID)
        model.stop()
    }

    func testFailedPinningPreservesTaskAndSurfacesSafeError() async throws {
        let service = FakeVikunjaService(tasks: [task(id: 1)])
        await service.setPinningError(.networkUnavailable)
        let model = try makeConfiguredModel(service: service)
        await model.start()

        await model.togglePinned(try XCTUnwrap(model.tasks.first))

        XCTAssertFalse(try XCTUnwrap(model.tasks.first).isPinned)
        XCTAssertEqual(model.errorMessage, ServiceError.networkUnavailable.errorDescription)
        XCTAssertNil(model.mutatingTaskID)
        XCTAssertNil(model.pinningTaskID)
        model.stop()
    }

    func testRepeatingTaskReturnedOpenIsReconciledInsteadOfRemoved() async throws {
        let original = task(id: 1, dueDate: Date(timeIntervalSince1970: 1_800_000_000))
        let rescheduled = TaskSummary(
            id: 1,
            title: original.title,
            projectID: 1,
            projectTitle: "Selected",
            dueDate: Date(timeIntervalSince1970: 1_800_086_400),
            repeatAfter: 86_400,
            isDone: false,
            canWrite: true
        )
        let service = FakeVikunjaService(tasks: [original])
        await service.setCompletionOverride(rescheduled)
        let model = try makeConfiguredModel(service: service)
        await model.start()

        await model.complete(try XCTUnwrap(model.tasks.first))

        XCTAssertEqual(model.tasks.count, 1)
        XCTAssertEqual(model.tasks.first?.dueDate, rescheduled.dueDate)
        XCTAssertFalse(try XCTUnwrap(model.tasks.first).isDone)
        model.stop()
    }

    func testQuickEntryDefaultsToConfiguredProjectAndUsesOptionalDeadline() async throws {
        let service = FakeVikunjaService(tasks: [])
        let model = try makeConfiguredModel(service: service)
        await model.start()
        let deadline = Date(timeIntervalSince1970: 1_900_000_000)

        model.presentQuickEntry()
        model.quickEntryTitle = "  Ship the HUD  "
        model.quickEntryHasDeadline = true
        model.quickEntryDeadline = deadline
        await model.submitQuickEntry()

        let capturedRequest = await service.lastCreation()
        let request = try XCTUnwrap(capturedRequest)
        XCTAssertEqual(request.task.title, "Ship the HUD")
        XCTAssertEqual(request.task.dueDate, deadline)
        XCTAssertEqual(request.projectID, 1)
        XCTAssertEqual(model.tasks.first?.title, "Ship the HUD")
        XCTAssertFalse(model.isQuickEntryPresented)
        model.stop()
    }

    func testQuickEntryCanCreateInAnotherSelectedWritableProject() async throws {
        let service = FakeVikunjaService(tasks: [])
        let model = try makeConfiguredModel(
            service: service,
            selectedProjectIDs: [1, 99]
        )
        await model.start()

        model.presentQuickEntry()
        XCTAssertEqual(model.quickEntryProjectID, 1)
        XCTAssertEqual(Set(model.writableQuickEntryProjects.map(\.id)), [1, 99])

        model.quickEntryProjectID = 99
        model.quickEntryTitle = "File paperwork"
        await model.submitQuickEntry()

        let creation = await service.lastCreation()
        XCTAssertEqual(creation?.projectID, 99)
        XCTAssertFalse(model.isQuickEntryPresented)

        model.presentQuickEntry()
        XCTAssertEqual(model.quickEntryProjectID, 1)
        model.stop()
    }

    func testHUDLayoutShowsAtMostThreeRowsBeforeScrolling() {
        XCTAssertEqual(HUDLayout.queueHeight(taskCount: 0, rowHeight: 62), 62)
        XCTAssertEqual(HUDLayout.queueHeight(taskCount: 2, rowHeight: 62), 124)
        XCTAssertEqual(HUDLayout.queueHeight(taskCount: 10, rowHeight: 62), 186)
        XCTAssertEqual(HUDLayout.maximumVisibleTaskRows, 3)

        let compactHeight = HUDLayout.queueHeight(
            taskCount: 10,
            rowHeight: CompactTaskRowView.rowHeight
        )
        XCTAssertEqual(compactHeight, 3 * CompactTaskRowView.rowHeight)
        XCTAssertLessThan(compactHeight, 3 * TaskRowView.rowHeight)
    }

    func testCollapsingCancelsQuickEntryAndExpandingRestoresTheQueue() async throws {
        let model = try makeConfiguredModel(service: FakeVikunjaService(tasks: []))
        await model.start()
        var keyInputStates: [Bool] = []
        var resizeBehaviors: [HUDContentResizeBehavior] = []
        model.keyInputDidChange = { keyInputStates.append($0) }
        model.contentDidChange = { resizeBehaviors.append($0) }
        model.presentQuickEntry()
        model.quickEntryTitle = "Draft"
        XCTAssertEqual(resizeBehaviors, [.immediate])
        resizeBehaviors.removeAll()

        model.toggleCollapsed()

        XCTAssertTrue(model.isCollapsed)
        XCTAssertFalse(model.isQuickEntryPresented)
        XCTAssertTrue(model.quickEntryTitle.isEmpty)
        XCTAssertEqual(keyInputStates, [true, false])
        XCTAssertEqual(resizeBehaviors.last, .animated)

        model.toggleCollapsed()

        XCTAssertFalse(model.isCollapsed)
        XCTAssertEqual(resizeBehaviors.last, .animated)
        model.stop()
    }

    private func makeConfiguredModel(
        service: FakeVikunjaService,
        selectedProjectIDs: Set<Int64> = [1]
    ) throws -> AppModel {
        let suiteName = "AppModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let preferences = PreferencesStore(userDefaults: defaults)
        try preferences.updateProjectSelection(
            selectedProjectIDs: selectedProjectIDs,
            defaultProjectID: 1,
            writableProjectIDs: [1, 99]
        )

        return AppModel(
            credentialStore: FakeCredentialStore(token: "tk_test"),
            preferencesStore: preferences,
            applicationMonitor: FakeApplicationMonitor(),
            launchAtLoginService: FakeLaunchAtLoginService(),
            serviceFactory: { _, _ in service }
        )
    }

    private func task(
        id: Int64,
        projectID: Int64 = 1,
        dueDate: Date? = nil,
        priority: Int = 0,
        isPinned: Bool = false
    ) -> TaskSummary {
        TaskSummary(
            id: id,
            title: "Task \(id)",
            projectID: projectID,
            projectTitle: projectID == 1 ? "Selected" : "Other",
            dueDate: dueDate,
            priority: priority,
            isPinned: isPinned,
            canWrite: true
        )
    }
}

private actor FakeCredentialStore: CredentialStoring {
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
private final class FakeApplicationMonitor: ApplicationMonitoring {
    var state = ApplicationMonitor.State(
        foregroundApplication: nil,
        isSessionActive: true,
        areScreensAwake: true
    )
    var onChange: ((ApplicationMonitor.State) -> Void)?

    func start() {}
    func stop() {}
    func runningApplications() -> [ApplicationIdentity] { [] }
}

@MainActor
private final class FakeLaunchAtLoginService: LaunchAtLoginServicing {
    var status: LaunchAtLoginStatus = .disabled

    func setEnabled(_ enabled: Bool) {
        status = enabled ? .enabled : .disabled
    }
}

private actor FakeVikunjaService: VikunjaServing {
    struct Creation: Sendable {
        let task: NewTask
        let projectID: Int64
    }

    struct PinningRequest: Sendable {
        let id: Int64
        let isPinned: Bool
    }

    private var tasks: [TaskSummary]
    private var completionError: ServiceError?
    private var pinningError: ServiceError?
    private var completionOverride: TaskSummary?
    private var creation: Creation?
    private var pinningRequest: PinningRequest?
    private var nextID: Int64 = 1_000

    init(tasks: [TaskSummary]) {
        self.tasks = tasks
    }

    func setCompletionError(_ error: ServiceError?) {
        completionError = error
    }

    func setCompletionOverride(_ task: TaskSummary?) {
        completionOverride = task
    }

    func setPinningError(_ error: ServiceError?) {
        pinningError = error
    }

    func lastCreation() -> Creation? {
        creation
    }

    func lastPinningRequest() -> PinningRequest? {
        pinningRequest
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
            ProjectSummary(id: 1, title: "Selected", permission: .write),
            ProjectSummary(id: 99, title: "Other", permission: .write),
        ]
    }

    func fetchOpenTasks(projectIDs: Set<Int64>) async throws -> [TaskSummary] {
        tasks.filter { projectIDs.contains($0.projectID) && !$0.isDone }
    }

    func createTask(_ task: NewTask, inProject projectID: Int64) async throws -> TaskSummary {
        creation = Creation(task: task, projectID: projectID)
        let created = TaskSummary(
            id: nextID,
            title: task.title,
            projectID: projectID,
            projectTitle: "Selected",
            dueDate: task.dueDate,
            canWrite: true
        )
        nextID += 1
        tasks.append(created)
        return created
    }

    func completeTask(id: Int64) async throws -> TaskSummary {
        if let completionError { throw completionError }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }

        let original = tasks.remove(at: index)
        if let completionOverride {
            tasks.append(completionOverride)
            return completionOverride
        }

        return TaskSummary(
            id: original.id,
            title: original.title,
            projectID: original.projectID,
            projectTitle: original.projectTitle,
            dueDate: original.dueDate,
            priority: original.priority,
            updatedAt: .now,
            isDone: true,
            isPinned: original.isPinned,
            canWrite: original.canWrite
        )
    }

    func setTaskPinned(id: Int64, isPinned: Bool) async throws -> TaskSummary {
        pinningRequest = PinningRequest(id: id, isPinned: isPinned)
        if let pinningError { throw pinningError }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw ServiceError.invalidResponse
        }
        let original = tasks[index]
        let updated = TaskSummary(
            id: original.id,
            title: original.title,
            projectID: original.projectID,
            projectTitle: original.projectTitle,
            identifier: original.identifier,
            dueDate: original.dueDate,
            priority: original.priority,
            repeatAfter: original.repeatAfter,
            repeatMode: original.repeatMode,
            updatedAt: .now,
            isDone: original.isDone,
            isPinned: isPinned,
            canWrite: original.canWrite
        )
        tasks[index] = updated
        return updated
    }
}
