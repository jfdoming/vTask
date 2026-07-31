import Foundation

public struct ServerOrigin: Codable, Hashable, Sendable {
    public static let defaultValue: ServerOrigin = {
        // This literal is part of the product configuration and is validated by the
        // same initializer used for user-entered values.
        try! ServerOrigin("https://vikunja.example.com")
    }()

    public let url: URL

    public init(_ rawValue: String) throws {
        let candidate = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty,
              var components = URLComponents(string: candidate),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty
        else {
            throw ServerOriginError.invalidHTTPSOrigin
        }

        guard components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else {
            throw ServerOriginError.mustBeAnOrigin
        }

        components.scheme = "https"
        components.host = host.lowercased()
        components.path = ""
        if components.port == 443 {
            components.port = nil
        }

        guard let normalizedURL = components.url else {
            throw ServerOriginError.invalidHTTPSOrigin
        }
        url = normalizedURL
    }

    public var normalizedString: String {
        url.absoluteString
    }

    public var apiV2URL: URL {
        url.appending(path: "api", directoryHint: .isDirectory)
            .appending(path: "v2", directoryHint: .isDirectory)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        try self.init(container.decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(normalizedString)
    }
}

public enum ServerOriginError: Error, Equatable, Sendable {
    case invalidHTTPSOrigin
    case mustBeAnOrigin
}

extension ServerOriginError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidHTTPSOrigin:
            "Enter a valid HTTPS server address."
        case .mustBeAnOrigin:
            "Enter only the server origin, without a path, credentials, query, or fragment."
        }
    }
}
