import AppKit
import XCTest
@testable import TaskHUD

@MainActor
final class HUDPanelControllerTests: XCTestCase {
    private let visibleFrame = NSRect(x: 0, y: 0, width: 1_440, height: 900)
    private let panelSize = NSSize(width: 400, height: 300)

    func testSnapsToNearestLeadingTopAnchor() {
        let result = snappedFrame(fromX: 80)

        XCTAssertEqual(result.origin, NSPoint(x: 12, y: 588))
    }

    func testSnapsToNearestCenteredTopAnchor() {
        let result = snappedFrame(fromX: 600)

        XCTAssertEqual(result.origin, NSPoint(x: 520, y: 588))
    }

    func testSnapsToNearestTrailingTopAnchor() {
        let result = snappedFrame(fromX: 1_000)

        XCTAssertEqual(result.origin, NSPoint(x: 1_028, y: 588))
    }

    private func snappedFrame(fromX x: CGFloat) -> NSRect {
        HUDPanelController.snappedToNearestTopAnchor(
            NSRect(origin: NSPoint(x: x, y: 250), size: panelSize),
            in: visibleFrame
        )
    }
}
