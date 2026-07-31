import AppKit
import SwiftUI
import XCTest
@testable import TaskHUD

@MainActor
final class HUDPanelControllerTests: XCTestCase {
    private let visibleFrame = NSRect(x: 0, y: 0, width: 1_440, height: 900)
    private let panelSize = NSSize(width: 400, height: 300)

    func testSnapsToNearestLeadingTopAnchor() {
        let result = snappedFrame(fromX: 80)

        XCTAssertEqual(result.origin, NSPoint(x: 12, y: 588))
        XCTAssertEqual(horizontalAnchor(fromX: 80), .leading)
    }

    func testSnapsToNearestCenteredTopAnchor() {
        let result = snappedFrame(fromX: 600)

        XCTAssertEqual(result.origin, NSPoint(x: 520, y: 588))
        XCTAssertEqual(horizontalAnchor(fromX: 600), .center)
    }

    func testSnapsToNearestTrailingTopAnchor() {
        let result = snappedFrame(fromX: 1_000)

        XCTAssertEqual(result.origin, NSPoint(x: 1_028, y: 588))
        XCTAssertEqual(horizontalAnchor(fromX: 1_000), .trailing)
    }

    func testResizePreservesLeadingSnapAnchor() {
        let original = snappedFrame(fromX: 80)

        let result = resizedFrame(original, anchoredAt: .leading)

        XCTAssertEqual(result.minX, original.minX, accuracy: 0.5)
        XCTAssertEqual(result.maxY, original.maxY, accuracy: 0.5)
        XCTAssertEqual(result.width, 260, accuracy: 0.5)
    }

    func testResizePreservesCenteredSnapAnchor() {
        let original = snappedFrame(fromX: 600)

        let result = resizedFrame(original, anchoredAt: .center)

        XCTAssertEqual(result.midX, original.midX, accuracy: 0.5)
        XCTAssertEqual(result.maxY, original.maxY, accuracy: 0.5)
        XCTAssertEqual(result.width, 260, accuracy: 0.5)
    }

    func testResizePreservesTrailingSnapAnchor() {
        let original = snappedFrame(fromX: 1_000)

        let result = resizedFrame(original, anchoredAt: .trailing)

        XCTAssertEqual(result.maxX, original.maxX, accuracy: 0.5)
        XCTAssertEqual(result.maxY, original.maxY, accuracy: 0.5)
        XCTAssertEqual(result.width, 260, accuracy: 0.5)
    }

    func testHostedContentStaysPinnedToTopWhilePanelShrinksAndGrows() {
        let controller = HUDPanelController(
            rootView: Color.clear.frame(width: 400, height: 300),
            frameStore: MemoryPanelFrameStore()
        )
        let initialTopCenter = NSPoint(x: controller.frame.midX, y: controller.frame.maxY)

        controller.setRootView(Color.clear.frame(width: 320, height: 40))

        XCTAssertEqual(controller.hostedContentTopOffset, 0, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHorizontalCenterOffset, 0, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentWidth, 400, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHeight, 300, accuracy: 0.5)
        XCTAssertEqual(controller.hostedViewportWidth, 400, accuracy: 0.5)
        XCTAssertEqual(controller.chromeFrame.size, controller.frame.size)

        controller.resizeToFitContent(animated: false)

        XCTAssertEqual(controller.frame.width, 320, accuracy: 0.5)
        XCTAssertEqual(controller.frame.height, 40, accuracy: 0.5)
        XCTAssertEqual(controller.frame.midX, initialTopCenter.x, accuracy: 0.5)
        XCTAssertEqual(controller.frame.maxY, initialTopCenter.y, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHorizontalCenterOffset, 0, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentWidth, 400, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHeight, 300, accuracy: 0.5)
        XCTAssertEqual(controller.hostedViewportWidth, 320, accuracy: 0.5)
        XCTAssertEqual(controller.chromeFrame.size, controller.frame.size)

        controller.setRootView(Color.clear.frame(width: 400, height: 300))

        XCTAssertEqual(controller.hostedContentTopOffset, 0, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHorizontalCenterOffset, 0, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentWidth, 400, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHeight, 300, accuracy: 0.5)

        controller.resizeToFitContent(animated: false)

        XCTAssertEqual(controller.frame.width, 400, accuracy: 0.5)
        XCTAssertEqual(controller.frame.height, 300, accuracy: 0.5)
        XCTAssertEqual(controller.frame.midX, initialTopCenter.x, accuracy: 0.5)
        XCTAssertEqual(controller.frame.maxY, initialTopCenter.y, accuracy: 0.5)
        XCTAssertEqual(controller.hostedViewportWidth, 400, accuracy: 0.5)
        XCTAssertEqual(controller.chromeFrame.size, controller.frame.size)

        controller.setRootView(Color.clear.frame(width: 440, height: 360))
        controller.resizeToFitContent(animated: false)

        XCTAssertEqual(controller.frame.width, 440, accuracy: 0.5)
        XCTAssertEqual(controller.frame.height, 360, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentWidth, 440, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHeight, 360, accuracy: 0.5)
        XCTAssertEqual(controller.hostedViewportWidth, 440, accuracy: 0.5)

        controller.setRootView(Color.clear.frame(width: 320, height: 40))
        controller.resizeToFitContent(animated: false)

        XCTAssertEqual(controller.frame.width, 320, accuracy: 0.5)
        XCTAssertEqual(controller.frame.height, 40, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentWidth, 440, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentHeight, 360, accuracy: 0.5)
        XCTAssertEqual(controller.hostedViewportWidth, 320, accuracy: 0.5)
    }

    func testHeaderViewportLayoutKeepsIntrinsicSizeIndependentOfViewport() {
        let hostingView = NSHostingView(
            rootView: HUDHeaderViewportLayout(
                viewportWidth: 400,
                horizontalAnchor: .trailing
            ) {
                Color.clear.frame(width: 240, height: 40)
            }
            .fixedSize()
        )
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertEqual(hostingView.fittingSize.width, 240, accuracy: 0.5)
        XCTAssertEqual(hostingView.fittingSize.height, 40, accuracy: 0.5)
    }

    func testHeaderViewportLayoutAlignsContentWithSnappedEdge() {
        let bounds = CGRect(x: 50, y: 0, width: 240, height: 40)

        XCTAssertEqual(
            HUDHeaderViewportLayout.horizontalOrigin(
                in: bounds,
                contentWidth: 400,
                anchor: .leading
            ),
            50,
            accuracy: 0.5
        )
        XCTAssertEqual(
            HUDHeaderViewportLayout.horizontalOrigin(
                in: bounds,
                contentWidth: 400,
                anchor: .center
            ),
            -30,
            accuracy: 0.5
        )
        XCTAssertEqual(
            HUDHeaderViewportLayout.horizontalOrigin(
                in: bounds,
                contentWidth: 400,
                anchor: .trailing
            ),
            -110,
            accuracy: 0.5
        )
    }

    func testQueueCrossfadeLayoutReportsOnlyTheActiveLayerSize() {
        let expandedSize = queueCrossfadeFittingSize(isCollapsed: false)
        let collapsedSize = queueCrossfadeFittingSize(isCollapsed: true)

        XCTAssertEqual(expandedSize.width, 400, accuracy: 0.5)
        XCTAssertEqual(expandedSize.height, 200, accuracy: 0.5)
        XCTAssertEqual(collapsedSize.width, 240, accuracy: 0.5)
        XCTAssertEqual(collapsedSize.height, 40, accuracy: 0.5)
    }

    private func snappedFrame(fromX x: CGFloat) -> NSRect {
        HUDPanelController.snappedToNearestTopAnchor(
            NSRect(origin: NSPoint(x: x, y: 250), size: panelSize),
            in: visibleFrame
        )
    }

    private func horizontalAnchor(fromX x: CGFloat) -> HUDHorizontalAnchor {
        HUDPanelController.nearestHorizontalAnchor(
            for: NSRect(origin: NSPoint(x: x, y: 250), size: panelSize),
            in: visibleFrame
        )
    }

    private func resizedFrame(
        _ frame: NSRect,
        anchoredAt horizontalAnchor: HUDHorizontalAnchor
    ) -> NSRect {
        HUDPanelController.resizedFrame(
            frame,
            to: NSSize(width: 260, height: 120),
            anchoredAt: horizontalAnchor,
            in: visibleFrame
        )
    }

    private func queueCrossfadeFittingSize(isCollapsed: Bool) -> NSSize {
        let hostingView = NSHostingView(
            rootView: HUDQueueCrossfadeLayout(
                isCollapsed: isCollapsed,
                horizontalAnchor: .center
            ) {
                Color.clear.frame(width: 400, height: 200)
                Color.clear.frame(width: 240, height: 40)
            }
            .fixedSize()
        )
        hostingView.layoutSubtreeIfNeeded()
        return hostingView.fittingSize
    }
}

@MainActor
private final class MemoryPanelFrameStore: PanelFrameStoring {
    func restoreFrame() -> NSRect? { nil }
    func saveFrame(_ frame: NSRect) {}
}
