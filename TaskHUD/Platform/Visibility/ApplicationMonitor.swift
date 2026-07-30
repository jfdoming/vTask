import AppKit
import Foundation

@MainActor
public final class ApplicationMonitor: NSObject {
    public struct State: Equatable, Sendable {
        public var foregroundApplication: ApplicationIdentity?
        public var isSessionActive: Bool
        public var areScreensAwake: Bool

        public init(
            foregroundApplication: ApplicationIdentity?,
            isSessionActive: Bool,
            areScreensAwake: Bool
        ) {
            self.foregroundApplication = foregroundApplication
            self.isSessionActive = isSessionActive
            self.areScreensAwake = areScreensAwake
        }
    }

    public private(set) var state: State
    public var onChange: ((State) -> Void)?

    private let workspace: NSWorkspace
    private let ownProcessIdentifier: pid_t
    private let ownBundleIdentifier: String?
    private var isStarted = false

    public init(
        workspace: NSWorkspace = .shared,
        ownProcessIdentifier: pid_t = ProcessInfo.processInfo.processIdentifier,
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.workspace = workspace
        self.ownProcessIdentifier = ownProcessIdentifier
        self.ownBundleIdentifier = ownBundleIdentifier

        let frontmost = workspace.frontmostApplication
        let frontmostIsOwnApplication = frontmost.map {
            $0.processIdentifier == ownProcessIdentifier
                || (ownBundleIdentifier != nil && $0.bundleIdentifier == ownBundleIdentifier)
        } ?? false
        if let frontmost, !frontmostIsOwnApplication {
            state = State(
                foregroundApplication: ApplicationIdentity(runningApplication: frontmost),
                isSessionActive: true,
                areScreensAwake: true
            )
        } else {
            state = State(
                foregroundApplication: nil,
                isSessionActive: true,
                areScreensAwake: true
            )
        }
        super.init()
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        let center = workspace.notificationCenter
        center.addObserver(
            self,
            selector: #selector(applicationDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(sessionDidResignActive(_:)),
            name: NSWorkspace.sessionDidResignActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(sessionDidBecomeActive(_:)),
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(screensDidSleep(_:)),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(screensDidWake(_:)),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )

        updateForegroundApplication(workspace.frontmostApplication)
    }

    public func stop() {
        guard isStarted else { return }
        workspace.notificationCenter.removeObserver(self)
        isStarted = false
    }

    public func runningApplications() -> [ApplicationIdentity] {
        workspace.runningApplications
            .filter {
                $0.activationPolicy == .regular
                    && !isOwnApplication($0)
                    && ($0.bundleIdentifier != nil || $0.bundleURL != nil || $0.executableURL != nil)
            }
            .map(ApplicationIdentity.init(runningApplication:))
            .sorted {
                $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
    }

    @objc private func applicationDidActivate(_ notification: Notification) {
        let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
            as? NSRunningApplication
        updateForegroundApplication(application ?? workspace.frontmostApplication)
    }

    @objc private func sessionDidResignActive(_: Notification) {
        updateState { $0.isSessionActive = false }
    }

    @objc private func sessionDidBecomeActive(_: Notification) {
        updateState { $0.isSessionActive = true }
        updateForegroundApplication(workspace.frontmostApplication)
    }

    @objc private func screensDidSleep(_: Notification) {
        updateState { $0.areScreensAwake = false }
    }

    @objc private func screensDidWake(_: Notification) {
        updateState { $0.areScreensAwake = true }
        updateForegroundApplication(workspace.frontmostApplication)
    }

    private func updateForegroundApplication(_ application: NSRunningApplication?) {
        guard let application else { return }
        let identity = ApplicationIdentity(runningApplication: application)
        guard !Self.isOwnApplication(
            identity,
            ownProcessIdentifier: ownProcessIdentifier,
            ownBundleIdentifier: ownBundleIdentifier
        ) else {
            // Retain the last external foreground application while TaskHUD itself
            // has key focus in Settings or quick entry.
            return
        }
        updateState {
            $0.foregroundApplication = identity
        }
    }

    private func isOwnApplication(_ application: NSRunningApplication) -> Bool {
        if application.processIdentifier == ownProcessIdentifier {
            return true
        }
        guard let ownBundleIdentifier else { return false }
        return application.bundleIdentifier == ownBundleIdentifier
    }

    nonisolated static func isOwnApplication(
        _ application: ApplicationIdentity,
        ownProcessIdentifier: pid_t,
        ownBundleIdentifier: String?
    ) -> Bool {
        if application.processIdentifier == ownProcessIdentifier {
            return true
        }
        guard let ownBundleIdentifier else { return false }
        return application.bundleIdentifier == ownBundleIdentifier
    }

    private func updateState(_ update: (inout State) -> Void) {
        var updated = state
        update(&updated)
        guard updated != state else { return }
        state = updated
        onChange?(updated)
    }
}
