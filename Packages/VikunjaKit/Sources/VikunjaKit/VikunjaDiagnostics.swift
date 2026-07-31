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

    static func pinRequest(isPinned: Bool) {
        event(pinRequestMessage(isPinned: isPinned))
    }

    static func pinResponseAccepted() {
        event(
            "context=set-task-pinned stage=response operation=patch-tasks-read "
                + "outcome=accepted status=200 content_type=application/json"
        )
    }

    static func pinResponseRejected(
        statusCode: Int,
        problem: Components.Schemas.VikunjaErrorModel
    ) {
        let message = pinRejectionMessage(statusCode: statusCode, problem: problem)
        logger.error("\(message, privacy: .public)")
    }

    static func pinRequestMessage(isPinned: Bool) -> String {
        "context=set-task-pinned stage=request operation=patch-tasks-read method=PATCH "
            + "content_type=application/merge-patch+json;charset=utf-8 body_type=object "
            + "patch_fields=is_favorite,subscription subscription_action=remove "
            + "desired_state=\(isPinned)"
    }

    static func pinRejectionMessage(
        statusCode: Int,
        problem: Components.Schemas.VikunjaErrorModel
    ) -> String {
        let reportedStatus = problem.status.map(String.init) ?? "none"
        let code = problem.code.map(String.init) ?? "none"
        let errors = problem.errors ?? []
        let fields = Set(errors.map { validationField(for: $0.location) }).sorted()
        let fieldSummary = fields.isEmpty ? "none" : fields.joined(separator: ",")
        let reasons = Set(errors.map { validationReason(for: $0.message) }).sorted()
        let reasonSummary = reasons.isEmpty ? "none" : reasons.joined(separator: ",")
        let valueTypes = Set(errors.map { validationValueType(for: $0.value) }).sorted()
        let valueTypeSummary = valueTypes.isEmpty ? "none" : valueTypes.joined(separator: ",")
        return "context=set-task-pinned stage=response operation=patch-tasks-read "
            + "outcome=rejected status=\(statusCode) reported_status=\(reportedStatus) "
            + "content_type=application/problem+json vikunja_code=\(code) "
            + "validation_error_count=\(errors.count) validation_fields=\(fieldSummary) "
            + "validation_reasons=\(reasonSummary) validation_value_types=\(valueTypeSummary)"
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

    private static func validationField(for location: String?) -> String {
        guard let location = location?.lowercased() else { return "unspecified" }
        if location.contains("is_favorite") || location.contains("isfavorite") {
            return "is-favorite"
        }
        if location.contains("hex_color") || location.contains("hexcolor") {
            return "hex-color"
        }
        if location.contains("repeat_after") || location.contains("repeatafter") {
            return "repeat-after"
        }
        if location.contains("title") {
            return "title"
        }
        if location.contains("body") {
            return "body"
        }
        if location.contains("path") {
            return "path"
        }
        return "other"
    }

    private static func validationReason(for message: String?) -> String {
        guard let message = message?.lowercased() else { return "unspecified" }
        let knownReasons: [(phrase: String, category: String)] = [
            ("expected array", "expected-array"),
            ("expected object", "expected-object"),
            ("expected boolean", "expected-boolean"),
            ("expected string", "expected-string"),
            ("expected integer", "expected-integer"),
            ("expected number", "expected-number"),
            ("unexpected property", "unexpected-property"),
            ("expected required property", "missing-required-property"),
            ("invalid data", "invalid-data"),
        ]
        return knownReasons.first(where: { message.contains($0.phrase) })?.category
            ?? "unclassified"
    }

    private static func validationValueType(
        for value: OpenAPIValueContainer?
    ) -> String {
        guard
            let value,
            let data = try? JSONEncoder().encode(value),
            let first = data.first(where: { ![9, 10, 13, 32].contains($0) })
        else {
            return "none"
        }

        switch first {
        case 91: return "array"
        case 123: return "object"
        case 34: return "string"
        case 116, 102: return "boolean"
        case 110: return "null"
        case 45, 48...57: return "number"
        default: return "unknown"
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
