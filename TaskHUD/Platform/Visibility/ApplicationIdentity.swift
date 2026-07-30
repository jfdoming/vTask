import AppKit
import Foundation

public struct ApplicationIdentity: Identifiable, Hashable, Sendable {
    public let processIdentifier: pid_t?
    public let displayName: String
    public let bundleIdentifier: String?
    public let fallbackPath: String?
    public let supportsGameMode: Bool
    public let applicationCategory: String?

    public init(
        processIdentifier: pid_t? = nil,
        displayName: String,
        bundleIdentifier: String?,
        fallbackPath: String?,
        supportsGameMode: Bool,
        applicationCategory: String?
    ) {
        self.processIdentifier = processIdentifier
        self.displayName = displayName
        self.bundleIdentifier = Self.nonempty(bundleIdentifier)
        self.fallbackPath = Self.normalizedPath(fallbackPath)
        self.supportsGameMode = supportsGameMode
        self.applicationCategory = Self.nonempty(applicationCategory)
    }

    public var id: String {
        if let bundleIdentifier {
            return "bundle:\(bundleIdentifier.lowercased())"
        }
        if let fallbackPath {
            return "path:\(fallbackPath)"
        }
        if let processIdentifier {
            return "pid:\(processIdentifier)"
        }
        return "name:\(displayName)"
    }

    public var isDeclaredGame: Bool {
        supportsGameMode || applicationCategory == "public.app-category.games"
    }

    @MainActor
    public init(runningApplication: NSRunningApplication) {
        let bundleURL = runningApplication.bundleURL
        let metadata = bundleURL.flatMap(Bundle.init(url:))?.infoDictionary
        let gameModeValue = metadata?["LSSupportsGameMode"]
        let supportsGameMode = (gameModeValue as? NSNumber)?.boolValue
            ?? (gameModeValue as? Bool)
            ?? false
        let category = metadata?["LSApplicationCategoryType"] as? String
        let fallbackURL = bundleURL ?? runningApplication.executableURL

        self.init(
            processIdentifier: runningApplication.processIdentifier,
            displayName: runningApplication.localizedName
                ?? bundleURL?.deletingPathExtension().lastPathComponent
                ?? "Unknown Application",
            bundleIdentifier: runningApplication.bundleIdentifier,
            fallbackPath: fallbackURL?.path,
            supportsGameMode: supportsGameMode,
            applicationCategory: category
        )
    }

    @MainActor
    public var appIcon: NSImage? {
        guard let fallbackPath else { return nil }
        return NSWorkspace.shared.icon(forFile: fallbackPath)
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty
        else {
            return nil
        }
        return value
    }

    private static func normalizedPath(_ value: String?) -> String? {
        guard let path = nonempty(value) else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }
}

public struct ExcludedApplication: Codable, Identifiable, Hashable, Sendable {
    public let displayName: String
    public let bundleIdentifier: String?
    public let fallbackPath: String?

    public init?(
        displayName: String,
        bundleIdentifier: String?,
        fallbackPath: String?
    ) {
        let normalizedBundleIdentifier = bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPath = fallbackPath.flatMap {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? nil
                : URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }

        guard normalizedBundleIdentifier?.isEmpty == false || normalizedPath != nil else {
            return nil
        }

        self.displayName = displayName
        self.bundleIdentifier = normalizedBundleIdentifier?.isEmpty == false
            ? normalizedBundleIdentifier
            : nil
        self.fallbackPath = normalizedPath
    }

    public init?(application: ApplicationIdentity) {
        self.init(
            displayName: application.displayName,
            bundleIdentifier: application.bundleIdentifier,
            fallbackPath: application.fallbackPath
        )
    }

    public var id: String {
        if let bundleIdentifier {
            return "bundle:\(bundleIdentifier.lowercased())"
        }
        return "path:\(fallbackPath!)"
    }

    public func matches(_ application: ApplicationIdentity) -> Bool {
        if let bundleIdentifier {
            guard let candidate = application.bundleIdentifier else { return false }
            return bundleIdentifier.caseInsensitiveCompare(candidate) == .orderedSame
        }
        return fallbackPath == application.fallbackPath
    }

    private enum CodingKeys: String, CodingKey {
        case displayName
        case bundleIdentifier
        case fallbackPath
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let displayName = try container.decode(String.self, forKey: .displayName)
        let bundleIdentifier = try container.decodeIfPresent(
            String.self,
            forKey: .bundleIdentifier
        )
        let fallbackPath = try container.decodeIfPresent(String.self, forKey: .fallbackPath)

        guard let decoded = Self(
            displayName: displayName,
            bundleIdentifier: bundleIdentifier,
            fallbackPath: fallbackPath
        ) else {
            throw DecodingError.dataCorruptedError(
                forKey: .bundleIdentifier,
                in: container,
                debugDescription: "An excluded application requires a bundle identifier or path."
            )
        }
        self = decoded
    }
}
