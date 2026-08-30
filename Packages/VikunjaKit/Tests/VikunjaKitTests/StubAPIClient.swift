import Foundation
import HTTPTypes
import OpenAPIRuntime
@testable import VikunjaKit

enum StubFailure: Sendable {
    case token(status: Int)
    case tokenContentTypeMismatch(status: Int)
    case projects(status: Int)
    case tasks(status: Int)
    case create(status: Int)
    case patch(status: Int)
    case networkTasks
}

struct StubNetworkError: Error {}

struct CapturedCreate: Equatable, Sendable {
    let projectID: Int64
    let title: String?
    let dueDate: Date?
}

struct CapturedUpdate: Equatable, Sendable {
    let taskID: Int64
    let title: String?
    let projectID: Int64?
    let dueDate: Date?
    let removesSubscription: Bool
}

actor StubAPIClient: APIProtocol {
    let infoBody: Components.Schemas.VikunjaInfos
    let projectPages: [[Components.Schemas.Project]]
    let taskPages: [[Components.Schemas.Task]]
    let createdTask: Components.Schemas.Task?
    let updatedTask: Components.Schemas.Task?
    let completedTask: Components.Schemas.Task?
    let pinnedTask: Components.Schemas.Task?
    let failure: StubFailure?

    private(set) var projectRequestPages: [Int64] = []
    private(set) var projectRequestPageSizes: [Int64] = []
    private(set) var requestedProjectPermissions = false
    private(set) var taskRequestPages: [Int64] = []
    private(set) var taskRequestPageSizes: [Int64] = []
    private(set) var taskFilters: [String] = []
    private(set) var capturedCreate: CapturedCreate?
    private(set) var capturedUpdate: CapturedUpdate?
    private(set) var capturedCompletedID: Int64?
    private(set) var capturedPatchDone: Bool?
    private(set) var capturedCompletionRemovesSubscription = false
    private(set) var capturedPinnedID: Int64?
    private(set) var capturedPatchPinned: Bool?
    private(set) var capturedPatchRemovesSubscription = false
    private(set) var eventLog: [String] = []

    private var shouldHoldCreate: Bool
    private var createStarted = false
    private var createStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var createRelease: CheckedContinuation<Void, Never>?

    init(
        infoBody: Components.Schemas.VikunjaInfos = .init(
            concurrentWrites: false,
            frontendUrl: "https://tasks.example.test",
            maxItemsPerPage: 50,
            version: "v2.4.0"
        ),
        projectPages: [[Components.Schemas.Project]] = [[]],
        taskPages: [[Components.Schemas.Task]] = [[]],
        createdTask: Components.Schemas.Task? = nil,
        updatedTask: Components.Schemas.Task? = nil,
        completedTask: Components.Schemas.Task? = nil,
        pinnedTask: Components.Schemas.Task? = nil,
        failure: StubFailure? = nil,
        holdCreate: Bool = false
    ) {
        self.infoBody = infoBody
        self.projectPages = projectPages
        self.taskPages = taskPages
        self.createdTask = createdTask
        self.updatedTask = updatedTask
        self.completedTask = completedTask
        self.pinnedTask = pinnedTask
        self.failure = failure
        shouldHoldCreate = holdCreate
    }

    func info(_ input: Operations.Info.Input) async throws -> Operations.Info.Output {
        .ok(.init(body: .json(infoBody)))
    }

    func tokenTest(_ input: Operations.TokenTest.Input) async throws -> Operations.TokenTest.Output {
        if case .token(let status) = failure {
            return .default(statusCode: status, .init(body: .applicationProblemJson(problem(status: status))))
        }
        if case .tokenContentTypeMismatch(let status) = failure {
            throw ClientError(
                operationID: Operations.TokenTest.id,
                operationInput: input,
                response: HTTPResponse(status: .init(code: status)),
                causeDescription: "Unexpected response content type",
                underlyingError: StubNetworkError()
            )
        }
        return .ok(.init(body: .json(.init(message: "Everything is fine."))))
    }

    func projectsList(_ input: Operations.ProjectsList.Input) async throws -> Operations.ProjectsList.Output {
        if case .projects(let status) = failure {
            return .default(statusCode: status, .init(body: .applicationProblemJson(problem(status: status))))
        }

        let page = input.query.page ?? 1
        projectRequestPages.append(page)
        projectRequestPageSizes.append(input.query.perPage ?? 0)
        requestedProjectPermissions = requestedProjectPermissions || input.query.expand == .permissions
        let items = pageItems(projectPages, page: page)
        return .ok(.init(body: .json(.init(
            items: items,
            page: page,
            perPage: input.query.perPage,
            total: Int64(projectPages.flatMap { $0 }.count),
            totalPages: Int64(projectPages.count)
        ))))
    }

    func tasksList(_ input: Operations.TasksList.Input) async throws -> Operations.TasksList.Output {
        if case .networkTasks = failure {
            throw StubNetworkError()
        }
        if case .tasks(let status) = failure {
            return .default(statusCode: status, .init(body: .applicationProblemJson(problem(status: status))))
        }

        eventLog.append("tasks-start")
        let page = input.query.page ?? 1
        taskRequestPages.append(page)
        taskRequestPageSizes.append(input.query.perPage ?? 0)
        taskFilters.append(input.query.filter ?? "")
        let items = pageItems(taskPages, page: page)
        return .ok(.init(body: .json(.init(
            items: items,
            page: page,
            perPage: input.query.perPage,
            total: Int64(taskPages.flatMap { $0 }.count),
            totalPages: Int64(taskPages.count)
        ))))
    }

    func tasksCreate(_ input: Operations.TasksCreate.Input) async throws -> Operations.TasksCreate.Output {
        if case .create(let status) = failure {
            return .default(statusCode: status, .init(body: .applicationProblemJson(problem(status: status))))
        }

        let requestTask: Components.Schemas.Task
        switch input.body {
        case .json(let task):
            requestTask = task
        }
        capturedCreate = CapturedCreate(
            projectID: input.path.project,
            title: requestTask.title,
            dueDate: requestTask.dueDate
        )

        eventLog.append("create-start")
        createStarted = true
        createStartWaiters.forEach { $0.resume() }
        createStartWaiters.removeAll()
        if shouldHoldCreate {
            await withCheckedContinuation { continuation in
                createRelease = continuation
            }
        }
        eventLog.append("create-end")

        var responseTask = createdTask ?? requestTask
        responseTask.id = responseTask.id ?? 501
        responseTask.projectId = responseTask.projectId ?? input.path.project
        responseTask.done = responseTask.done ?? false
        return .created(.init(body: .json(responseTask)))
    }

    func patchTasksRead(_ input: Operations.PatchTasksRead.Input) async throws -> Operations.PatchTasksRead.Output {
        if case .patch(let status) = failure {
            return .default(statusCode: status, .init(body: .applicationProblemJson(problem(status: status))))
        }

        var responseTask: Components.Schemas.Task
        switch input.body {
        case .applicationJsonPatchJson:
            responseTask = Components.Schemas.Task(
                done: false,
                id: input.path.projecttask,
                projectId: 1,
                title: "JSON patch task"
            )
        case .applicationMergePatchJson(let patch):
            capturedPatchDone = patch.done
            if patch.done != nil {
                capturedCompletedID = input.path.projecttask
                capturedCompletionRemovesSubscription = patch.subscription?.value is NSNull
            }
            capturedPatchPinned = patch.isFavorite
            capturedPatchRemovesSubscription = patch.subscription?.value is NSNull
            if patch.title != nil || patch.projectId != nil || patch.dueDate != nil {
                capturedUpdate = CapturedUpdate(
                    taskID: input.path.projecttask,
                    title: patch.title,
                    projectID: patch.projectId,
                    dueDate: patch.dueDate,
                    removesSubscription: patch.subscription?.value is NSNull
                )
                responseTask = updatedTask ?? Components.Schemas.Task(
                    done: false,
                    dueDate: patch.dueDate,
                    id: input.path.projecttask,
                    projectId: patch.projectId,
                    title: patch.title
                )
            } else if patch.isFavorite != nil {
                capturedPinnedID = input.path.projecttask
                responseTask = pinnedTask ?? Components.Schemas.Task(
                    done: false,
                    id: input.path.projecttask,
                    isFavorite: patch.isFavorite,
                    projectId: 1,
                    title: "Pinned task"
                )
            } else {
                responseTask = completedTask ?? Components.Schemas.Task(
                    done: patch.done,
                    id: input.path.projecttask,
                    projectId: 1,
                    title: "Completed task"
                )
            }
        default:
            capturedPatchDone = nil
            capturedPatchPinned = nil
            responseTask = completedTask ?? Components.Schemas.Task(
                done: true,
                id: input.path.projecttask,
                projectId: 1,
                title: "Completed task"
            )
        }
        return .ok(.init(body: .json(responseTask)))
    }

    func waitUntilCreateStarts() async {
        if createStarted { return }
        await withCheckedContinuation { continuation in
            createStartWaiters.append(continuation)
        }
    }

    func releaseCreate() {
        shouldHoldCreate = false
        createRelease?.resume()
        createRelease = nil
    }

    private func problem(status: Int) -> Components.Schemas.VikunjaErrorModel {
        .init(
            code: 9999,
            detail: "Sensitive task title must not escape the wire layer.",
            status: Int64(status),
            title: "Wire failure"
        )
    }

    private func pageItems<T>(_ pages: [[T]], page: Int64) -> [T] {
        let index = Int(page - 1)
        return pages.indices.contains(index) ? pages[index] : []
    }
}

func wireProject(
    id: Int64,
    title: String,
    identifier: String = "",
    archived: Bool = false,
    permission: Int64? = nil
) -> Components.Schemas.Project {
    .init(
        id: id,
        identifier: identifier,
        isArchived: archived,
        maxPermission: permission,
        title: title
    )
}

func wireTask(
    id: Int64,
    title: String,
    projectID: Int64,
    dueDate: Date? = nil,
    priority: Int64 = 0,
    done: Bool = false,
    repeatAfter: Int64 = 0,
    repeatMode: Int64 = 0,
    isPinned: Bool = false,
    completedAt: Date? = nil,
    updated: Date? = nil
) -> Components.Schemas.Task {
    .init(
        done: done,
        doneAt: completedAt,
        dueDate: dueDate,
        id: id,
        identifier: "TASK-\(id)",
        isFavorite: isPinned,
        priority: priority,
        projectId: projectID,
        repeatAfter: repeatAfter,
        repeatMode: repeatMode,
        title: title,
        updated: updated
    )
}
