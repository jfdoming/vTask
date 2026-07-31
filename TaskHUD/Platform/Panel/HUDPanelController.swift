import AppKit
import SwiftUI

/// Owns the HUD window for the process lifetime and bridges SwiftUI into AppKit.
///
/// The application coordinator should retain one instance and use `show()`,
/// `hide()`, and `setAcceptsKeyInput(_:)` in response to visibility policy and
/// quick-entry state changes.
@MainActor
final class HUDPanelController: NSObject, NSWindowDelegate {
    static let defaultContentSize = NSSize(width: 400, height: 300)

    private let panel: HUDPanel
    private let hostingController: NSHostingController<AnyView>
    private let contentController: NSViewController
    private let frameStore: any PanelFrameStoring
    private let animationsAllowed: () -> Bool
    private let screenMargin: CGFloat = 12
    private var minimumHostedContentWidthConstraint: NSLayoutConstraint!
    private var minimumHostedContentHeightConstraint: NSLayoutConstraint!

    var isVisible: Bool {
        panel.isVisible
    }

    var frame: NSRect {
        panel.frame
    }

    var hostedContentTopOffset: CGFloat {
        contentController.view.layoutSubtreeIfNeeded()
        return contentController.view.bounds.maxY - hostingController.view.frame.maxY
    }

    var hostedContentHeight: CGFloat {
        contentController.view.layoutSubtreeIfNeeded()
        return hostingController.view.frame.height
    }

    var hostedContentWidth: CGFloat {
        contentController.view.layoutSubtreeIfNeeded()
        return hostingController.view.frame.width
    }

    var hostedContentHorizontalCenterOffset: CGFloat {
        contentController.view.layoutSubtreeIfNeeded()
        return contentController.view.bounds.midX - hostingController.view.frame.midX
    }

    init<Content: View>(
        rootView: Content,
        frameStore: any PanelFrameStoring = UserDefaultsPanelFrameStore(),
        animationsAllowed: @escaping () -> Bool = { true }
    ) {
        self.frameStore = frameStore
        self.animationsAllowed = animationsAllowed
        hostingController = NSHostingController(rootView: AnyView(rootView))
        contentController = NSViewController()
        contentController.view = NSView()

        let initialFrame = Self.defaultFrame(
            contentSize: Self.defaultContentSize,
            screen: NSScreen.main
        )
        panel = HUDPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        super.init()

        configurePanel()
        restoreOrPlacePanel()
        observeDisplayChanges()
    }

    func setRootView<Content: View>(_ rootView: Content) {
        hostingController.rootView = AnyView(rootView)
    }

    /// Measures SwiftUI and updates the panel viewport to the content's ideal size.
    func resizeToFitContent(animated: Bool = true) {
        hostingController.view.layoutSubtreeIfNeeded()
        let fittingSize = hostingController.view.intrinsicContentSize
        let fittingWidth = max(1, fittingSize.width)
        let fittingHeight = max(1, fittingSize.height)
        minimumHostedContentWidthConstraint.constant = max(
            minimumHostedContentWidthConstraint.constant,
            fittingWidth
        )
        minimumHostedContentHeightConstraint.constant = max(
            minimumHostedContentHeightConstraint.constant,
            fittingHeight
        )
        contentController.view.layoutSubtreeIfNeeded()

        resizeContent(
            to: NSSize(
                width: fittingWidth,
                height: fittingHeight
            ),
            animated: animated
        )
    }

    func show() {
        updatePanelAnimationBehavior()
        clampToVisibleScreens()

        if panel.acceptsKeyInput {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        updatePanelAnimationBehavior()
        panel.orderOut(nil)
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func setAcceptsKeyInput(_ acceptsKeyInput: Bool) {
        panel.acceptsKeyInput = acceptsKeyInput
        updatePanelAnimationBehavior()

        guard panel.isVisible else {
            return
        }

        if acceptsKeyInput {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    /// Updates the window size without changing its top-center anchor.
    func resizeContent(to size: NSSize, animated: Bool = true) {
        let constrainedSize = NSSize(
            width: max(1, size.width),
            height: max(1, size.height)
        )
        var frame = panel.frame
        let topCenter = NSPoint(x: frame.midX, y: frame.maxY)
        frame.size = constrainedSize
        frame.origin = NSPoint(
            x: topCenter.x - constrainedSize.width / 2,
            y: topCenter.y - constrainedSize.height
        )
        frame = Self.clamped(
            frame,
            to: NSScreen.screens,
            margin: screenMargin
        )
        panel.setFrame(frame, display: true, animate: shouldAnimate(animated))
        frameStore.saveFrame(panel.frame)
    }

    func windowDidMove(_ notification: Notification) {
        frameStore.saveFrame(panel.frame)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        clampToVisibleScreens()
        frameStore.saveFrame(panel.frame)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    private func configurePanel() {
        let hostedView = hostingController.view
        hostingController.sizingOptions = [.intrinsicContentSize]
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        hostedView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hostedView.setContentHuggingPriority(.defaultLow, for: .vertical)
        hostedView.setContentCompressionResistancePriority(.required, for: .horizontal)
        hostedView.setContentCompressionResistancePriority(.required, for: .vertical)

        contentController.addChild(hostingController)
        contentController.view.addSubview(hostedView)
        // Keep SwiftUI's layout surface from shrinking with the panel viewport.
        // Otherwise larger content is briefly compressed into the collapsed frame.
        minimumHostedContentWidthConstraint = hostedView.widthAnchor.constraint(
            greaterThanOrEqualToConstant: Self.defaultContentSize.width
        )
        minimumHostedContentHeightConstraint = hostedView.heightAnchor.constraint(
            greaterThanOrEqualToConstant: Self.defaultContentSize.height
        )
        NSLayoutConstraint.activate([
            hostedView.topAnchor.constraint(equalTo: contentController.view.topAnchor),
            hostedView.centerXAnchor.constraint(equalTo: contentController.view.centerXAnchor),
            minimumHostedContentWidthConstraint,
            minimumHostedContentHeightConstraint,
        ])

        panel.contentViewController = contentController
        panel.delegate = self
        panel.level = .floating
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .transient,
        ]
        updatePanelAnimationBehavior()
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.worksWhenModal = false
        panel.moveEndedHandler = { [weak self] in
            self?.snapToNearestTopAnchor(animated: true)
        }
    }

    private func restoreOrPlacePanel() {
        let proposedFrame = frameStore.restoreFrame()
            ?? Self.defaultFrame(
                contentSize: Self.defaultContentSize,
                screen: NSScreen.main
            )
        let clampedFrame = Self.clamped(
            proposedFrame,
            to: NSScreen.screens,
            margin: screenMargin
        )
        let restoredFrame = Self.snappedToNearestTopAnchor(
            clampedFrame,
            on: NSScreen.screens,
            margin: screenMargin
        )
        panel.setFrame(restoredFrame, display: false)
        frameStore.saveFrame(restoredFrame)
    }

    private func observeDisplayChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc
    private func screenParametersDidChange(_ notification: Notification) {
        snapToNearestTopAnchor(animated: false)
    }

    private func snapToNearestTopAnchor(animated: Bool) {
        let snappedFrame = Self.snappedToNearestTopAnchor(
            panel.frame,
            on: NSScreen.screens,
            margin: screenMargin
        )

        guard snappedFrame != panel.frame else {
            frameStore.saveFrame(snappedFrame)
            return
        }

        panel.setFrame(snappedFrame, display: true, animate: shouldAnimate(animated))
        frameStore.saveFrame(snappedFrame)
    }

    private func shouldAnimate(_ requested: Bool) -> Bool {
        requested && animationsAllowed()
    }

    private func updatePanelAnimationBehavior() {
        panel.animationBehavior = animationsAllowed() ? .utilityWindow : .none
    }

    private func clampToVisibleScreens() {
        let clampedFrame = Self.clamped(
            panel.frame,
            to: NSScreen.screens,
            margin: screenMargin
        )

        guard clampedFrame != panel.frame else {
            return
        }

        panel.setFrame(clampedFrame, display: true)
        frameStore.saveFrame(clampedFrame)
    }

    private static func defaultFrame(
        contentSize: NSSize,
        screen: NSScreen?
    ) -> NSRect {
        let visibleFrame = screen?.visibleFrame
            ?? NSRect(origin: .zero, size: contentSize)
        let origin = NSPoint(
            x: visibleFrame.midX - contentSize.width / 2,
            y: visibleFrame.maxY - contentSize.height - 28
        )
        return NSRect(origin: origin, size: contentSize)
    }

    static func clamped(
        _ frame: NSRect,
        to screens: [NSScreen],
        margin: CGFloat = 12
    ) -> NSRect {
        guard !screens.isEmpty else {
            return frame
        }

        let destinationScreen = screens.max { lhs, rhs in
            intersectionArea(frame, lhs.visibleFrame)
                < intersectionArea(frame, rhs.visibleFrame)
        } ?? screens[0]
        let availableFrame = destinationScreen.visibleFrame.insetBy(
            dx: margin,
            dy: margin
        )

        var result = frame
        result.size.width = min(max(1, result.width), max(1, availableFrame.width))
        result.size.height = min(max(1, result.height), max(1, availableFrame.height))
        result.origin.x = min(
            max(result.minX, availableFrame.minX),
            availableFrame.maxX - result.width
        )
        result.origin.y = min(
            max(result.minY, availableFrame.minY),
            availableFrame.maxY - result.height
        )
        return result
    }

    /// Places the panel at the nearest leading, center, or trailing top anchor.
    static func snappedToNearestTopAnchor(
        _ frame: NSRect,
        in visibleFrame: NSRect,
        margin: CGFloat = 12
    ) -> NSRect {
        let availableFrame = visibleFrame.insetBy(dx: margin, dy: margin)
        var result = frame
        result.size.width = min(max(1, result.width), max(1, availableFrame.width))
        result.size.height = min(max(1, result.height), max(1, availableFrame.height))

        let horizontalAnchors = [
            availableFrame.minX,
            availableFrame.midX - result.width / 2,
            availableFrame.maxX - result.width,
        ]
        result.origin.x = horizontalAnchors.min {
            abs($0 - result.minX) < abs($1 - result.minX)
        } ?? result.minX
        result.origin.y = availableFrame.maxY - result.height
        return result
    }

    private static func snappedToNearestTopAnchor(
        _ frame: NSRect,
        on screens: [NSScreen],
        margin: CGFloat
    ) -> NSRect {
        guard !screens.isEmpty else {
            return frame
        }

        let destinationScreen = screens.max { lhs, rhs in
            intersectionArea(frame, lhs.visibleFrame)
                < intersectionArea(frame, rhs.visibleFrame)
        } ?? screens[0]
        return snappedToNearestTopAnchor(
            frame,
            in: destinationScreen.visibleFrame,
            margin: margin
        )
    }

    private static func intersectionArea(_ lhs: NSRect, _ rhs: NSRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull else {
            return 0
        }
        return intersection.width * intersection.height
    }
}
