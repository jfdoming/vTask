import Foundation
import HTTPTypes
import OpenAPIRuntime
import XCTest
@testable import VikunjaKit

final class SecurityAndURLTests: XCTestCase {
    func testBaseURLNormalizationAppendsAPIVersionExactlyOnce() throws {
        XCTAssertEqual(
            try APIBaseURL.normalized(from: XCTUnwrap(URL(string: "https://Tasks.Example.test/"))).absoluteString,
            "https://tasks.example.test/api/v2"
        )
        XCTAssertEqual(
            try APIBaseURL.normalized(from: XCTUnwrap(URL(string: "https://tasks.example.test/api/v2/"))).absoluteString,
            "https://tasks.example.test/api/v2"
        )
        XCTAssertEqual(
            try APIBaseURL.normalized(from: XCTUnwrap(URL(string: "https://tasks.example.test/vikunja"))).absoluteString,
            "https://tasks.example.test/vikunja/api/v2"
        )
    }

    func testBaseURLRejectsInsecureAndAmbiguousOrigins() throws {
        XCTAssertThrowsError(
            try APIBaseURL.normalized(from: XCTUnwrap(URL(string: "http://tasks.example.test")))
        ) { error in
            XCTAssertEqual(error as? ServiceError, .insecureServerOrigin)
        }
        XCTAssertThrowsError(
            try APIBaseURL.normalized(from: XCTUnwrap(URL(string: "https://user@tasks.example.test")))
        ) { error in
            XCTAssertEqual(error as? ServiceError, .invalidServerOrigin)
        }
        XCTAssertThrowsError(
            try APIBaseURL.normalized(from: XCTUnwrap(URL(string: "https://tasks.example.test?target=elsewhere")))
        ) { error in
            XCTAssertEqual(error as? ServiceError, .invalidServerOrigin)
        }
    }

    func testBearerMiddlewareInjectsAuthorizationWithoutChangingOtherRequestData() async throws {
        let capture = RequestCapture()
        let middleware = BearerAuthMiddleware(token: "tk_secret")
        let request = HTTPRequest(
            method: .get,
            scheme: "https",
            authority: "tasks.example.test",
            path: "/api/v2/token/test"
        )

        _ = try await middleware.intercept(
            request,
            body: nil,
            baseURL: XCTUnwrap(URL(string: "https://tasks.example.test/api/v2")),
            operationID: "token-test"
        ) { request, _, _ in
            await capture.record(request)
            return (HTTPResponse(status: .ok), nil)
        }

        let capturedRequest = await capture.request
        let captured = try XCTUnwrap(capturedRequest)
        XCTAssertEqual(captured.headerFields[.authorization], "Bearer tk_secret")
        XCTAssertEqual(captured.path, request.path)
        XCTAssertEqual(captured.method, request.method)
    }

    func testBearerMiddlewareDoesNotSendTokenToPublicInfoOperation() async throws {
        let capture = RequestCapture()
        let middleware = BearerAuthMiddleware(token: "tk_secret")
        let request = HTTPRequest(
            method: .get,
            scheme: "https",
            authority: "tasks.example.test",
            path: "/api/v2/info"
        )

        _ = try await middleware.intercept(
            request,
            body: nil,
            baseURL: XCTUnwrap(URL(string: "https://tasks.example.test/api/v2")),
            operationID: Operations.Info.id
        ) { request, _, _ in
            await capture.record(request)
            return (HTTPResponse(status: .ok), nil)
        }

        let captured = await capture.request
        XCTAssertNil(captured?.headerFields[.authorization])
    }

    func testTokenInputTrimsPasteNewlineButRejectsEmbeddedWhitespace() throws {
        XCTAssertNoThrow(
            try VikunjaService(
                serverOrigin: "https://tasks.example.test",
                token: "  tk_valid\n"
            )
        )
        XCTAssertThrowsError(
            try VikunjaService(
                serverOrigin: "https://tasks.example.test",
                token: "tk_invalid token"
            )
        ) { error in
            XCTAssertEqual(error as? ServiceError, .authenticationRequired)
        }
        XCTAssertThrowsError(
            try VikunjaService(
                serverOrigin: "https://tasks.example.test",
                token: "tk_invalid_🔐"
            )
        ) { error in
            XCTAssertEqual(error as? ServiceError, .authenticationRequired)
        }
    }

    func testVikunjaDateTranscoderAcceptsServerTimestampVariants() throws {
        let transcoder = VikunjaDateTranscoder()
        let values = [
            "2026-07-30T12:00:00Z",
            "2026-07-30T12:00:00.123456Z",
            "2026-07-30T12:00:00.123456789Z",
            "0001-01-01T00:00:00Z",
            "0001-01-01T00:00:00.000Z",
        ]

        let decoded = try values.map(transcoder.decode)

        XCTAssertEqual(decoded.count, values.count)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        XCTAssertEqual(calendar.component(.year, from: decoded[3]), 1)
        XCTAssertEqual(calendar.component(.year, from: decoded[4]), 1)
        XCTAssertThrowsError(try transcoder.decode("not-a-date"))
    }

    func testVikunjaDateTranscoderEncodesCanonicalRFC3339() throws {
        let transcoder = VikunjaDateTranscoder()
        let date = try transcoder.decode("2026-07-30T12:00:00.123456Z")

        let encoded = try transcoder.encode(date)

        XCTAssertEqual(encoded, "2026-07-30T12:00:00Z")
    }

    func testDiagnosticsExposeWireMetadataWithoutSecretsOrPayloads() throws {
        var request = HTTPRequest(
            method: .get,
            scheme: "https",
            authority: "tasks.example.test",
            path: "/api/v2/projects"
        )
        request.headerFields[.authorization] = "Bearer tk_must_not_be_logged"

        var responseFields = HTTPFields()
        responseFields[.contentType] = "application/json"
        let decodingError: Error
        do {
            _ = try JSONDecoder().decode([String: Int].self, from: Data("[1]".utf8))
            XCTFail("Expected the fixture to fail decoding")
            return
        } catch {
            decodingError = error
        }

        let error = ClientError(
            operationID: Operations.ProjectsList.id,
            operationInput: "Sensitive project title",
            request: request,
            response: HTTPResponse(status: .ok, headerFields: responseFields),
            responseBody: HTTPBody("Sensitive response body"),
            causeDescription: "Sensitive cause detail",
            underlyingError: decodingError
        )

        let diagnostic = VikunjaDiagnostics.safeMessage(
            for: error,
            context: "validate-connection"
        )

        XCTAssertTrue(diagnostic.contains("operation=projects-list"))
        XCTAssertTrue(diagnostic.contains("status=200"))
        XCTAssertTrue(diagnostic.contains("content_type=application/json"))
        XCTAssertTrue(diagnostic.contains("decode_kind=type-mismatch"))
        XCTAssertTrue(diagnostic.contains("coding_path=$"))
        XCTAssertFalse(diagnostic.contains("tk_must_not_be_logged"))
        XCTAssertFalse(diagnostic.contains("Sensitive project title"))
        XCTAssertFalse(diagnostic.contains("Sensitive response body"))
        XCTAssertFalse(diagnostic.contains("Sensitive cause detail"))
    }

    func testDiagnosticsClassifyInvalidDateWithoutLoggingItsValue() {
        let sensitiveDate = "2026-07-30T12:00:00.123456Z"
        let decodingError = DecodingError.dataCorrupted(.init(
            codingPath: [],
            debugDescription: "Expected date string to be ISO8601-formatted.",
            underlyingError: nil
        ))
        let error = ClientError(
            operationID: Operations.ProjectsList.id,
            operationInput: "",
            response: HTTPResponse(status: .ok),
            responseBody: HTTPBody(sensitiveDate),
            causeDescription: "",
            underlyingError: decodingError
        )

        let diagnostic = VikunjaDiagnostics.safeMessage(
            for: error,
            context: "validate-connection"
        )

        XCTAssertTrue(diagnostic.contains("corruption_reason=invalid-iso8601-date"))
        XCTAssertFalse(diagnostic.contains(sensitiveDate))
    }

    func testPinDiagnosticsExposeRequestAndSanitizedRejectionMetadataOnly() {
        let sensitiveDetail = "Task Super Secret must have a title"
        let sensitiveValue = "Super Secret"
        let request = VikunjaDiagnostics.pinRequestMessage(isPinned: true)
        let rejection = VikunjaDiagnostics.pinRejectionMessage(
            statusCode: 422,
            problem: .init(
                code: 4010,
                detail: sensitiveDetail,
                errors: [.init(
                    location: "body.title",
                    message: sensitiveDetail,
                    value: try? OpenAPIValueContainer(unvalidatedValue: sensitiveValue)
                )],
                status: 422,
                title: sensitiveDetail
            )
        )

        XCTAssertTrue(request.contains("operation=patch-tasks-read"))
        XCTAssertTrue(request.contains("content_type=application/merge-patch+json;charset=utf-8"))
        XCTAssertTrue(request.contains("body_type=object"))
        XCTAssertTrue(request.contains("patch_fields=is_favorite,subscription"))
        XCTAssertTrue(request.contains("subscription_action=remove"))
        XCTAssertTrue(request.contains("desired_state=true"))
        XCTAssertTrue(rejection.contains("status=422"))
        XCTAssertTrue(rejection.contains("reported_status=422"))
        XCTAssertTrue(rejection.contains("vikunja_code=4010"))
        XCTAssertTrue(rejection.contains("validation_error_count=1"))
        XCTAssertTrue(rejection.contains("validation_fields=title"))
        XCTAssertTrue(rejection.contains("validation_reasons=unclassified"))
        XCTAssertTrue(rejection.contains("validation_value_types=string"))
        XCTAssertFalse(rejection.contains(sensitiveDetail))
        XCTAssertFalse(rejection.contains(sensitiveValue))
    }

    func testPinDiagnosticsClassifyBodyShapeErrorsWithoutLoggingValues() {
        let rejection = VikunjaDiagnostics.pinRejectionMessage(
            statusCode: 422,
            problem: .init(
                errors: [.init(
                    location: "body",
                    message: "expected array",
                    value: try? OpenAPIValueContainer(unvalidatedValue: ["secret": "payload"])
                )],
                status: 422
            )
        )

        XCTAssertTrue(rejection.contains("validation_fields=body"))
        XCTAssertTrue(rejection.contains("validation_reasons=expected-array"))
        XCTAssertTrue(rejection.contains("validation_value_types=object"))
        XCTAssertFalse(rejection.contains("secret"))
        XCTAssertFalse(rejection.contains("payload"))
    }

}

private actor RequestCapture {
    private(set) var request: HTTPRequest?

    func record(_ request: HTTPRequest) {
        self.request = request
    }
}
