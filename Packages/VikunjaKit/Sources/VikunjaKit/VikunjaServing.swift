import Foundation

/// The stable service boundary consumed by the application and its test fakes.
public protocol VikunjaServing: Sendable {
    func validateConnection() async throws -> InstanceInfo
    func fetchProjects() async throws -> [ProjectSummary]
    func fetchTaskQueue(projectIDs: Set<Int64>) async throws -> [TaskSummary]
    func createTask(_ task: NewTask, inProject projectID: Int64) async throws -> TaskSummary
    func updateTask(id: Int64, with update: TaskUpdate) async throws -> TaskSummary
    func setTaskCompletion(id: Int64, isDone: Bool) async throws -> TaskSummary
    func setTaskPinned(id: Int64, isPinned: Bool) async throws -> TaskSummary
}

/// Actionable errors which intentionally omit credentials and response payloads.
public enum ServiceError: Error, Equatable, Sendable {
    case invalidServerOrigin
    case insecureServerOrigin
    case missingToken
    case authenticationRequired
    case permissionDenied
    case validation(message: String)
    case rateLimited
    case server(statusCode: Int, message: String)
    case invalidResponse
    case networkUnavailable
}

extension ServiceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidServerOrigin:
            "Enter a valid Vikunja server address."
        case .insecureServerOrigin:
            "The Vikunja server must use HTTPS."
        case .missingToken:
            "Enter a Vikunja API token."
        case .authenticationRequired:
            "The API token is invalid or has expired."
        case .permissionDenied:
            "The API token does not have permission for this action."
        case .validation(let message):
            message
        case .rateLimited:
            "Vikunja is receiving too many requests. Try again shortly."
        case .server(let statusCode, let message):
            message.isEmpty ? "Vikunja returned an error (HTTP \(statusCode))." : message
        case .invalidResponse:
            "Vikunja returned a response vTask could not understand."
        case .networkUnavailable:
            "vTask could not reach the Vikunja server."
        }
    }
}
