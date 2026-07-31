import Foundation
import XCTest
@testable import TaskHUD

final class ServerOriginTests: XCTestCase {
    func testNormalizesEquivalentHTTPSOriginsAndBuildsAPIURL() throws {
        let origin = try ServerOrigin("  HTTPS://VIKUNJA.EXAMPLE.COM:443/  ")

        XCTAssertEqual(origin.normalizedString, "https://vikunja.example.com")
        XCTAssertEqual(origin, try ServerOrigin("https://vikunja.example.com"))
        XCTAssertEqual(origin.apiV2URL.absoluteString, "https://vikunja.example.com/api/v2/")
    }

    func testRejectsValuesThatAreNotBareHTTPSOrigins() {
        assertOriginError("http://tasks.example.com", equals: .invalidHTTPSOrigin)
        assertOriginError("https://user@tasks.example.com", equals: .mustBeAnOrigin)
        assertOriginError("https://tasks.example.com/api/v2", equals: .mustBeAnOrigin)
        assertOriginError("https://tasks.example.com?token=secret", equals: .mustBeAnOrigin)
    }

    func testTokenValidationIsPureAndDoesNotExposeInvalidToken() throws {
        XCTAssertEqual(
            try KeychainTokenStore.validatedToken("  tk_abc123\n"),
            "tk_abc123"
        )
        XCTAssertThrowsError(try KeychainTokenStore.validatedToken("abc123")) { error in
            XCTAssertEqual(error as? CredentialStoreError, .invalidToken)
            XCTAssertFalse(error.localizedDescription.contains("abc123"))
        }
    }

    func testPersistenceDiagnosticsExposeOnlySafeKeychainStatus() {
        let diagnostic = PersistenceDiagnostics.safeMessage(
            for: CredentialStoreError.keychain(errSecMissingEntitlement),
            stage: "keychain-store"
        )

        XCTAssertEqual(
            diagnostic,
            "stage=keychain-store error=keychain os_status=\(errSecMissingEntitlement)"
        )
    }

    private func assertOriginError(
        _ value: String,
        equals expected: ServerOriginError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try ServerOrigin(value), file: file, line: line) { error in
            XCTAssertEqual(error as? ServerOriginError, expected, file: file, line: line)
        }
    }
}

final class PreferencesSnapshotTests: XCTestCase {
    func testLegacySnapshotDefaultsInterfaceAnimationsToEnabled() throws {
        let snapshot = try JSONDecoder().decode(
            PreferencesSnapshot.self,
            from: Data("{}".utf8)
        )

        XCTAssertTrue(snapshot.interfaceAnimationsEnabled)
    }

    func testProjectSelectionRequiresSelectedWritableDefault() throws {
        var preferences = PreferencesSnapshot()

        XCTAssertThrowsError(
            try preferences.validateProjectSelection(writableProjectIDs: [10])
        ) { error in
            XCTAssertEqual(error as? ProjectSelectionError, .noProjectsSelected)
        }

        preferences.selectedProjectIDs = [10, 20]
        XCTAssertThrowsError(
            try preferences.validateProjectSelection(writableProjectIDs: [10])
        ) { error in
            XCTAssertEqual(error as? ProjectSelectionError, .defaultProjectRequired)
        }

        preferences.defaultProjectID = 30
        XCTAssertThrowsError(
            try preferences.validateProjectSelection(writableProjectIDs: [10, 30])
        ) { error in
            XCTAssertEqual(error as? ProjectSelectionError, .defaultProjectNotSelected)
        }

        preferences.defaultProjectID = 20
        XCTAssertThrowsError(
            try preferences.validateProjectSelection(writableProjectIDs: [10])
        ) { error in
            XCTAssertEqual(error as? ProjectSelectionError, .defaultProjectIsReadOnly)
        }

        preferences.defaultProjectID = 10
        XCTAssertNoThrow(try preferences.validateProjectSelection(writableProjectIDs: [10]))
    }

    func testUnusablePanelFrameIsNotRetained() {
        let preferences = PreferencesSnapshot(
            panelFrame: PersistedPanelFrame(x: 0, y: 0, width: .infinity, height: 200)
        )

        XCTAssertNil(preferences.panelFrame)
    }
}

@MainActor
final class PreferencesStoreTests: XCTestCase {
    func testDefaultsToConfiguredProductOriginAndPersistsMutations() throws {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.snapshot.serverOrigin, .defaultValue)
        XCTAssertTrue(store.snapshot.autoHideGames)
        XCTAssertTrue(store.snapshot.interfaceAnimationsEnabled)
        XCTAssertTrue(store.snapshot.isHUDManuallyVisible)

        try store.updateProjectSelection(
            selectedProjectIDs: [1, 2],
            defaultProjectID: 2,
            writableProjectIDs: [2]
        )
        store.setAutoHideGames(false)
        store.setInterfaceAnimationsEnabled(false)
        store.setHUDManuallyVisible(false)

        let reloaded = PreferencesStore(userDefaults: defaults)
        XCTAssertEqual(reloaded.snapshot.selectedProjectIDs, [1, 2])
        XCTAssertEqual(reloaded.snapshot.defaultProjectID, 2)
        XCTAssertFalse(reloaded.snapshot.autoHideGames)
        XCTAssertFalse(reloaded.snapshot.interfaceAnimationsEnabled)
        XCTAssertFalse(reloaded.snapshot.isHUDManuallyVisible)
    }

    func testInvalidProjectSelectionIsRejectedWithoutChangingStoredState() throws {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PreferencesStore(userDefaults: defaults)

        XCTAssertThrowsError(
            try store.updateProjectSelection(
                selectedProjectIDs: [1],
                defaultProjectID: 1,
                writableProjectIDs: []
            )
        ) { error in
            XCTAssertEqual(error as? ProjectSelectionError, .defaultProjectIsReadOnly)
        }
        XCTAssertTrue(store.snapshot.selectedProjectIDs.isEmpty)
        XCTAssertNil(store.snapshot.defaultProjectID)
    }

    func testChangingServerClearsInstanceScopedProjectIdentifiers() throws {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PreferencesStore(userDefaults: defaults)
        try store.updateProjectSelection(
            selectedProjectIDs: [42],
            defaultProjectID: 42,
            writableProjectIDs: [42]
        )

        try store.updateServerOrigin("https://other.example.com")

        XCTAssertEqual(store.snapshot.serverOrigin.normalizedString, "https://other.example.com")
        XCTAssertTrue(store.snapshot.selectedProjectIDs.isEmpty)
        XCTAssertNil(store.snapshot.defaultProjectID)
    }

    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "TaskHUD.PlatformServicesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }
}

final class MotionPolicyTests: XCTestCase {
    func testAllowsAnimationsOnlyWhenEnabledWithoutReduceMotion() {
        XCTAssertTrue(MotionPolicy.allowsAnimations(userEnabled: true, reduceMotion: false))
        XCTAssertFalse(MotionPolicy.allowsAnimations(userEnabled: false, reduceMotion: false))
        XCTAssertFalse(MotionPolicy.allowsAnimations(userEnabled: true, reduceMotion: true))
        XCTAssertFalse(MotionPolicy.allowsAnimations(userEnabled: false, reduceMotion: true))
    }
}

final class ApplicationIdentityTests: XCTestCase {
    func testDeclaredGameUsesEitherPublicMetadataSignal() {
        let optedIn = application(supportsGameMode: true)
        let categorized = application(category: "public.app-category.games")
        let ordinary = application()

        XCTAssertTrue(optedIn.isDeclaredGame)
        XCTAssertTrue(categorized.isDeclaredGame)
        XCTAssertFalse(ordinary.isDeclaredGame)
    }

    func testExclusionPrefersBundleIdentifierAndUsesPathOnlyAsFallback() throws {
        let bundleExclusion = try XCTUnwrap(ExcludedApplication(
            displayName: "Game",
            bundleIdentifier: "com.example.Game",
            fallbackPath: "/Applications/Game.app"
        ))
        XCTAssertTrue(bundleExclusion.matches(application(bundleIdentifier: "COM.EXAMPLE.GAME")))
        XCTAssertFalse(bundleExclusion.matches(application(
            bundleIdentifier: "com.example.Other",
            path: "/Applications/Game.app"
        )))

        let pathExclusion = try XCTUnwrap(ExcludedApplication(
            displayName: "Wine Game",
            bundleIdentifier: nil,
            fallbackPath: "/Applications/Wine Game.app/"
        ))
        XCTAssertTrue(pathExclusion.matches(application(
            bundleIdentifier: nil,
            path: "/Applications/Wine Game.app"
        )))
    }

    func testMonitorRecognizesSelfActivationWithoutReplacingExternalContext() {
        let sameProcess = ApplicationIdentity(
            processIdentifier: 100,
            displayName: "TaskHUD",
            bundleIdentifier: nil,
            fallbackPath: nil,
            supportsGameMode: false,
            applicationCategory: nil
        )
        let sameBundle = ApplicationIdentity(
            processIdentifier: 200,
            displayName: "TaskHUD",
            bundleIdentifier: "me.jfdoming.TaskHUD",
            fallbackPath: "/Applications/TaskHUD.app",
            supportsGameMode: false,
            applicationCategory: nil
        )

        XCTAssertTrue(ApplicationMonitor.isOwnApplication(
            sameProcess,
            ownProcessIdentifier: 100,
            ownBundleIdentifier: "me.jfdoming.TaskHUD"
        ))
        XCTAssertTrue(ApplicationMonitor.isOwnApplication(
            sameBundle,
            ownProcessIdentifier: 100,
            ownBundleIdentifier: "me.jfdoming.TaskHUD"
        ))
        XCTAssertFalse(ApplicationMonitor.isOwnApplication(
            application(bundleIdentifier: "com.example.Other"),
            ownProcessIdentifier: 100,
            ownBundleIdentifier: "me.jfdoming.TaskHUD"
        ))
    }

    private func application(
        bundleIdentifier: String? = "com.example.App",
        path: String? = "/Applications/App.app",
        supportsGameMode: Bool = false,
        category: String? = nil
    ) -> ApplicationIdentity {
        ApplicationIdentity(
            displayName: "App",
            bundleIdentifier: bundleIdentifier,
            fallbackPath: path,
            supportsGameMode: supportsGameMode,
            applicationCategory: category
        )
    }
}

final class VisibilityPolicyTests: XCTestCase {
    private let policy = VisibilityPolicy()

    func testManualHideHasPrecedenceOverOtherSuppressionReasons() {
        let result = policy.decision(for: input(
            isConfigured: false,
            isHUDManuallyVisible: false,
            isSessionActive: false,
            areScreensAwake: false,
            application: game()
        ))

        XCTAssertEqual(result, .hidden(.manuallyHidden))
    }

    func testIncompleteConfigurationStillHonorsGlobalGameSuppression() {
        XCTAssertEqual(
            policy.decision(for: input(isConfigured: false, application: game())),
            .hidden(.declaredGame)
        )
        XCTAssertEqual(
            policy.decision(for: input(isConfigured: false, application: nil)),
            .visible
        )
    }

    func testSessionScreenExclusionAndGameSuppressionOrder() throws {
        XCTAssertEqual(
            policy.decision(for: input(isSessionActive: false)),
            .hidden(.sessionInactive)
        )
        XCTAssertEqual(
            policy.decision(for: input(areScreensAwake: false)),
            .hidden(.screensAsleep)
        )

        let app = game()
        let exclusion = try XCTUnwrap(ExcludedApplication(application: app))
        XCTAssertEqual(
            policy.decision(for: input(application: app, exclusions: [exclusion])),
            .hidden(.excludedApplication)
        )
        XCTAssertEqual(
            policy.decision(for: input(application: app)),
            .hidden(.declaredGame)
        )
    }

    func testDisablingAutomaticGameHidingLeavesDeclaredGameVisible() {
        XCTAssertEqual(
            policy.decision(for: input(application: game(), autoHideGames: false)),
            .visible
        )
    }

    private func input(
        isConfigured: Bool = true,
        isHUDManuallyVisible: Bool = true,
        isSessionActive: Bool = true,
        areScreensAwake: Bool = true,
        application: ApplicationIdentity? = nil,
        autoHideGames: Bool = true,
        exclusions: [ExcludedApplication] = []
    ) -> VisibilityPolicy.Input {
        VisibilityPolicy.Input(
            isConfigured: isConfigured,
            isHUDManuallyVisible: isHUDManuallyVisible,
            isSessionActive: isSessionActive,
            areScreensAwake: areScreensAwake,
            foregroundApplication: application,
            autoHideGames: autoHideGames,
            excludedApplications: exclusions
        )
    }

    private func game() -> ApplicationIdentity {
        ApplicationIdentity(
            displayName: "Game",
            bundleIdentifier: "com.example.Game",
            fallbackPath: "/Applications/Game.app",
            supportsGameMode: true,
            applicationCategory: nil
        )
    }
}
