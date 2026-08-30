import AppKit
import Foundation
import Observation
import VikunjaKit

enum SetupPhase: Equatable {
    case loading
    case connection
    case projects
    case ready
}

enum HUDContentResizeBehavior: Equatable {
    case immediate
    case animated
}

enum EditableTaskField: Equatable {
    case title
    case project
    case dueDate
}

struct TaskFieldMutation: Equatable {
    let taskID: Int64
    let field: EditableTaskField
}

@MainActor
protocol ApplicationMonitoring: AnyObject {
    var state: ApplicationMonitor.State { get }
    var onChange: ((ApplicationMonitor.State) -> Void)? { get set }
    func start()
    func stop()
    func runningApplications() -> [ApplicationIdentity]
}

extension ApplicationMonitor: ApplicationMonitoring {}

@MainActor
struct ApplicationDisplayItem: Identifiable {
    let identity: ApplicationIdentity?
    let exclusion: ExcludedApplication?
    let id: String
    let displayName: String
    let icon: NSImage

    init(identity: ApplicationIdentity) {
        self.identity = identity
        exclusion = nil
        id = identity.id
        displayName = identity.displayName
        icon = Self.icon(bundlePath: identity.fallbackPath)
    }

    init(exclusion: ExcludedApplication) {
        identity = nil
        self.exclusion = exclusion
        id = exclusion.id
        displayName = exclusion.displayName
        icon = Self.icon(bundlePath: exclusion.fallbackPath)
    }

    private static func icon(bundlePath: String?) -> NSImage {
        guard let bundlePath, !bundlePath.isEmpty else {
            return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
        }
        return NSWorkspace.shared.icon(forFile: bundlePath)
    }
}

@MainActor
@Observable
final class AppModel {
    typealias ServiceFactory = @Sendable (URL, String) throws -> any VikunjaServing

    var setupPhase: SetupPhase = .loading {
        didSet {
            guard setupPhase != oldValue else { return }
            keyInputDidChange?(needsKeyInput)
            contentDidChange?(.immediate)
        }
    }
    var tasks: [TaskSummary] = []
    var availableProjects: [ProjectSummary] = []
    var isRefreshing = false
    private(set) var isRefreshIndicatorVisible = false
    private(set) var hasLoadedTasks = false
    var isConnecting = false
    var mutatingTaskID: Int64?
    private(set) var pinningTaskID: Int64?
    var errorMessage: String? {
        didSet {
            guard errorMessage != oldValue else { return }
            contentDidChange?(.immediate)
        }
    }
    var isCollapsed = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            contentDidChange?(.animated)
        }
    }

    var isQuickEntryPresented = false {
        didSet {
            keyInputDidChange?(needsKeyInput)
            contentDidChange?(.immediate)
        }
    }
    var quickEntryTitle = ""
    var quickEntryProjectID: Int64?
    private(set) var quickEntryFocusRequestID = 0
    var quickEntryHasDeadline = false {
        didSet { contentDidChange?(.immediate) }
    }
    var quickEntryDeadline = Date().addingTimeInterval(60 * 60)

    private(set) var titleEditingTaskID: Int64? {
        didSet {
            keyInputDidChange?(needsKeyInput)
            contentDidChange?(.immediate)
        }
    }
    var taskTitleDraft = ""
    private(set) var taskTitleFocusRequestID = 0
    private(set) var taskFieldMutation: TaskFieldMutation?

    var connectionOriginDraft = "https://vikunja.example.com"
    var connectionTokenDraft = ""
    var selectedProjectDraftIDs: Set<Int64> = []
    var defaultProjectDraftID: Int64?
    var settingsSelectedProjectIDs: Set<Int64> = []
    var settingsDefaultProjectID: Int64?

    private(set) var lastExternalIdentity: ApplicationIdentity?
    private(set) var runningIdentities: [ApplicationIdentity] = []

    var visibilityDidChange: ((Bool) -> Void)?
    var keyInputDidChange: ((Bool) -> Void)?
    var contentDidChange: ((HUDContentResizeBehavior) -> Void)?

    private let credentialStore: any CredentialStoring
    private let preferencesStore: PreferencesStore
    private let applicationMonitor: any ApplicationMonitoring
    private let launchAtLoginService: any LaunchAtLoginServicing
    private let visibilityPolicy: VisibilityPolicy
    private let serviceFactory: ServiceFactory
    private let now: () -> Date

    private var service: (any VikunjaServing)?
    private var pendingService: (any VikunjaServing)?
    private var pendingOrigin: ServerOrigin?
    private var pendingToken: String?
    private var projectsByID: [Int64: ProjectSummary] = [:]
    private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var taskTitleCommitTask: Task<Bool, Never>?
    private var hasStarted = false
    private var lastAppliedVisibility: Bool?

    private var needsKeyInput: Bool {
        isQuickEntryPresented || titleEditingTaskID != nil || setupPhase != .ready
    }

    init(
        credentialStore: any CredentialStoring,
        preferencesStore: PreferencesStore,
        applicationMonitor: any ApplicationMonitoring,
        launchAtLoginService: any LaunchAtLoginServicing,
        visibilityPolicy: VisibilityPolicy = VisibilityPolicy(),
        now: @escaping () -> Date = Date.init,
        serviceFactory: @escaping ServiceFactory = { origin, token in
            try VikunjaService(serverOrigin: origin, token: token)
        }
    ) {
        self.credentialStore = credentialStore
        self.preferencesStore = preferencesStore
        self.applicationMonitor = applicationMonitor
        self.launchAtLoginService = launchAtLoginService
        self.visibilityPolicy = visibilityPolicy
        self.now = now
        self.serviceFactory = serviceFactory
        syncDraftsFromPreferences()
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        applicationMonitor.stop()
    }

    var defaultProject: ProjectSummary? {
        guard let id = preferencesStore.snapshot.defaultProjectID else { return nil }
        return projectsByID[id]
    }

    var quickEntryProject: ProjectSummary? {
        guard let id = quickEntryProjectID,
              preferencesStore.snapshot.selectedProjectIDs.contains(id),
              let project = projectsByID[id],
              project.canWrite
        else { return nil }
        return project
    }

    var writableQuickEntryProjects: [ProjectSummary] {
        let selectedIDs = preferencesStore.snapshot.selectedProjectIDs
        return availableProjects.filter { selectedIDs.contains($0.id) && $0.canWrite }
    }

    var pinnedTasks: [TaskSummary] {
        openTasks.filter(\.isPinned)
    }

    var openTasks: [TaskSummary] {
        tasks.filter { !$0.isDone }
    }

    var recentlyCompletedTasks: [TaskSummary] {
        tasks.filter(\.isDone)
    }

    var canSubmitQuickEntry: Bool {
        let title = quickEntryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty
            && title.count <= 1_000
            && quickEntryProject != nil
            && mutatingTaskID == nil
    }

    var writableSelectedProjectDrafts: [ProjectSummary] {
        availableProjects.filter { selectedProjectDraftIDs.contains($0.id) && $0.canWrite }
    }

    var isProjectSelectionValid: Bool {
        guard !selectedProjectDraftIDs.isEmpty,
              let defaultProjectDraftID,
              selectedProjectDraftIDs.contains(defaultProjectDraftID)
        else { return false }
        return projectsByID[defaultProjectDraftID]?.canWrite == true
    }

    var canCancelProjectSelection: Bool {
        service != nil
    }

    var writableSettingsProjects: [ProjectSummary] {
        availableProjects.filter { settingsSelectedProjectIDs.contains($0.id) && $0.canWrite }
    }

    var isSettingsProjectSelectionValid: Bool {
        guard !settingsSelectedProjectIDs.isEmpty,
              let settingsDefaultProjectID,
              settingsSelectedProjectIDs.contains(settingsDefaultProjectID)
        else { return false }
        return projectsByID[settingsDefaultProjectID]?.canWrite == true
    }

    var autoHideGames: Bool {
        preferencesStore.snapshot.autoHideGames
    }

    var interfaceAnimationsEnabled: Bool {
        preferencesStore.snapshot.interfaceAnimationsEnabled
    }

    var launchAtLogin: Bool {
        launchAtLoginService.status == .enabled
    }

    var launchAtLoginStatusMessage: String? {
        switch launchAtLoginService.status {
        case .requiresApproval:
            "Allow vTask under System Settings > General > Login Items to finish enabling launch at login."
        case .unavailable:
            "Launch at login is unavailable for this copy of vTask."
        case .disabled, .enabled:
            nil
        }
    }

    var isHUDManuallyVisible: Bool {
        preferencesStore.snapshot.isHUDManuallyVisible
    }

    var excludedApplications: [ApplicationDisplayItem] {
        preferencesStore.snapshot.excludedApplications.map(ApplicationDisplayItem.init(exclusion:))
    }

    var runningApplications: [ApplicationDisplayItem] {
        runningIdentities
            .filter { identity in
                !preferencesStore.snapshot.excludedApplications.contains { $0.matches(identity) }
            }
            .map(ApplicationDisplayItem.init(identity:))
    }

    var lastExternalApplication: ApplicationDisplayItem? {
        lastExternalIdentity.map(ApplicationDisplayItem.init(identity:))
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true

        applicationMonitor.onChange = { [weak self] state in
            self?.handleApplicationState(state)
        }
        applicationMonitor.start()
        handleApplicationState(applicationMonitor.state)
        preferencesStore.setLaunchAtLogin(launchAtLoginService.status == .enabled)

        let snapshot = preferencesStore.snapshot
        connectionOriginDraft = snapshot.serverOrigin.normalizedString

        guard !snapshot.selectedProjectIDs.isEmpty,
              snapshot.defaultProjectID != nil
        else {
            setupPhase = .connection
            applyVisibility()
            contentDidChange?(.immediate)
            return
        }

        do {
            let origin = snapshot.serverOrigin
            guard let token = try await credentialStore.token(for: origin) else {
                setupPhase = .connection
                applyVisibility()
                contentDidChange?(.immediate)
                return
            }

            let service = try serviceFactory(origin.url, token)
            self.service = service
            _ = try await service.validateConnection()
            try await loadProjects(using: service)

            let writableIDs = Set(availableProjects.filter(\.canWrite).map(\.id))
            guard snapshot.isProjectSelectionValid(writableProjectIDs: writableIDs) else {
                selectedProjectDraftIDs = snapshot.selectedProjectIDs.intersection(Set(projectsByID.keys))
                defaultProjectDraftID = writableIDs.contains(snapshot.defaultProjectID ?? -1)
                    ? snapshot.defaultProjectID
                    : nil
                setupPhase = .projects
                applyVisibility()
                contentDidChange?(.immediate)
                return
            }

            syncDraftsFromPreferences()
            await refresh()
            setupPhase = .ready
            startPolling()
            applyVisibility()
        } catch {
            if case ServiceError.authenticationRequired = error {
                service = nil
                pollingTask?.cancel()
                pollingTask = nil
                setupPhase = .connection
            } else {
                setupPhase = .ready
                startPolling()
            }
            present(error)
            applyVisibility()
            contentDidChange?(.immediate)
        }
    }

    func refresh(showProgress: Bool = false) async {
        guard setupPhase == .ready || setupPhase == .loading,
              let service,
              !isRefreshing,
              titleEditingTaskID == nil,
              mutatingTaskID == nil
        else { return }

        let selectedIDs = preferencesStore.snapshot.selectedProjectIDs
        guard !selectedIDs.isEmpty else { return }

        pruneExpiredCompletedTasks()
        isRefreshing = true
        isRefreshIndicatorVisible = showProgress
        defer {
            isRefreshIndicatorVisible = false
            isRefreshing = false
            contentDidChange?(.immediate)
        }

        do {
            let fetched = try await service.fetchTaskQueue(projectIDs: selectedIDs)
            let currentDate = now()
            tasks = TaskOrdering.sorted(
                fetched.filter {
                    selectedIDs.contains($0.projectID)
                        && Self.shouldDisplay($0, at: currentDate)
                }
            )
            hasLoadedTasks = true
            errorMessage = nil
        } catch {
            if hasLoadedTasks {
                errorMessage = "Couldn’t refresh. Showing the last successful result."
            } else {
                present(error)
            }
        }
    }

    func toggleCompletion(_ task: TaskSummary) async {
        guard task.canWrite,
              titleEditingTaskID == nil,
              mutatingTaskID == nil,
              let service
        else { return }

        mutatingTaskID = task.id
        contentDidChange?(.immediate)

        do {
            var updated = try await service.setTaskCompletion(
                id: task.id,
                isDone: !task.isDone
            )
            if updated.isDone, updated.completedAt == nil {
                updated = updated.withCompletedAt(now())
            }
            tasks.removeAll { $0.id == task.id }
            if preferencesStore.snapshot.selectedProjectIDs.contains(updated.projectID),
               Self.shouldDisplay(updated, at: now()) {
                tasks.append(updated)
            }
            tasks = TaskOrdering.sorted(tasks)
            errorMessage = nil
            mutatingTaskID = nil
            contentDidChange?(.immediate)
            await refresh()
        } catch {
            mutatingTaskID = nil
            present(error)
            contentDidChange?(.immediate)
        }
    }

    func togglePinned(_ task: TaskSummary) async {
        guard !task.isDone,
              task.canWrite,
              titleEditingTaskID == nil,
              mutatingTaskID == nil,
              let service
        else { return }

        mutatingTaskID = task.id
        pinningTaskID = task.id
        contentDidChange?(.immediate)

        do {
            let updated = try await service.setTaskPinned(
                id: task.id,
                isPinned: !task.isPinned
            )
            tasks.removeAll { $0.id == task.id }
            if preferencesStore.snapshot.selectedProjectIDs.contains(updated.projectID),
               Self.shouldDisplay(updated, at: now()) {
                tasks.append(updated)
            }
            tasks = TaskOrdering.sorted(tasks)
            errorMessage = nil
            pinningTaskID = nil
            mutatingTaskID = nil
            contentDidChange?(.immediate)
            await refresh()
        } catch {
            pinningTaskID = nil
            mutatingTaskID = nil
            present(error)
            contentDidChange?(.immediate)
        }
    }

    func presentQuickEntry() {
        guard setupPhase == .ready,
              titleEditingTaskID == nil,
              mutatingTaskID == nil
        else { return }
        setHUDManuallyVisible(true)
        isCollapsed = false
        quickEntryProjectID = preferencesStore.snapshot.defaultProjectID
        quickEntryDeadline = Date().addingTimeInterval(60 * 60)
        isQuickEntryPresented = true
    }

    func requestActiveEditorFocus() {
        if isQuickEntryPresented {
            quickEntryFocusRequestID &+= 1
        } else if titleEditingTaskID != nil {
            taskTitleFocusRequestID &+= 1
        }
    }

    func cancelQuickEntry() {
        isQuickEntryPresented = false
        quickEntryTitle = ""
        quickEntryProjectID = nil
        quickEntryHasDeadline = false
    }

    func presentTaskTitleEditor(_ task: TaskSummary) {
        guard setupPhase == .ready,
              !isCollapsed,
              !isQuickEntryPresented,
              mutatingTaskID == nil,
              let current = tasks.first(where: { $0.id == task.id }),
              !current.isDone,
              current.canWrite
        else { return }

        taskTitleDraft = current.title
        titleEditingTaskID = current.id
        taskTitleFocusRequestID &+= 1
    }

    func cancelTaskTitleEdit() {
        titleEditingTaskID = nil
        taskTitleDraft = ""
    }

    func toggleCollapsed() {
        if isCollapsed {
            isCollapsed = false
        } else {
            if isQuickEntryPresented {
                cancelQuickEntry()
            }
            if titleEditingTaskID != nil {
                cancelTaskTitleEdit()
            }
            isCollapsed = true
        }
    }

    func submitTaskTitleEdit() async {
        _ = await commitTaskTitleEditIfNeeded()
    }

    /// Commits the active title editor once and lets simultaneous focus and
    /// button events await the same write before continuing their interaction.
    @discardableResult
    func commitTaskTitleEditIfNeeded() async -> Bool {
        if let taskTitleCommitTask {
            return await taskTitleCommitTask.value
        }
        guard titleEditingTaskID != nil else { return true }

        let commitTask = Task { @MainActor [weak self] in
            guard let self else { return false }
            return await self.commitTaskTitleEdit()
        }
        taskTitleCommitTask = commitTask
        let committed = await commitTask.value
        taskTitleCommitTask = nil
        return committed
    }

    private func commitTaskTitleEdit() async -> Bool {
        let title = taskTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            errorMessage = "Enter a task title."
            return false
        }
        guard title.count <= 1_000 else {
            errorMessage = "Task titles must be 1,000 characters or fewer."
            return false
        }
        guard let taskID = titleEditingTaskID,
              let original = tasks.first(where: { $0.id == taskID }),
              mutatingTaskID == nil
        else { return false }

        if title == original.title {
            errorMessage = nil
            cancelTaskTitleEdit()
            return true
        }

        if await performTaskUpdate(
            taskID: taskID,
            field: .title,
            update: .title(title)
        ) {
            cancelTaskTitleEdit()
            await refresh()
            return true
        }
        return false
    }

    func updateTaskProject(taskID: Int64, projectID: Int64) async {
        let selectedIDs = preferencesStore.snapshot.selectedProjectIDs
        guard selectedIDs.contains(projectID),
              projectsByID[projectID]?.canWrite == true
        else {
            errorMessage = "Choose a writable project."
            return
        }
        guard let task = tasks.first(where: { $0.id == taskID }),
              task.projectID != projectID
        else { return }

        if await performTaskUpdate(
            taskID: taskID,
            field: .project,
            update: .project(projectID)
        ) {
            await refresh()
        }
    }

    func updateTaskDueDate(taskID: Int64, dueDate: Date?) async {
        guard let task = tasks.first(where: { $0.id == taskID }),
              task.dueDate != dueDate
        else { return }

        if await performTaskUpdate(
            taskID: taskID,
            field: .dueDate,
            update: .dueDate(dueDate)
        ) {
            await refresh()
        }
    }

    func submitQuickEntry() async {
        let title = quickEntryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            errorMessage = "Enter a task title."
            return
        }
        guard title.count <= 1_000 else {
            errorMessage = "Task titles must be 1,000 characters or fewer."
            return
        }
        guard let projectID = quickEntryProject?.id,
              mutatingTaskID == nil,
              let service
        else {
            errorMessage = "Choose a writable project."
            return
        }

        // A negative sentinel cannot collide with Vikunja's positive task IDs.
        mutatingTaskID = -1
        contentDidChange?(.immediate)

        do {
            let created = try await service.createTask(
                NewTask(
                    title: title,
                    dueDate: quickEntryHasDeadline ? quickEntryDeadline : nil
                ),
                inProject: projectID
            )
            if preferencesStore.snapshot.selectedProjectIDs.contains(created.projectID), !created.isDone {
                tasks.removeAll { $0.id == created.id }
                tasks.append(created)
                tasks = TaskOrdering.sorted(tasks)
            }
            mutatingTaskID = nil
            errorMessage = nil
            cancelQuickEntry()
            await refresh()
        } catch {
            mutatingTaskID = nil
            present(error)
            contentDidChange?(.immediate)
        }
    }

    func testConnection(allowStoredToken: Bool = false) async {
        guard !isConnecting else { return }
        isConnecting = true
        errorMessage = nil
        defer {
            isConnecting = false
            contentDidChange?(.immediate)
        }

        do {
            let origin = try ServerOrigin(connectionOriginDraft)
            var token = connectionTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)

            if token.isEmpty,
               allowStoredToken,
               origin == preferencesStore.snapshot.serverOrigin {
                token = try await credentialStore.token(for: origin) ?? ""
            }

            guard token.hasPrefix("tk_") else {
                throw ServiceError.validation(message: "Enter a Vikunja API token beginning with tk_.")
            }

            let candidate = try serviceFactory(origin.url, token)
            _ = try await candidate.validateConnection()
            let projects = try await candidate.fetchProjects()

            pendingOrigin = origin
            pendingToken = token
            pendingService = candidate
            applyProjects(projects)

            let existingSelection: Set<Int64>
            if origin == preferencesStore.snapshot.serverOrigin {
                existingSelection = preferencesStore.snapshot.selectedProjectIDs
            } else {
                existingSelection = []
            }
            selectedProjectDraftIDs = existingSelection.intersection(Set(projectsByID.keys))

            let existingDefault = preferencesStore.snapshot.defaultProjectID
            if let existingDefault,
               selectedProjectDraftIDs.contains(existingDefault),
               projectsByID[existingDefault]?.canWrite == true {
                defaultProjectDraftID = existingDefault
            } else {
                defaultProjectDraftID = availableProjects.first(where: \.canWrite)?.id
                if let defaultProjectDraftID {
                    selectedProjectDraftIDs.insert(defaultProjectDraftID)
                }
            }

            setupPhase = .projects
            connectionTokenDraft = ""
            applyVisibility()
        } catch {
            present(error)
        }
    }

    func setProjectDraft(_ projectID: Int64, selected: Bool) {
        if selected {
            selectedProjectDraftIDs.insert(projectID)
        } else {
            selectedProjectDraftIDs.remove(projectID)
            if defaultProjectDraftID == projectID {
                defaultProjectDraftID = nil
            }
        }
    }

    func saveProjectSelection() async {
        guard isProjectSelectionValid,
              let origin = pendingOrigin,
              let token = pendingToken,
              let pendingService,
              let defaultProjectDraftID
        else {
            errorMessage = "Select at least one project and a writable quick-entry project."
            return
        }

        let previousOrigin = preferencesStore.snapshot.serverOrigin
        var persistenceStage = "keychain-store"

        do {
            try await credentialStore.storeToken(token, for: origin)
            persistenceStage = "preferences-server-origin"
            try preferencesStore.updateServerOrigin(origin.normalizedString)
            persistenceStage = "preferences-project-selection"
            try preferencesStore.updateProjectSelection(
                selectedProjectIDs: selectedProjectDraftIDs,
                defaultProjectID: defaultProjectDraftID,
                writableProjectIDs: Set(availableProjects.filter(\.canWrite).map(\.id))
            )

            if previousOrigin != origin {
                try? await credentialStore.removeToken(for: previousOrigin)
            }

            service = pendingService
            self.pendingService = nil
            pendingOrigin = nil
            pendingToken = nil
            setupPhase = .ready
            syncDraftsFromPreferences()
            if previousOrigin != origin {
                tasks = []
                hasLoadedTasks = false
            } else {
                tasks.removeAll { !selectedProjectDraftIDs.contains($0.projectID) }
            }
            errorMessage = nil
            applyVisibility()
            startPolling()
            await refresh()
        } catch {
            PersistenceDiagnostics.failure(error, stage: persistenceStage)
            presentCredentialOrPreferenceError(error)
        }
    }

    func cancelPendingConnection() {
        pendingService = nil
        pendingOrigin = nil
        pendingToken = nil
        connectionOriginDraft = preferencesStore.snapshot.serverOrigin.normalizedString
        connectionTokenDraft = ""
        setupPhase = service == nil ? .connection : .ready
        syncDraftsFromPreferences()
        applyVisibility()
        contentDidChange?(.immediate)
    }

    func setSettingsProject(_ projectID: Int64, selected: Bool) {
        if selected {
            settingsSelectedProjectIDs.insert(projectID)
        } else {
            settingsSelectedProjectIDs.remove(projectID)
            if settingsDefaultProjectID == projectID {
                settingsDefaultProjectID = nil
            }
        }
    }

    func saveSettingsProjectSelection() async {
        guard isSettingsProjectSelectionValid,
              let settingsDefaultProjectID
        else {
            errorMessage = "Select at least one project and a writable quick-entry project."
            return
        }

        do {
            try preferencesStore.updateProjectSelection(
                selectedProjectIDs: settingsSelectedProjectIDs,
                defaultProjectID: settingsDefaultProjectID,
                writableProjectIDs: Set(availableProjects.filter(\.canWrite).map(\.id))
            )
            syncDraftsFromPreferences()
            tasks.removeAll { !settingsSelectedProjectIDs.contains($0.projectID) }
            tasks = TaskOrdering.sorted(tasks)
            errorMessage = nil
            contentDidChange?(.immediate)
            await refresh()
        } catch {
            presentCredentialOrPreferenceError(error)
        }
    }

    func setHUDManuallyVisible(_ visible: Bool) {
        preferencesStore.setHUDManuallyVisible(visible)
        applyVisibility()
    }

    func setAutoHideGames(_ enabled: Bool) {
        preferencesStore.setAutoHideGames(enabled)
        applyVisibility()
    }

    func setInterfaceAnimationsEnabled(_ enabled: Bool) {
        preferencesStore.setInterfaceAnimationsEnabled(enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLoginService.setEnabled(enabled)
            let status = launchAtLoginService.status
            preferencesStore.setLaunchAtLogin(status == .enabled)
            switch status {
            case .enabled where enabled, .disabled where !enabled:
                errorMessage = nil
            case .requiresApproval:
                errorMessage = "Allow vTask under System Settings > General > Login Items to finish enabling launch at login."
            case .unavailable:
                errorMessage = "Launch at login is unavailable for this copy of vTask."
            default:
                errorMessage = "macOS did not apply the requested login-item setting. Check System Settings > General > Login Items."
            }
        } catch {
            preferencesStore.setLaunchAtLogin(launchAtLoginService.status == .enabled)
            errorMessage = "macOS did not allow the login-item setting to change. Check System Settings > General > Login Items."
        }
    }

    func excludeApplication(_ item: ApplicationDisplayItem) {
        guard let identity = item.identity else { return }
        do {
            try preferencesStore.excludeApplication(identity)
            applyVisibility()
        } catch {
            present(error)
        }
    }

    func removeExcludedApplication(_ item: ApplicationDisplayItem) {
        guard let exclusion = item.exclusion else { return }
        preferencesStore.removeExcludedApplication(id: exclusion.id)
        applyVisibility()
    }

    private func performTaskUpdate(
        taskID: Int64,
        field: EditableTaskField,
        update: TaskUpdate
    ) async -> Bool {
        guard let task = tasks.first(where: { $0.id == taskID }),
              !task.isDone,
              task.canWrite,
              mutatingTaskID == nil,
              let service
        else { return false }

        mutatingTaskID = taskID
        taskFieldMutation = TaskFieldMutation(taskID: taskID, field: field)
        contentDidChange?(.immediate)

        do {
            let updated = try await service.updateTask(id: taskID, with: update)
            tasks.removeAll { $0.id == taskID }
            if preferencesStore.snapshot.selectedProjectIDs.contains(updated.projectID),
               Self.shouldDisplay(updated, at: now()) {
                tasks.append(updated)
            }
            tasks = TaskOrdering.sorted(tasks)
            taskFieldMutation = nil
            mutatingTaskID = nil
            errorMessage = nil
            contentDidChange?(.immediate)
            return true
        } catch {
            taskFieldMutation = nil
            mutatingTaskID = nil
            present(error)
            contentDidChange?(.immediate)
            return false
        }
    }

    private func loadProjects(using service: any VikunjaServing) async throws {
        applyProjects(try await service.fetchProjects())
    }

    private func applyProjects(_ projects: [ProjectSummary]) {
        availableProjects = projects
            .filter { !$0.isArchived }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        projectsByID = Dictionary(uniqueKeysWithValues: availableProjects.map { ($0.id, $0) })
        contentDidChange?(.immediate)
    }

    private func syncDraftsFromPreferences() {
        let snapshot = preferencesStore.snapshot
        connectionOriginDraft = snapshot.serverOrigin.normalizedString
        settingsSelectedProjectIDs = snapshot.selectedProjectIDs
        settingsDefaultProjectID = snapshot.defaultProjectID
        selectedProjectDraftIDs = snapshot.selectedProjectIDs
        defaultProjectDraftID = snapshot.defaultProjectID
    }

    private func handleApplicationState(_ state: ApplicationMonitor.State) {
        if let foreground = state.foregroundApplication {
            lastExternalIdentity = foreground
        }
        runningIdentities = applicationMonitor.runningApplications()
        applyVisibility(state: state)
    }

    private func applyVisibility(state: ApplicationMonitor.State? = nil) {
        let state = state ?? applicationMonitor.state
        let input = VisibilityPolicy.Input(
            // The policy still applies game and explicit-app suppression during
            // onboarding; switching to any allowed app reveals the setup UI.
            isConfigured: setupPhase == .ready,
            isHUDManuallyVisible: preferencesStore.snapshot.isHUDManuallyVisible,
            isSessionActive: state.isSessionActive,
            areScreensAwake: state.areScreensAwake,
            foregroundApplication: state.foregroundApplication,
            autoHideGames: preferencesStore.snapshot.autoHideGames,
            excludedApplications: preferencesStore.snapshot.excludedApplications
        )
        let isVisible = visibilityPolicy.decision(for: input).isVisible
        let previousVisibility = lastAppliedVisibility
        guard previousVisibility != isVisible else { return }

        lastAppliedVisibility = isVisible
        visibilityDidChange?(isVisible)

        if previousVisibility == false, isVisible, setupPhase == .ready {
            Task { [weak self] in
                await self?.refresh()
            }
        }
    }

    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    private func pruneExpiredCompletedTasks() {
        let currentDate = now()
        tasks.removeAll { task in
            task.isDone && !Self.shouldDisplay(task, at: currentDate)
        }
    }

    private static func shouldDisplay(_ task: TaskSummary, at date: Date) -> Bool {
        guard task.isDone else { return true }
        guard let completedAt = task.completedAt else { return false }
        let age = date.timeIntervalSince(completedAt)
        return age >= 0 && age < TaskSummary.recentCompletionInterval
    }

    private func present(_ error: Error) {
        if let localized = error as? any LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            errorMessage = description
        } else {
            errorMessage = "vTask could not complete that request."
        }
    }

    private func presentCredentialOrPreferenceError(_ error: Error) {
        if error is ServiceError || error is CredentialStoreError || error is ProjectSelectionError {
            present(error)
        } else {
            errorMessage = "vTask could not securely save these settings."
        }
    }
}

enum TaskOrdering {
    static func sorted(_ tasks: [TaskSummary]) -> [TaskSummary] {
        tasks.sorted { lhs, rhs in
            if lhs.isDone != rhs.isDone {
                return !lhs.isDone
            }
            if lhs.isDone {
                switch (lhs.completedAt, rhs.completedAt) {
                case let (left?, right?) where left != right:
                    return left > right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.id < rhs.id
                }
            }
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned
            }
            switch (lhs.dueDate, rhs.dueDate) {
            case let (left?, right?) where left != right:
                return left < right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                if lhs.priority != rhs.priority {
                    return lhs.priority > rhs.priority
                }
                return lhs.id < rhs.id
            }
        }
    }
}

private extension TaskSummary {
    func withCompletedAt(_ completedAt: Date) -> TaskSummary {
        TaskSummary(
            id: id,
            title: title,
            projectID: projectID,
            projectTitle: projectTitle,
            identifier: identifier,
            dueDate: dueDate,
            priority: priority,
            repeatAfter: repeatAfter,
            repeatMode: repeatMode,
            updatedAt: updatedAt,
            completedAt: completedAt,
            isDone: isDone,
            isPinned: isPinned,
            canWrite: canWrite
        )
    }
}
