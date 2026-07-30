import Foundation
import HTTPTypes
import OpenAPIRuntime
import OSLog

/// Temporary, payload-free diagnostics for investigating Vikunja wire compatibility.
/// Never interpolate `ClientError` itself: its description contains request headers
/// and response bodies.
enum VikunjaDiagnostics {
    private static let logger = Logger(
        subsystem: "me.jfdoming.TaskHUD",
        category: "VikunjaAPI"
    )

    static func event(_ message: String) {
        logger.notice("\(message, privacy: .public)")
    }

    static func failure(_ error: Error, context: String) {
        logger.error("\(safeMessage(for: error, context: context), privacy: .public)")
    }

    static func safeMessage(for error: Error, context: String) -> String {
        if let clientError = error as? ClientError {
            let operation = clientError.operationID
            let status = clientError.response.map { String($0.status.code) } ?? "none"
            let contentType = clientError.response?.headerFields[.contentType] ?? "none"
            let underlyingType = String(reflecting: type(of: clientError.underlyingError))
            let decoding = decodingMetadata(clientError.underlyingError)
            return "context=\(context) error=client operation=\(operation) status=\(status) content_type=\(contentType) underlying_type=\(underlyingType)\(decoding)"
        }

        if let serviceError = error as? ServiceError {
            return "context=\(context) error=service code=\(serviceCode(serviceError))"
        }

        return "context=\(context) error=other type=\(String(reflecting: type(of: error)))"
    }

    private static func serviceCode(_ error: ServiceError) -> String {
        switch error {
        case .invalidServerOrigin: "invalid-server-origin"
        case .insecureServerOrigin: "insecure-server-origin"
        case .missingToken: "missing-token"
        case .authenticationRequired: "authentication-required"
        case .permissionDenied: "permission-denied"
        case .validation: "validation"
        case .rateLimited: "rate-limited"
        case .server(let statusCode, _): "server-\(statusCode)"
        case .invalidResponse: "invalid-response"
        case .networkUnavailable: "network-unavailable"
        }
    }

    private static func decodingMetadata(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else { return "" }

        let kind: String
        let expectedType: Any.Type?
        let context: DecodingError.Context
        switch decodingError {
        case .typeMismatch(let type, let errorContext):
            kind = "type-mismatch"
            expectedType = type
            context = errorContext
        case .valueNotFound(let type, let errorContext):
            kind = "value-not-found"
            expectedType = type
            context = errorContext
        case .keyNotFound(let key, let errorContext):
            kind = "key-not-found"
            expectedType = nil
            context = errorContext
            return " decode_kind=\(kind) coding_path=\(codingPath(context.codingPath)) missing_key=\(key.stringValue)"
        case .dataCorrupted(let errorContext):
            kind = "data-corrupted"
            expectedType = nil
            context = errorContext
            return " decode_kind=\(kind) coding_path=\(codingPath(context.codingPath)) corruption_reason=\(corruptionReason(context.debugDescription))"
        @unknown default:
            return " decode_kind=unknown"
        }

        let expected = expectedType.map { String(reflecting: $0) } ?? "none"
        return " decode_kind=\(kind) coding_path=\(codingPath(context.codingPath)) expected_type=\(expected)"
    }

    private static func codingPath(_ path: [any CodingKey]) -> String {
        guard !path.isEmpty else { return "$" }
        return "$." + path.map(\.stringValue).joined(separator: ".")
    }

    private static func corruptionReason(_ description: String) -> String {
        if description == "Expected date string to be ISO8601-formatted." {
            return "invalid-iso8601-date"
        }
        if description.hasPrefix("Additional properties are disabled") {
            return "unexpected-property"
        }
        if description.localizedCaseInsensitiveContains("valid JSON") {
            return "malformed-json"
        }
        return "unclassified"
    }
}
