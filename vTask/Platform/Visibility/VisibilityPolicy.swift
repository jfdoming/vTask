import Foundation

public struct VisibilityPolicy: Sendable {
    public struct Input: Equatable, Sendable {
        public var isConfigured: Bool
        public var isHUDManuallyVisible: Bool
        public var isSessionActive: Bool
        public var areScreensAwake: Bool
        public var foregroundApplication: ApplicationIdentity?
        public var autoHideGames: Bool
        public var excludedApplications: [ExcludedApplication]

        public init(
            isConfigured: Bool,
            isHUDManuallyVisible: Bool,
            isSessionActive: Bool,
            areScreensAwake: Bool,
            foregroundApplication: ApplicationIdentity?,
            autoHideGames: Bool,
            excludedApplications: [ExcludedApplication]
        ) {
            self.isConfigured = isConfigured
            self.isHUDManuallyVisible = isHUDManuallyVisible
            self.isSessionActive = isSessionActive
            self.areScreensAwake = areScreensAwake
            self.foregroundApplication = foregroundApplication
            self.autoHideGames = autoHideGames
            self.excludedApplications = excludedApplications
        }

        public init(
            isConfigured: Bool,
            preferences: PreferencesSnapshot,
            applicationState: ApplicationMonitor.State
        ) {
            self.init(
                isConfigured: isConfigured,
                isHUDManuallyVisible: preferences.isHUDManuallyVisible,
                isSessionActive: applicationState.isSessionActive,
                areScreensAwake: applicationState.areScreensAwake,
                foregroundApplication: applicationState.foregroundApplication,
                autoHideGames: preferences.autoHideGames,
                excludedApplications: preferences.excludedApplications
            )
        }
    }

    public init() {}

    public func decision(for input: Input) -> VisibilityDecision {
        guard input.isHUDManuallyVisible else {
            return .hidden(.manuallyHidden)
        }
        guard input.isSessionActive else {
            return .hidden(.sessionInactive)
        }
        guard input.areScreensAwake else {
            return .hidden(.screensAsleep)
        }

        if let foregroundApplication = input.foregroundApplication {
            if input.excludedApplications.contains(where: {
                $0.matches(foregroundApplication)
            }) {
                return .hidden(.excludedApplication)
            }
            if input.autoHideGames && foregroundApplication.isDeclaredGame {
                return .hidden(.declaredGame)
            }
        }

        return .visible
    }
}

public enum VisibilityDecision: Equatable, Sendable {
    case visible
    case hidden(VisibilitySuppressionReason)

    public var isVisible: Bool {
        self == .visible
    }
}

public enum VisibilitySuppressionReason: Equatable, Sendable {
    case manuallyHidden
    case sessionInactive
    case screensAsleep
    case excludedApplication
    case declaredGame
}
