import AppKit
import Foundation

@MainActor
protocol PanelFrameStoring {
    func restoreFrame() -> NSRect?
    func saveFrame(_ frame: NSRect)
}

@MainActor
struct UserDefaultsPanelFrameStore: PanelFrameStoring {
    private let defaults: UserDefaults
    private let key: String

    init(
        defaults: UserDefaults = .standard,
        key: String = "hud.panel.frame"
    ) {
        self.defaults = defaults
        self.key = key
    }

    func restoreFrame() -> NSRect? {
        guard let value = defaults.string(forKey: key), !value.isEmpty else {
            return nil
        }

        let frame = NSRectFromString(value)
        guard frame.width > 0, frame.height > 0 else {
            return nil
        }

        return frame
    }

    func saveFrame(_ frame: NSRect) {
        defaults.set(NSStringFromRect(frame), forKey: key)
    }
}
