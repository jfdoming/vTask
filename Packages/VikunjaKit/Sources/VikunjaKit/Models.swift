import Foundation
import OpenAPIRuntime

/// Vikunja emits RFC 3339 timestamps both with and without fractional seconds.
/// Swift OpenAPI Runtime's default transcoder accepts only the latter.
struct VikunjaDateTranscoder: DateTranscoder {
    private let standard = ISO8601DateTranscoder()
    private let fractional = ISO8601DateTranscoder(
        options: [.withInternetDateTime, .withFractionalSeconds]
    )

    func encode(_ date: Date) throws -> String {
        try standard.encode(date)
    }

    func decode(_ dateString: String) throws -> Date {
        if let date = try? fractional.decode(dateString) {
            return date
        }
        return try standard.decode(dateString)
    }
}

/// Wire-only replacement for Vikunja's incorrectly generated Subscription
/// schema. The Go enum is integer-backed but marshals as "project" or "task".
/// Feature code does not consume this type; it only keeps project/task decoding
/// compatible with the server's actual JSON.
struct VikunjaSubscription: Codable, Hashable, Sendable {
    var _dollarSchema: String?
    var created: Date?
    var entity: String?
    var entityID: Int64?
    var id: Int64?

    enum CodingKeys: String, CodingKey {
        case _dollarSchema = "$schema"
        case created
        case entity
        case entityID = "entity_id"
        case id
    }
}

/// Public, stable information about a Vikunja instance.
public struct InstanceInfo: Codable, Hashable, Sendable {
    public let version: String
    public let frontendURL: URL?
    public let maxItemsPerPage: Int
    public let supportsConcurrentWrites: Bool

    public init(
        version: String,
        frontendURL: URL?,
        maxItemsPerPage: Int,
        supportsConcurrentWrites: Bool
    ) {
        self.version = version
        self.frontendURL = frontendURL
        self.maxItemsPerPage = maxItemsPerPage
        self.supportsConcurrentWrites = supportsConcurrentWrites
    }
}

/// Vikunja's maximum permission for the authenticated user.
public enum ProjectPermission: Int64, Codable, Hashable, Sendable {
    case unknown = -1
    case read = 0
    case write = 1
    case admin = 2

    public init(apiValue: Int64?) {
        self = apiValue.flatMap(Self.init(rawValue:)) ?? .unknown
    }

    public var canWrite: Bool {
        self == .write || self == .admin
    }
}

/// A project exposed to the vTask UI.
public struct ProjectSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let title: String
    public let identifier: String?
    public let isArchived: Bool
    public let permission: ProjectPermission

    public init(
        id: Int64,
        title: String,
        identifier: String? = nil,
        isArchived: Bool = false,
        permission: ProjectPermission = .unknown
    ) {
        self.id = id
        self.title = title
        self.identifier = identifier
        self.isArchived = isArchived
        self.permission = permission
    }

    public var canWrite: Bool {
        !isArchived && permission.canWrite
    }
}

/// A compact task representation independent from generated OpenAPI types.
public struct TaskSummary: Codable, Hashable, Identifiable, Sendable {
    public static let recentCompletionInterval: TimeInterval = 5 * 60

    public let id: Int64
    public let title: String
    public let projectID: Int64
    public let projectTitle: String?
    public let identifier: String?
    public let dueDate: Date?
    public let priority: Int
    public let repeatAfter: Int64
    public let repeatMode: Int
    public let updatedAt: Date?
    public let completedAt: Date?
    public let isDone: Bool
    public let isPinned: Bool
    public let canWrite: Bool

    public init(
        id: Int64,
        title: String,
        projectID: Int64,
        projectTitle: String? = nil,
        identifier: String? = nil,
        dueDate: Date? = nil,
        priority: Int = 0,
        repeatAfter: Int64 = 0,
        repeatMode: Int = 0,
        updatedAt: Date? = nil,
        completedAt: Date? = nil,
        isDone: Bool = false,
        isPinned: Bool = false,
        canWrite: Bool = false
    ) {
        self.id = id
        self.title = title
        self.projectID = projectID
        self.projectTitle = projectTitle
        self.identifier = identifier
        self.dueDate = dueDate
        self.priority = priority
        self.repeatAfter = repeatAfter
        self.repeatMode = repeatMode
        self.updatedAt = updatedAt
        self.completedAt = completedAt
        self.isDone = isDone
        self.isPinned = isPinned
        self.canWrite = canWrite
    }
}

/// The small task-creation surface supported by vTask.
public struct NewTask: Codable, Hashable, Sendable {
    public let title: String
    public let dueDate: Date?

    public init(title: String, dueDate: Date? = nil) {
        self.title = title
        self.dueDate = dueDate
    }
}

/// The task fields vTask allows an existing task to change.
public enum TaskUpdate: Hashable, Sendable {
    case title(String)
    case project(Int64)
    case dueDate(Date?)
}
