import Foundation
import OSLog
import Security

enum PersistenceDiagnostics {
    private static let logger = Logger(
        subsystem: "me.jfdoming.TaskHUD",
        category: "Persistence"
    )

    static func failure(_ error: Error, stage: String) {
        logger.error("\(safeMessage(for: error, stage: stage), privacy: .public)")
    }

    static func safeMessage(for error: Error, stage: String) -> String {
        if let credentialError = error as? CredentialStoreError {
            switch credentialError {
            case .invalidToken:
                return "stage=\(stage) error=credential-invalid-token"
            case .invalidStoredValue:
                return "stage=\(stage) error=credential-invalid-stored-value"
            case .keychain(let status):
                return "stage=\(stage) error=keychain os_status=\(status)"
            }
        }

        if let selectionError = error as? ProjectSelectionError {
            let code: String
            switch selectionError {
            case .noProjectsSelected: code = "no-projects-selected"
            case .defaultProjectRequired: code = "default-project-required"
            case .defaultProjectNotSelected: code = "default-project-not-selected"
            case .defaultProjectIsReadOnly: code = "default-project-read-only"
            }
            return "stage=\(stage) error=project-selection code=\(code)"
        }

        return "stage=\(stage) error=other type=\(String(reflecting: type(of: error)))"
    }
}

public protocol CredentialStoring: Sendable {
    func token(for origin: ServerOrigin) async throws -> String?
    func storeToken(_ token: String, for origin: ServerOrigin) async throws
    func removeToken(for origin: ServerOrigin) async throws
}

public enum CredentialStoreError: Error, Equatable, Sendable {
    case invalidToken
    case invalidStoredValue
    case keychain(OSStatus)
}

extension CredentialStoreError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidToken:
            "Enter a Vikunja API token beginning with tk_."
        case .invalidStoredValue:
            "The saved API token could not be read. Replace it in Settings."
        case .keychain:
            "The API token could not be accessed in Keychain."
        }
    }
}
