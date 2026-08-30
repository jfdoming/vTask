import AppKit
import SwiftUI
import XCTest
@testable import vTask

@MainActor
final class HUDPanelControllerTests: XCTestCase {
    private let visibleFrame = NSRect(x: 0, y: 0, width: 1_440, height: 900)
    private let panelSize = NSSize(width: 400, height: 300)

    func testSnapsToAllEightPerimeterAnchors() {
        let cases: [(NSPoint, HUDPanelAnchor, NSPoint)] = [
            (NSPoint(x: 50, y: 560), .topLeading, NSPoint(x: 12, y: 588)),
            (NSPoint(x: 580, y: 560), .top, NSPoint(x: 520, y: 588)),
            (NSPoint(x: 1_000, y: 560), .topTrailing, NSPoint(x: 1_028, y: 588)),
            (NSPoint(x: 50, y: 280), .leading, NSPoint(x: 12, y: 300)),
            (NSPoint(x: 1_000, y: 280), .trailing, NSPoint(x: 1_028, y: 300)),
            (NSPoint(x: 50, y: 30), .bottomLeading, NSPoint(x: 12, y: 12)),
            (NSPoint(x: 580, y: 30), .bottom, NSPoint(x: 520, y: 12)),
            (NSPoint(x: 1_000, y: 30), .bottomTrailing, NSPoint(x: 1_028, y: 12)),
        ]

        for (origin, expectedAnchor, expectedOrigin) in cases {
            let frame = NSRect(origin: origin, size: panelSize)
            let result = HUDPanelController.snappedToNearestAnchor(frame, in: visibleFrame)

            XCTAssertEqual(nearestAnchor(for: frame), expectedAnchor)
            XCTAssertEqual(result.origin.x, expectedOrigin.x, accuracy: 0.5)
            XCTAssertEqual(result.origin.y, expectedOrigin.y, accuracy: 0.5)
        }
    }

    func testResizePreservesAllEightPerimeterAnchors() {
        let cases: [(HUDPanelAnchor, NSPoint, NSPoint)] = [
            (.topLeading, NSPoint(x: 12, y: 588), NSPoint(x: 12, y: 768)),
            (.top, NSPoint(x: 520, y: 588), NSPoint(x: 590, y: 768)),
            (.topTrailing, NSPoint(x: 1_028, y: 588), NSPoint(x: 1_168, y: 768)),
            (.leading, NSPoint(x: 12, y: 300), NSPoint(x: 12, y: 390)),
            (.trailing, NSPoint(x: 1_028, y: 300), NSPoint(x: 1_168, y: 390)),
            (.bottomLeading, NSPoint(x: 12, y: 12), NSPoint(x: 12, y: 12)),
            (.bottom, NSPoint(x: 520, y: 12), NSPoint(x: 590, y: 12)),
            (.bottomTrailing, NSPoint(x: 1_028, y: 12), NSPoint(x: 1_168, y: 12)),
        ]

        for (anchor, originalOrigin, expectedOrigin) in cases {
            let original = NSRect(origin: originalOrigin, size: panelSize)
            let result = resizedFrame(original, anchoredAt: anchor)

            XCTAssertEqual(result.origin.x, expectedOrigin.x, accuracy: 0.5)
            XCTAssertEqual(result.origin.y, expectedOrigin.y, accuracy: 0.5)
            XCTAssertEqual(result.size, NSSize(width: 260, height: 120))
        }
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

    func testBottomAnchoredPanelResizesUpwardWhileContentTracksItsTopEdge() {
        let screenFrame = NSScreen.main?.visibleFrame ?? visibleFrame
        let proposedFrame = NSRect(
            x: screenFrame.midX - panelSize.width / 2,
            y: screenFrame.minY + 12,
            width: panelSize.width,
            height: panelSize.height
        )
        let bottomFrame = HUDPanelController.snappedToNearestAnchor(
            proposedFrame,
            in: screenFrame
        )
        let controller = HUDPanelController(
            rootView: Color.clear.frame(width: 400, height: 300),
            frameStore: MemoryPanelFrameStore(restoredFrame: bottomFrame)
        )

        XCTAssertEqual(controller.hostedPanelAnchor, .bottom)

        controller.setRootView(Color.clear.frame(width: 320, height: 40))
        controller.resizeToFitContent(animated: false)

        XCTAssertEqual(controller.frame.minY, bottomFrame.minY, accuracy: 0.5)
        XCTAssertEqual(controller.frame.midX, bottomFrame.midX, accuracy: 0.5)
        XCTAssertEqual(controller.hostedContentTopOffset, 0, accuracy: 0.5)
        XCTAssertEqual(controller.chromeFrame.size, controller.frame.size)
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

    func testHUDIconButtonKeepsItsSizeWhileRotating() {
        let restingSize = iconButtonFittingSize(rotationDegrees: 0)
        let refreshingSize = iconButtonFittingSize(rotationDegrees: 225)

        XCTAssertEqual(restingSize.width, 30, accuracy: 0.5)
        XCTAssertEqual(restingSize.height, 30, accuracy: 0.5)
        XCTAssertEqual(refreshingSize.width, restingSize.width, accuracy: 0.5)
        XCTAssertEqual(refreshingSize.height, restingSize.height, accuracy: 0.5)
    }

    func testShortRefreshEasesToStopWithinItsFirstRevolution() {
        var sequence = RefreshRotationSequence()

        XCTAssertEqual(
            sequence.refreshActivityChanged(isActive: true, animationsAllowed: true),
            .spinLinearly
        )
        XCTAssertEqual(sequence.phase, .approachingEaseBoundary)
        XCTAssertNil(
            sequence.refreshActivityChanged(isActive: false, animationsAllowed: true)
        )
        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: true), .easeToStop)
        XCTAssertEqual(sequence.phase, .finishing)
        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: true), .stop)
        XCTAssertEqual(sequence.phase, .idle)
    }

    func testLongRefreshPassesEaseBoundaryAndWaitsForTheNextRevolution() {
        var sequence = RefreshRotationSequence()

        _ = sequence.refreshActivityChanged(isActive: true, animationsAllowed: true)
        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: true), .spinLinearly)
        XCTAssertEqual(sequence.phase, .passingEaseBoundary)
        _ = sequence.refreshActivityChanged(isActive: false, animationsAllowed: true)
        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: true), .spinLinearly)
        XCTAssertEqual(sequence.phase, .approachingEaseBoundary)
        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: true), .easeToStop)
        XCTAssertEqual(sequence.phase, .finishing)
    }

    func testRefreshRotationResumesLinearSpinningWhenRefreshRestartsWhileFinishing() {
        var sequence = RefreshRotationSequence()

        _ = sequence.refreshActivityChanged(isActive: true, animationsAllowed: true)
        _ = sequence.refreshActivityChanged(isActive: false, animationsAllowed: true)
        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: true), .easeToStop)
        XCTAssertNil(
            sequence.refreshActivityChanged(isActive: true, animationsAllowed: true)
        )

        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: true), .spinLinearly)
        XCTAssertEqual(sequence.phase, .approachingEaseBoundary)
    }

    func testRefreshRotationStopsWithoutFinishingAnimationWhenMotionIsDisabled() {
        var sequence = RefreshRotationSequence()

        XCTAssertNil(
            sequence.refreshActivityChanged(isActive: true, animationsAllowed: false)
        )
        XCTAssertEqual(sequence.phase, .idle)

        XCTAssertEqual(
            sequence.refreshActivityChanged(isActive: true, animationsAllowed: true),
            .spinLinearly
        )
        XCTAssertEqual(sequence.segmentCompleted(animationsAllowed: false), .stop)
        XCTAssertEqual(sequence.phase, .idle)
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

    func testCollapsedWidthUsesHeaderFloorWidestTaskAndExpandedCap() {
        let headerWidth: CGFloat = 260
        let cases: [(taskWidths: [CGFloat], expectedWidth: CGFloat)] = [
            ([180, 220], 260),
            ([280, 340, 300], 340),
            ([320, 480], HUDLayout.expandedWidth),
        ]

        for testCase in cases {
            let fittingSize = collapsedFittingSize(
                headerWidth: headerWidth,
                taskWidths: testCase.taskWidths
            )

            XCTAssertEqual(fittingSize.width, testCase.expectedWidth, accuracy: 0.5)
        }
    }

    private func nearestAnchor(for frame: NSRect) -> HUDPanelAnchor {
        HUDPanelController.nearestAnchor(
            for: frame,
            in: visibleFrame
        )
    }

    private func iconButtonFittingSize(rotationDegrees: Double) -> NSSize {
        let hostingView = NSHostingView(
            rootView: HUDIconButton(
                systemName: "arrow.clockwise",
                help: "Refresh",
                rotationDegrees: rotationDegrees,
                rotationCenterOffset: CGSize(width: 0.05, height: -1.35),
                rotationAnchorOffset: CGSize(width: 0.125, height: -0.125),
                action: {}
            )
        )
        hostingView.layoutSubtreeIfNeeded()
        return hostingView.fittingSize
    }

    private func resizedFrame(
        _ frame: NSRect,
        anchoredAt anchor: HUDPanelAnchor
    ) -> NSRect {
        HUDPanelController.resizedFrame(
            frame,
            to: NSSize(width: 260, height: 120),
            anchoredAt: anchor,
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

    private func collapsedFittingSize(
        headerWidth: CGFloat,
        taskWidths: [CGFloat]
    ) -> NSSize {
        let hostingView = NSHostingView(
            rootView: VStack(spacing: 0) {
                Color.clear.frame(width: headerWidth, height: 40)
                ScrollView(.vertical) {
                    HUDCompactTaskQueueLayout {
                        ForEach(Array(taskWidths.enumerated()), id: \.offset) { _, width in
                            Color.clear.frame(width: width, height: 40)
                        }
                    }
                }
                .frame(height: 80)
            }
            .frame(maxWidth: HUDLayout.expandedWidth)
            .fixedSize(horizontal: true, vertical: true)
        )
        hostingView.layoutSubtreeIfNeeded()
        return hostingView.fittingSize
    }
}

@MainActor
private final class MemoryPanelFrameStore: PanelFrameStoring {
    private let restoredFrame: NSRect?

    init(restoredFrame: NSRect? = nil) {
        self.restoredFrame = restoredFrame
    }

    func restoreFrame() -> NSRect? { restoredFrame }
    func saveFrame(_ frame: NSRect) {}
}
