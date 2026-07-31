import CoreGraphics
import Foundation

public struct PersistedPanelFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ frame: CGRect) {
        self.init(
            x: Double(frame.origin.x),
            y: Double(frame.origin.y),
            width: Double(frame.size.width),
            height: Double(frame.size.height)
        )
    }

    public var cgRect: CGRect {
        CGRect(
            x: CGFloat(x),
            y: CGFloat(y),
            width: CGFloat(width),
            height: CGFloat(height)
        )
    }

    public var isUsable: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite
            && width > 0 && height > 0
    }
}

public struct PreferencesSnapshot: Codable, Equatable, Sendable {
    public var serverOrigin: ServerOrigin
    public var selectedProjectIDs: Set<Int64>
    public var defaultProjectID: Int64?
    public var autoHideGames: Bool
    public var excludedApplications: [ExcludedApplication]
    public var launchAtLogin: Bool
    public var interfaceAnimationsEnabled: Bool
    public var isHUDManuallyVisible: Bool
    public var panelFrame: PersistedPanelFrame?

    public init(
        serverOrigin: ServerOrigin = .defaultValue,
        selectedProjectIDs: Set<Int64> = [],
        defaultProjectID: Int64? = nil,
        autoHideGames: Bool = true,
        excludedApplications: [ExcludedApplication] = [],
        launchAtLogin: Bool = false,
        interfaceAnimationsEnabled: Bool = true,
        isHUDManuallyVisible: Bool = true,
        panelFrame: PersistedPanelFrame? = nil
    ) {
        self.serverOrigin = serverOrigin
        self.selectedProjectIDs = selectedProjectIDs
        self.defaultProjectID = defaultProjectID
        self.autoHideGames = autoHideGames
        self.excludedApplications = Self.deduplicated(excludedApplications)
        self.launchAtLogin = launchAtLogin
        self.interfaceAnimationsEnabled = interfaceAnimationsEnabled
        self.isHUDManuallyVisible = isHUDManuallyVisible
        self.panelFrame = panelFrame?.isUsable == true ? panelFrame : nil
    }

    public func validateProjectSelection(writableProjectIDs: Set<Int64>) throws {
        guard !selectedProjectIDs.isEmpty else {
            throw ProjectSelectionError.noProjectsSelected
        }
        guard let defaultProjectID else {
            throw ProjectSelectionError.defaultProjectRequired
        }
        guard selectedProjectIDs.contains(defaultProjectID) else {
            throw ProjectSelectionError.defaultProjectNotSelected
        }
        guard writableProjectIDs.contains(defaultProjectID) else {
            throw ProjectSelectionError.defaultProjectIsReadOnly
        }
    }

    public func isProjectSelectionValid(writableProjectIDs: Set<Int64>) -> Bool {
        (try? validateProjectSelection(writableProjectIDs: writableProjectIDs)) != nil
    }

    private enum CodingKeys: String, CodingKey {
        case serverOrigin
        case selectedProjectIDs
        case defaultProjectID
        case autoHideGames
        case excludedApplications
        case launchAtLogin
        case interfaceAnimationsEnabled
        case isHUDManuallyVisible
        case panelFrame
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            serverOrigin: (try? container.decode(ServerOrigin.self, forKey: .serverOrigin))
                ?? .defaultValue,
            selectedProjectIDs: (try? container.decode(Set<Int64>.self, forKey: .selectedProjectIDs))
                ?? [],
            defaultProjectID: try container.decodeIfPresent(Int64.self, forKey: .defaultProjectID),
            autoHideGames: try container.decodeIfPresent(Bool.self, forKey: .autoHideGames) ?? true,
            excludedApplications: (try? container.decode(
                [ExcludedApplication].self,
                forKey: .excludedApplications
            )) ?? [],
            launchAtLogin: try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false,
            interfaceAnimationsEnabled: try container.decodeIfPresent(
                Bool.self,
                forKey: .interfaceAnimationsEnabled
            ) ?? true,
            isHUDManuallyVisible: try container.decodeIfPresent(
                Bool.self,
                forKey: .isHUDManuallyVisible
            ) ?? true,
            panelFrame: try container.decodeIfPresent(PersistedPanelFrame.self, forKey: .panelFrame)
        )
    }

    private static func deduplicated(
        _ applications: [ExcludedApplication]
    ) -> [ExcludedApplication] {
        var seen: Set<String> = []
        return applications.filter { seen.insert($0.id).inserted }
    }
}

public enum ProjectSelectionError: Error, Equatable, Sendable {
    case noProjectsSelected
    case defaultProjectRequired
    case defaultProjectNotSelected
    case defaultProjectIsReadOnly
}

extension ProjectSelectionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noProjectsSelected:
            "Select at least one project."
        case .defaultProjectRequired:
            "Choose a default project for new tasks."
        case .defaultProjectNotSelected:
            "The default project must be included in the selected projects."
        case .defaultProjectIsReadOnly:
            "Choose a writable project as the default."
        }
    }
}
