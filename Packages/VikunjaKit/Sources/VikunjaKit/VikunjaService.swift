import Foundation
import OpenAPIRuntime
import OpenAPIURLSession

/// Production Vikunja v2 service backed by the selectively generated OpenAPI client.
public actor VikunjaService: VikunjaServing {
    private static let defaultPageSize: Int64 = 50
    private static let maximumPageCount: Int64 = 10_000
    private static let favoritesPseudoProjectID: Int64 = -1

    private let client: any APIProtocol
    private var pageSize = defaultPageSize
    private var projectsByID: [Int64: ProjectSummary] = [:]

    // A small asynchronous read/write gate prevents polling from overlapping a write
    // and serializes writes even across actor re-entrancy at network awaits.
    private var activeReaders = 0
    private var writeInProgress = false
    private var waitingReaders: [CheckedContinuation<Void, Never>] = []
    private var waitingWriters: [CheckedContinuation<Void, Never>] = []

    /// Creates a service for a Vikunja server origin. `/api/v2` is appended once.
    public init(serverOrigin: URL, token: String) throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        try self.init(
            serverOrigin: serverOrigin,
            token: token,
            session: URLSession(configuration: configuration)
        )
    }

    /// Creates a service from a user-entered Vikunja server origin.
    public init(serverOrigin: String, token: String) throws {
        let trimmedOrigin = serverOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedOrigin), !trimmedOrigin.isEmpty else {
            throw ServiceError.invalidServerOrigin
        }
        try self.init(serverOrigin: url, token: token)
    }

    init(serverOrigin: URL, token: String, session: URLSession) throws {
        let apiBaseURL = try APIBaseURL.normalized(from: serverOrigin)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            throw ServiceError.missingToken
        }
        guard cleanToken.unicodeScalars.allSatisfy({ (33...126).contains($0.value) }) else {
            throw ServiceError.authenticationRequired
        }

        client = Client(
            serverURL: apiBaseURL,
            configuration: .init(dateTranscoder: VikunjaDateTranscoder()),
            transport: URLSessionTransport(configuration: .init(session: session)),
            middlewares: [BearerAuthMiddleware(token: cleanToken)]
        )
    }

    /// Test seam which exercises all production mapping, pagination, ordering, and errors.
    init(client: any APIProtocol, pageSize: Int64 = defaultPageSize) {
        self.client = client
        self.pageSize = Self.validPageSize(pageSize)
    }

    public func validateConnection() async throws -> InstanceInfo {
        await beginRead()
        defer { endRead() }

        do {
            let infoResponse = try await client.info()
            let infoBody: Components.Schemas.VikunjaInfos
            switch infoResponse {
            case .ok(let response):
                infoBody = try response.body.json
            case .default(let statusCode, let response):
                throw Self.serviceError(
                    statusCode: statusCode,
                    problem: try response.body.applicationProblemJson
                )
            }

            let version = infoBody.version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !version.isEmpty else {
                throw ServiceError.invalidResponse
            }

            let maxItems = Self.validPageSize(infoBody.maxItemsPerPage ?? Self.defaultPageSize)
            pageSize = min(Self.defaultPageSize, maxItems)
            let instanceInfo = InstanceInfo(
                version: version,
                frontendURL: infoBody.frontendUrl.flatMap(URL.init(string:)),
                maxItemsPerPage: Int(clamping: maxItems),
                supportsConcurrentWrites: infoBody.concurrentWrites ?? false
            )
            VikunjaDiagnostics.event("context=validate-connection stage=info outcome=accepted")

            try await validateAPITokenCompatibility()

            // Project access is part of validation because vTask needs project read
            // scope in addition to a syntactically valid token.
            _ = try await fetchProjectsWithoutGate()
            VikunjaDiagnostics.event("context=validate-connection stage=projects outcome=accepted")
            return instanceInfo
        } catch {
            throw Self.publicError(from: error, context: "validate-connection")
        }
    }

    public func fetchProjects() async throws -> [ProjectSummary] {
        await beginRead()
        defer { endRead() }

        do {
            return try await fetchProjectsWithoutGate()
        } catch {
            throw Self.publicError(from: error, context: "fetch-projects")
        }
    }

    public func fetchTaskQueue(projectIDs: Set<Int64>) async throws -> [TaskSummary] {
        guard !projectIDs.isEmpty else {
            throw ServiceError.validation(message: "Select at least one project.")
        }
        guard projectIDs.allSatisfy({ $0 > 0 }) else {
            throw ServiceError.validation(message: "The selected projects are invalid.")
        }

        await beginRead()
        defer { endRead() }

        do {
            let perPage = pageSize
            let filter = Self.taskQueueFilter(projectIDs: projectIDs)
            var page: Int64 = 1
            var tasks: [TaskSummary] = []

            while page <= Self.maximumPageCount {
                let response = try await client.tasksList(
                    query: .init(page: page, perPage: perPage, filter: filter)
                )
                let envelope: Components.Schemas.PaginatedTask
                switch response {
                case .ok(let success):
                    envelope = try success.body.json
                case .default(let statusCode, let failure):
                    throw Self.serviceError(
                        statusCode: statusCode,
                        problem: try failure.body.applicationProblemJson
                    )
                }

                let wireTasks = envelope.items ?? []
                for wireTask in wireTasks where wireTask.projectId.map(projectIDs.contains) == true {
                    tasks.append(try mapTask(wireTask))
                }

                guard Self.hasNextPage(
                    currentPage: page,
                    totalPages: envelope.totalPages,
                    itemCount: wireTasks.count,
                    perPage: perPage
                ) else {
                    return Self.sortedForHUD(tasks)
                }
                page += 1
            }

            throw ServiceError.invalidResponse
        } catch {
            throw Self.publicError(from: error, context: "fetch-task-queue")
        }
    }

    public func createTask(_ task: NewTask, inProject projectID: Int64) async throws -> TaskSummary {
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw ServiceError.validation(message: "Enter a task title.")
        }
        guard projectID > 0 else {
            throw ServiceError.validation(message: "Choose a valid destination project.")
        }

        await beginWrite()
        defer { endWrite() }

        do {
            let wireTask = Components.Schemas.Task(dueDate: task.dueDate, title: title)
            let response = try await client.tasksCreate(
                path: .init(project: projectID),
                body: .json(wireTask)
            )
            switch response {
            case .created(let success):
                return try mapTask(try success.body.json, fallbackProjectID: projectID)
            case .default(let statusCode, let failure):
                throw Self.serviceError(
                    statusCode: statusCode,
                    problem: try failure.body.applicationProblemJson
                )
            }
        } catch {
            throw Self.publicError(from: error, context: "create-task")
        }
    }

    public func updateTask(id: Int64, with update: TaskUpdate) async throws -> TaskSummary {
        guard id > 0 else {
            throw ServiceError.validation(message: "The selected task is invalid.")
        }

        let validatedUpdate: TaskUpdate
        switch update {
        case .title(let rawTitle):
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                throw ServiceError.validation(message: "Enter a task title.")
            }
            guard title.count <= 1_000 else {
                throw ServiceError.validation(
                    message: "Task titles must be 1,000 characters or fewer."
                )
            }
            validatedUpdate = .title(title)
        case .project(let projectID):
            guard projectID > 0 else {
                throw ServiceError.validation(message: "Choose a valid destination project.")
            }
            if let project = projectsByID[projectID], !project.canWrite {
                throw ServiceError.permissionDenied
            }
            validatedUpdate = .project(projectID)
        case .dueDate:
            validatedUpdate = update
        }

        await beginWrite()
        defer { endWrite() }

        do {
            let removedSubscription = try OpenAPIValueContainer(
                unvalidatedValue: NSNull()
            )
            let patch: Operations.PatchTasksRead.Input.Body.ApplicationMergePatchJsonPayload
            let fallbackProjectID: Int64?
            switch validatedUpdate {
            case .title(let title):
                patch = .init(
                    subscription: removedSubscription,
                    title: title
                )
                fallbackProjectID = nil
            case .project(let projectID):
                patch = .init(
                    projectId: projectID,
                    subscription: removedSubscription
                )
                fallbackProjectID = projectID
            case .dueDate(let dueDate):
                patch = .init(
                    dueDate: dueDate ?? Self.noDueDateSentinel,
                    subscription: removedSubscription
                )
                fallbackProjectID = nil
            }
            let response = try await client.patchTasksRead(
                path: .init(projecttask: id),
                body: .applicationMergePatchJson(patch)
            )
            switch response {
            case .ok(let success):
                return try mapTask(
                    try success.body.json,
                    fallbackProjectID: fallbackProjectID
                )
            case .default(let statusCode, let failure):
                throw Self.serviceError(
                    statusCode: statusCode,
                    problem: try failure.body.applicationProblemJson
                )
            }
        } catch {
            throw Self.publicError(from: error, context: "update-task")
        }
    }

    public func setTaskCompletion(id: Int64, isDone: Bool) async throws -> TaskSummary {
        guard id > 0 else {
            throw ServiceError.validation(message: "The selected task is invalid.")
        }

        await beginWrite()
        defer { endWrite() }

        do {
            let removedSubscription = try OpenAPIValueContainer(
                unvalidatedValue: NSNull()
            )
            let patch = Operations.PatchTasksRead.Input.Body.ApplicationMergePatchJsonPayload(
                done: isDone,
                subscription: removedSubscription
            )
            let response = try await client.patchTasksRead(
                path: .init(projecttask: id),
                body: .applicationMergePatchJson(patch)
            )
            switch response {
            case .ok(let success):
                return try mapTask(try success.body.json)
            case .default(let statusCode, let failure):
                throw Self.serviceError(
                    statusCode: statusCode,
                    problem: try failure.body.applicationProblemJson
                )
            }
        } catch {
            throw Self.publicError(from: error, context: "set-task-completion")
        }
    }

    public func setTaskPinned(id: Int64, isPinned: Bool) async throws -> TaskSummary {
        guard id > 0 else {
            throw ServiceError.validation(message: "The selected task is invalid.")
        }

        await beginWrite()
        defer { endWrite() }

        do {
            VikunjaDiagnostics.pinRequest(isPinned: isPinned)
            let removedSubscription = try OpenAPIValueContainer(
                unvalidatedValue: NSNull()
            )
            let patch = Operations.PatchTasksRead.Input.Body.ApplicationMergePatchJsonPayload(
                isFavorite: isPinned,
                subscription: removedSubscription
            )
            let response = try await client.patchTasksRead(
                path: .init(projecttask: id),
                body: .applicationMergePatchJson(patch)
            )
            switch response {
            case .ok(let success):
                VikunjaDiagnostics.pinResponseAccepted()
                return try mapTask(try success.body.json)
            case .default(let statusCode, let failure):
                let problem = try failure.body.applicationProblemJson
                VikunjaDiagnostics.pinResponseRejected(
                    statusCode: statusCode,
                    problem: problem
                )
                throw Self.serviceError(
                    statusCode: statusCode,
                    problem: problem
                )
            }
        } catch {
            throw Self.publicError(from: error, context: "set-task-pinned")
        }
    }
}

private extension VikunjaService {
    static var noDueDateSentinel: Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = 1
        components.month = 1
        components.day = 1
        return components.date ?? .distantPast
    }

    /// Vikunja 2.4's token-test route authenticates login JWTs but rejects API
    /// tokens. Keep the documented probe, then use the project request below as
    /// the authoritative API-token and project-scope validation.
    func validateAPITokenCompatibility() async throws {
        do {
            let response = try await client.tokenTest()
            switch response {
            case .ok:
                VikunjaDiagnostics.event("context=validate-connection stage=token-test outcome=accepted")
                return
            case .default(let statusCode, _) where statusCode == 401:
                VikunjaDiagnostics.event("context=validate-connection stage=token-test outcome=api-token-compatibility-401")
                return
            case .default(let statusCode, let failure):
                throw Self.serviceError(
                    statusCode: statusCode,
                    problem: try failure.body.applicationProblemJson
                )
            }
        } catch let error as ClientError where error.response?.status.code == 401 {
            // The v2.4 server returns this 401 as application/json even though
            // its OpenAPI document declares application/problem+json, so the
            // generated client throws while decoding the error response.
            let contentType = error.response?.headerFields[.contentType] ?? "none"
            VikunjaDiagnostics.event("context=validate-connection stage=token-test outcome=api-token-compatibility-401 content_type=\(contentType)")
            return
        }
    }

    func fetchProjectsWithoutGate() async throws -> [ProjectSummary] {
        let perPage = pageSize
        var page: Int64 = 1
        var projects: [ProjectSummary] = []
        var seenIDs: Set<Int64> = []

        while page <= Self.maximumPageCount {
            let response = try await client.projectsList(
                query: .init(
                    page: page,
                    perPage: perPage,
                    expand: .permissions,
                    isArchived: false
                )
            )
            let envelope: Components.Schemas.PaginatedProject
            switch response {
            case .ok(let success):
                envelope = try success.body.json
            case .default(let statusCode, let failure):
                throw Self.serviceError(
                    statusCode: statusCode,
                    problem: try failure.body.applicationProblemJson
                )
            }

            let wireProjects = envelope.items ?? []
            for wireProject in wireProjects {
                // Vikunja appends a synthetic, read-only Favorites project when
                // the user has favorite tasks. It is not a creation destination
                // or a real task project, so it must not enter vTask selection.
                if wireProject.id == Self.favoritesPseudoProjectID {
                    continue
                }
                let project = try Self.mapProject(wireProject)
                guard !project.isArchived, seenIDs.insert(project.id).inserted else {
                    continue
                }
                projects.append(project)
            }

            guard Self.hasNextPage(
                currentPage: page,
                totalPages: envelope.totalPages,
                itemCount: wireProjects.count,
                perPage: perPage
            ) else {
                projectsByID = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
                return projects
            }
            page += 1
        }

        throw ServiceError.invalidResponse
    }

    static func mapProject(_ wireProject: Components.Schemas.Project) throws -> ProjectSummary {
        guard let id = wireProject.id, id > 0,
              let title = wireProject.title,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw ServiceError.invalidResponse
        }
        return ProjectSummary(
            id: id,
            title: title,
            identifier: nonEmpty(wireProject.identifier),
            isArchived: wireProject.isArchived ?? false,
            permission: ProjectPermission(apiValue: wireProject.maxPermission)
        )
    }

    func mapTask(
        _ wireTask: Components.Schemas.Task,
        fallbackProjectID: Int64? = nil
    ) throws -> TaskSummary {
        guard let id = wireTask.id, id > 0,
              let title = wireTask.title,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let projectID = wireTask.projectId ?? fallbackProjectID,
              projectID > 0
        else {
            throw ServiceError.invalidResponse
        }
        let project = projectsByID[projectID]
        return TaskSummary(
            id: id,
            title: title,
            projectID: projectID,
            projectTitle: project?.title,
            identifier: Self.nonEmpty(wireTask.identifier),
            dueDate: Self.normalizedDate(wireTask.dueDate),
            priority: Int(clamping: wireTask.priority ?? 0),
            repeatAfter: wireTask.repeatAfter ?? 0,
            repeatMode: Int(clamping: wireTask.repeatMode ?? 0),
            updatedAt: wireTask.updated,
            completedAt: Self.normalizedDate(wireTask.doneAt),
            isDone: wireTask.done ?? false,
            isPinned: wireTask.isFavorite ?? false,
            canWrite: project?.canWrite ?? false
        )
    }

    static func sortedForHUD(_ tasks: [TaskSummary]) -> [TaskSummary] {
        tasks.sorted { left, right in
            if left.isDone != right.isDone {
                return !left.isDone
            }
            if left.isDone {
                switch (left.completedAt, right.completedAt) {
                case let (leftDate?, rightDate?) where leftDate != rightDate:
                    return leftDate > rightDate
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return left.id < right.id
                }
            }
            if left.isPinned != right.isPinned {
                return left.isPinned
            }
            switch (left.dueDate, right.dueDate) {
            case let (leftDate?, rightDate?) where leftDate != rightDate:
                return leftDate < rightDate
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                if left.priority != right.priority {
                    return left.priority > right.priority
                }
                return left.id < right.id
            }
        }
    }

    static func normalizedDate(_ date: Date?) -> Date? {
        guard let date else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar.component(.year, from: date) <= 1 ? nil : date
    }

    static func taskQueueFilter(projectIDs: Set<Int64>) -> String {
        let ids = projectIDs.sorted().map(String.init).joined(separator: ", ")
        return "(done = false || (done = true && done_at >= now-5m)) && project in \(ids)"
    }

    static func validPageSize(_ value: Int64) -> Int64 {
        value > 0 ? min(value, 1_000) : defaultPageSize
    }

    static func hasNextPage(
        currentPage: Int64,
        totalPages: Int64?,
        itemCount: Int,
        perPage: Int64
    ) -> Bool {
        if itemCount == 0 {
            return false
        }
        if let totalPages {
            return currentPage < totalPages
        }
        return itemCount >= Int(clamping: perPage)
    }

    static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    static func serviceError(
        statusCode: Int,
        problem: Components.Schemas.VikunjaErrorModel
    ) -> ServiceError {
        switch statusCode {
        case 400, 422:
            return .validation(message: "Vikunja rejected the request. Check the task details and project selection.")
        case 401:
            return .authenticationRequired
        case 403:
            return .permissionDenied
        case 429:
            return .rateLimited
        default:
            // Keep the RFC 9457 body out of user-visible errors; it may echo task data.
            _ = problem.code
            return .server(statusCode: statusCode, message: "")
        }
    }

    static func publicError(from error: Error, context: String) -> Error {
        VikunjaDiagnostics.failure(error, context: context)
        if let serviceError = error as? ServiceError {
            return serviceError
        }
        if error is CancellationError {
            return error
        }
        if let clientError = error as? ClientError, clientError.response != nil {
            return ServiceError.invalidResponse
        }
        return ServiceError.networkUnavailable
    }

    func beginRead() async {
        if !writeInProgress && waitingWriters.isEmpty {
            activeReaders += 1
            return
        }
        await withCheckedContinuation { continuation in
            waitingReaders.append(continuation)
        }
    }

    func endRead() {
        activeReaders -= 1
        guard activeReaders == 0, !waitingWriters.isEmpty else { return }
        writeInProgress = true
        waitingWriters.removeFirst().resume()
    }

    func beginWrite() async {
        if !writeInProgress && activeReaders == 0 {
            writeInProgress = true
            return
        }
        await withCheckedContinuation { continuation in
            waitingWriters.append(continuation)
        }
    }

    func endWrite() {
        if !waitingWriters.isEmpty {
            waitingWriters.removeFirst().resume()
            return
        }

        writeInProgress = false
        let readers = waitingReaders
        waitingReaders.removeAll(keepingCapacity: true)
        activeReaders += readers.count
        readers.forEach { $0.resume() }
    }
}

enum APIBaseURL {
    static func normalized(from origin: URL) throws -> URL {
        guard var components = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https"
        else {
            if origin.scheme?.lowercased() == "http" {
                throw ServiceError.insecureServerOrigin
            }
            throw ServiceError.invalidServerOrigin
        }
        guard let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else {
            throw ServiceError.invalidServerOrigin
        }

        components.scheme = "https"
        components.host = host.lowercased()
        var path = components.percentEncodedPath
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        if path.isEmpty || path == "/" {
            path = "/api/v2"
        } else if !path.hasSuffix("/api/v2") {
            path += "/api/v2"
        }
        components.percentEncodedPath = path

        guard let normalized = components.url else {
            throw ServiceError.invalidServerOrigin
        }
        return normalized
    }
}
