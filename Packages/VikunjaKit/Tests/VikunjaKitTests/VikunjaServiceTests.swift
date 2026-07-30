import Foundation
import XCTest
@testable import VikunjaKit

final class VikunjaServiceTests: XCTestCase {
    func testProjectEnvelopeDecodesStringBackedSubscriptionEntity() throws {
        let payload = Data(#"""
        {
          "items": [
            {
              "id": 1,
              "title": "Inbox",
              "subscription": {
                "entity": "project",
                "entity_id": 1,
                "id": 42
              }
            }
          ],
          "page": 1,
          "per_page": 50,
          "total": 1,
          "total_pages": 1
        }
        """#.utf8)

        let envelope = try JSONDecoder().decode(
            Components.Schemas.PaginatedProject.self,
            from: payload
        )

        XCTAssertEqual(envelope.items?.first?.subscription?.entity, "project")
    }

    func testProjectFetchIgnoresFavoritesPseudoProject() async throws {
        let stub = StubAPIClient(projectPages: [[
            wireProject(id: -1, title: "Favorites", permission: 0),
            wireProject(id: 7, title: "Inbox", permission: 2),
        ]])
        let service = VikunjaService(client: stub)

        let projects = try await service.fetchProjects()

        XCTAssertEqual(projects.map(\.id), [7])
        XCTAssertEqual(projects.map(\.title), ["Inbox"])
    }

    func testValidationAndPaginationCacheProjectPermissions() async throws {
        let stub = StubAPIClient(
            infoBody: .init(
                concurrentWrites: false,
                frontendUrl: "https://tasks.example.test",
                maxItemsPerPage: 2,
                version: "v2.4.0"
            ),
            projectPages: [
                [
                    wireProject(id: 1, title: "Work", identifier: "WORK", permission: 1),
                    wireProject(id: 2, title: "Reference", permission: 0),
                ],
                [wireProject(id: 3, title: "Archived", archived: true, permission: 2)],
            ]
        )
        let service = VikunjaService(client: stub)

        let info = try await service.validateConnection()
        let projects = try await service.fetchProjects()

        XCTAssertEqual(info.version, "v2.4.0")
        XCTAssertEqual(info.frontendURL?.absoluteString, "https://tasks.example.test")
        XCTAssertEqual(info.maxItemsPerPage, 2)
        XCTAssertFalse(info.supportsConcurrentWrites)
        XCTAssertEqual(projects.map(\.id), [1, 2])
        XCTAssertEqual(projects.map(\.canWrite), [true, false])
        let projectRequestPages = await stub.projectRequestPages
        let projectRequestPageSizes = await stub.projectRequestPageSizes
        let requestedProjectPermissions = await stub.requestedProjectPermissions
        XCTAssertEqual(projectRequestPages, [1, 2, 1, 2])
        XCTAssertEqual(projectRequestPageSizes, [2, 2, 2, 2])
        XCTAssertTrue(requestedProjectPermissions)
    }

    func testTaskFetchFiltersPaginatesNormalizesAndSortsForHUD() async throws {
        let yearOne = try XCTUnwrap(
            Calendar(identifier: .gregorian).date(from: DateComponents(
                calendar: Calendar(identifier: .gregorian),
                timeZone: TimeZone(secondsFromGMT: 0),
                year: 1,
                month: 1,
                day: 1
            ))
        )
        let earlyDeadline = Date(timeIntervalSince1970: 1_800_000_000)
        let laterDeadline = Date(timeIntervalSince1970: 1_900_000_000)
        let stub = StubAPIClient(
            infoBody: .init(maxItemsPerPage: 3, version: "v2.4.0"),
            projectPages: [[
                wireProject(id: 1, title: "Work", permission: 1),
                wireProject(id: 2, title: "Read only", permission: 0),
            ]],
            taskPages: [
                [
                    wireTask(id: 20, title: "Later", projectID: 1, dueDate: laterDeadline, priority: 1),
                    wireTask(id: 30, title: "Sentinel", projectID: 1, dueDate: yearOne, priority: 5),
                    wireTask(id: 999, title: "Outside selection", projectID: 99, priority: 9),
                ],
                [
                    wireTask(id: 10, title: "Early B", projectID: 1, dueDate: earlyDeadline, priority: 3),
                    wireTask(id: 8, title: "Early A", projectID: 1, dueDate: earlyDeadline, priority: 3),
                    wireTask(id: 5, title: "Undated read only", projectID: 2, priority: 2),
                ],
            ]
        )
        let service = VikunjaService(client: stub)
        _ = try await service.validateConnection()

        let tasks = try await service.fetchOpenTasks(projectIDs: [2, 1])

        XCTAssertEqual(tasks.map(\.id), [8, 10, 20, 30, 5])
        XCTAssertNil(tasks.first(where: { $0.id == 30 })?.dueDate)
        XCTAssertEqual(tasks.first(where: { $0.id == 20 })?.projectTitle, "Work")
        XCTAssertTrue(try XCTUnwrap(tasks.first(where: { $0.id == 20 })).canWrite)
        XCTAssertFalse(try XCTUnwrap(tasks.first(where: { $0.id == 5 })).canWrite)
        let taskRequestPages = await stub.taskRequestPages
        let taskRequestPageSizes = await stub.taskRequestPageSizes
        let taskFilters = await stub.taskFilters
        XCTAssertEqual(taskRequestPages, [1, 2])
        XCTAssertEqual(taskRequestPageSizes, [3, 3])
        XCTAssertEqual(
            taskFilters,
            [
                "done = false && project in 1, 2",
                "done = false && project in 1, 2",
            ]
        )
    }

    func testCreateAndCompleteUseNarrowBodiesAndReconcileRepeatingResponse() async throws {
        let deadline = Date(timeIntervalSince1970: 1_850_000_000)
        let nextDeadline = Date(timeIntervalSince1970: 1_850_086_400)
        let stub = StubAPIClient(
            projectPages: [[wireProject(id: 1, title: "Inbox", permission: 2)]],
            createdTask: wireTask(
                id: 501,
                title: "Ship release",
                projectID: 1,
                dueDate: deadline
            ),
            completedTask: wireTask(
                id: 501,
                title: "Ship release",
                projectID: 1,
                dueDate: nextDeadline,
                done: false,
                repeatAfter: 86_400,
                repeatMode: 0
            )
        )
        let service = VikunjaService(client: stub)
        _ = try await service.fetchProjects()

        let created = try await service.createTask(
            NewTask(title: "  Ship release  ", dueDate: deadline),
            inProject: 1
        )
        let reconciled = try await service.completeTask(id: created.id)

        let capturedCreate = await stub.capturedCreate
        let capturedCompletedID = await stub.capturedCompletedID
        let capturedPatchDone = await stub.capturedPatchDone
        XCTAssertEqual(capturedCreate, CapturedCreate(
            projectID: 1,
            title: "Ship release",
            dueDate: deadline
        ))
        XCTAssertEqual(capturedCompletedID, 501)
        XCTAssertEqual(capturedPatchDone, true)
        XCTAssertEqual(reconciled.dueDate, nextDeadline)
        XCTAssertEqual(reconciled.repeatAfter, 86_400)
        XCTAssertFalse(reconciled.isDone, "Repeating tasks may reopen in the PATCH response")
        XCTAssertTrue(reconciled.canWrite)
    }

    func testRFC9457StatusMappingDoesNotExposeProblemDetail() async throws {
        let authStub = StubAPIClient(failure: .projects(status: 401))
        let authService = VikunjaService(client: authStub)
        await assertServiceError(.authenticationRequired) {
            _ = try await authService.validateConnection()
        }

        let serverStub = StubAPIClient(failure: .tasks(status: 500))
        let serverService = VikunjaService(client: serverStub)
        do {
            _ = try await serverService.fetchOpenTasks(projectIDs: [1])
            XCTFail("Expected an error")
        } catch let error as ServiceError {
            XCTAssertEqual(error, .server(statusCode: 500, message: ""))
            XCTAssertFalse(error.localizedDescription.contains("Sensitive task title"))
        }

        let networkStub = StubAPIClient(failure: .networkTasks)
        let networkService = VikunjaService(client: networkStub)
        await assertServiceError(.networkUnavailable) {
            _ = try await networkService.fetchOpenTasks(projectIDs: [1])
        }
    }

    func testValidationUsesProjectsWhenVikunjaRejectsAPITokenOnTokenTest() async throws {
        let declaredErrorStub = StubAPIClient(
            projectPages: [[wireProject(id: 1, title: "Inbox", permission: 2)]],
            failure: .token(status: 401)
        )
        let declaredErrorService = VikunjaService(client: declaredErrorStub)
        let declaredErrorInfo = try await declaredErrorService.validateConnection()
        XCTAssertEqual(declaredErrorInfo.version, "v2.4.0")

        let liveWireMismatchStub = StubAPIClient(
            projectPages: [[wireProject(id: 1, title: "Inbox", permission: 2)]],
            failure: .tokenContentTypeMismatch(status: 401)
        )
        let liveWireMismatchService = VikunjaService(client: liveWireMismatchStub)
        let liveWireMismatchInfo = try await liveWireMismatchService.validateConnection()
        XCTAssertEqual(liveWireMismatchInfo.version, "v2.4.0")
    }

    func testValidationDoesNotIgnoreOtherTokenTestFailures() async throws {
        let stub = StubAPIClient(failure: .token(status: 403))
        let service = VikunjaService(client: stub)

        await assertServiceError(.permissionDenied) {
            _ = try await service.validateConnection()
        }
    }

    func testPollingWaitsUntilMutationFinishes() async throws {
        let stub = StubAPIClient(
            taskPages: [[wireTask(id: 1, title: "Queued", projectID: 1)]],
            holdCreate: true
        )
        let service = VikunjaService(client: stub)

        async let creation = service.createTask(NewTask(title: "Created"), inProject: 1)
        await stub.waitUntilCreateStarts()

        let readStarted = AsyncSignal()
        let readTask = Task {
            await readStarted.signal()
            return try await service.fetchOpenTasks(projectIDs: [1])
        }
        await readStarted.wait()
        for _ in 0..<10 { await Task.yield() }
        let eventsWhileHeld = await stub.eventLog
        XCTAssertEqual(eventsWhileHeld, ["create-start"])

        await stub.releaseCreate()
        _ = try await creation
        _ = try await readTask.value
        let completedEvents = await stub.eventLog
        XCTAssertEqual(completedEvents, ["create-start", "create-end", "tasks-start"])
    }

    func testClientSideValidationAvoidsInvalidRequests() async throws {
        let stub = StubAPIClient()
        let service = VikunjaService(client: stub)

        await assertServiceError(.validation(message: "Select at least one project.")) {
            _ = try await service.fetchOpenTasks(projectIDs: [])
        }
        await assertServiceError(.validation(message: "Enter a task title.")) {
            _ = try await service.createTask(NewTask(title: "  "), inProject: 1)
        }
        let taskRequestPages = await stub.taskRequestPages
        let capturedCreate = await stub.capturedCreate
        XCTAssertTrue(taskRequestPages.isEmpty)
        XCTAssertNil(capturedCreate)
    }

    private func assertServiceError(
        _ expected: ServiceError,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected \(expected)")
        } catch let error as ServiceError {
            XCTAssertEqual(error, expected)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

private actor AsyncSignal {
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        signaled = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }

    func wait() async {
        if signaled { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}
