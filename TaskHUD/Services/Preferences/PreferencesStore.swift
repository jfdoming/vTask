import Foundation
import Observation

@MainActor
@Observable
public final class PreferencesStore {
    public private(set) var snapshot: PreferencesSnapshot

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        key: String = "TaskHUD.preferences.v1"
    ) {
        self.userDefaults = userDefaults
        storageKey = key

        if let data = userDefaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(PreferencesSnapshot.self, from: data)
        {
            snapshot = decoded
        } else {
            snapshot = PreferencesSnapshot()
        }
    }

    @discardableResult
    public func updateServerOrigin(_ rawValue: String) throws -> ServerOrigin {
        let origin = try ServerOrigin(rawValue)
        guard origin != snapshot.serverOrigin else { return origin }

        mutate {
            $0.serverOrigin = origin
            // Project identifiers are scoped to one Vikunja instance and must never
            // carry across a server change.
            $0.selectedProjectIDs = []
            $0.defaultProjectID = nil
        }
        return origin
    }

    public func updateProjectSelection(
        selectedProjectIDs: Set<Int64>,
        defaultProjectID: Int64?,
        writableProjectIDs: Set<Int64>
    ) throws {
        var candidate = snapshot
        candidate.selectedProjectIDs = selectedProjectIDs
        candidate.defaultProjectID = defaultProjectID
        try candidate.validateProjectSelection(writableProjectIDs: writableProjectIDs)
        mutate {
            $0.selectedProjectIDs = selectedProjectIDs
            $0.defaultProjectID = defaultProjectID
        }
    }

    public func setAutoHideGames(_ enabled: Bool) {
        mutate { $0.autoHideGames = enabled }
    }

    public func excludeApplication(_ application: ApplicationIdentity) throws {
        guard let exclusion = ExcludedApplication(application: application) else {
            throw ApplicationExclusionError.missingStableIdentifier
        }
        mutate {
            $0.excludedApplications.removeAll { $0.id == exclusion.id }
            $0.excludedApplications.append(exclusion)
            $0.excludedApplications.sort {
                $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
        }
    }

    public func replaceExcludedApplications(_ applications: [ExcludedApplication]) {
        mutate {
            var seen: Set<String> = []
            $0.excludedApplications = applications.filter { seen.insert($0.id).inserted }
        }
    }

    public func removeExcludedApplication(id: ExcludedApplication.ID) {
        mutate { $0.excludedApplications.removeAll { $0.id == id } }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        mutate { $0.launchAtLogin = enabled }
    }

    public func setInterfaceAnimationsEnabled(_ enabled: Bool) {
        mutate { $0.interfaceAnimationsEnabled = enabled }
    }

    public func setHUDManuallyVisible(_ visible: Bool) {
        mutate { $0.isHUDManuallyVisible = visible }
    }

    public func setPanelFrame(_ frame: PersistedPanelFrame?) {
        mutate { $0.panelFrame = frame?.isUsable == true ? frame : nil }
    }

    private func mutate(_ mutation: (inout PreferencesSnapshot) -> Void) {
        var updated = snapshot
        mutation(&updated)
        guard updated != snapshot else { return }
        snapshot = updated
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        userDefaults.set(data, forKey: storageKey)
    }
}

public enum ApplicationExclusionError: Error, Equatable, Sendable {
    case missingStableIdentifier
}

extension ApplicationExclusionError: LocalizedError {
    public var errorDescription: String? {
        "This application does not expose a stable identifier and cannot be excluded."
    }
}
