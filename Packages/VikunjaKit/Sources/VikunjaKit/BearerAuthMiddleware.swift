import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Authentication stays below the hand-written service boundary so generated request
/// and header types never become part of the package's public API.
struct BearerAuthMiddleware: ClientMiddleware {
    private let authorizationValue: String

    init(token: String) {
        authorizationValue = "Bearer \(token)"
    }

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var authenticatedRequest = request
        if operationID != Operations.Info.id {
            authenticatedRequest.headerFields[.authorization] = authorizationValue
        }
        return try await next(authenticatedRequest, body, baseURL)
    }
}
