import AppKit
import SwiftUI

enum HUDHorizontalAnchor: CaseIterable, Equatable {
    case leading
    case center
    case trailing
}

private struct HUDHorizontalAnchorEnvironmentKey: EnvironmentKey {
    static let defaultValue = HUDHorizontalAnchor.center
}

private struct HUDViewportWidthEnvironmentKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    var hudHorizontalAnchor: HUDHorizontalAnchor {
        get { self[HUDHorizontalAnchorEnvironmentKey.self] }
        set { self[HUDHorizontalAnchorEnvironmentKey.self] = newValue }
    }

    var hudViewportWidth: CGFloat? {
        get { self[HUDViewportWidthEnvironmentKey.self] }
        set { self[HUDViewportWidthEnvironmentKey.self] = newValue }
    }
}

@MainActor
private final class HUDHostedContentLayout: ObservableObject {
    @Published var horizontalAnchor: HUDHorizontalAnchor = .center
    @Published var viewportWidth: CGFloat

    init(viewportWidth: CGFloat) {
        self.viewportWidth = viewportWidth
    }
}

private struct HUDHostedContent: View {
    @ObservedObject var layout: HUDHostedContentLayout
    let content: AnyView

    var body: some View {
        content
            .environment(\.hudHorizontalAnchor, layout.horizontalAnchor)
            .environment(\.hudViewportWidth, layout.viewportWidth)
            .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: alignment
            )
    }

    private var alignment: Alignment {
        switch layout.horizontalAnchor {
        case .leading:
            .topLeading
        case .center:
            .top
        case .trailing:
            .topTrailing
        }
    }
}

private struct HUDPanelChrome: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.white.opacity(0.14), lineWidth: 1)
            }
    }
}

/// Owns the HUD window for the process lifetime and bridges SwiftUI into AppKit.
///
/// The application coordinator should retain one instance and use `show()`,
/// `hide()`, and `setAcceptsKeyInput(_:)` in response to visibility policy and
/// quick-entry state changes.
@MainActor
final class HUDPanelController: NSObject, NSWindowDelegate {
    static let defaultContentSize = NSSize(width: 400, height: 300)

    private let panel: HUDPanel
    private let chromeHostingController: NSHostingController<HUDPanelChrome>
    private let hostingController: NSHostingController<AnyView>
    private let contentController: NSViewController
    private let frameStore: any PanelFrameStoring
    private let animationsAllowed: () -> Bool
    private let hostedContentLayout: HUDHostedContentLayout
    private let screenMargin: CGFloat = 12
    private var hostedContentLeadingConstraint: NSLayoutConstraint!
    private var hostedContentCenterConstraint: NSLayoutConstraint!
    private var hostedContentTrailingConstraint: NSLayoutConstraint!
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

    var chromeFrame: NSRect {
        contentController.view.layoutSubtreeIfNeeded()
        return chromeHostingController.view.frame
    }

    var hostedViewportWidth: CGFloat {
        hostedContentLayout.viewportWidth
    }

    init<Content: View>(
        rootView: Content,
        frameStore: any PanelFrameStoring = UserDefaultsPanelFrameStore(),
        animationsAllowed: @escaping () -> Bool = { true }
    ) {
        let hostedContentLayout = HUDHostedContentLayout(
            viewportWidth: Self.defaultContentSize.width
        )
        self.frameStore = frameStore
        self.animationsAllowed = animationsAllowed
        self.hostedContentLayout = hostedContentLayout
        chromeHostingController = NSHostingController(rootView: HUDPanelChrome())
        hostingController = NSHostingController(
            rootView: AnyView(
                HUDHostedContent(
                    layout: hostedContentLayout,
                    content: AnyView(rootView)
                )
            )
        )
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
        hostingController.rootView = AnyView(
            HUDHostedContent(
                layout: hostedContentLayout,
                content: AnyView(rootView)
            )
        )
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

    /// Updates the window size while preserving its snapped top anchor.
    func resizeContent(to size: NSSize, animated: Bool = true) {
        let constrainedSize = NSSize(
            width: max(1, size.width),
            height: max(1, size.height)
        )
        let frame = Self.resizedFrame(
            panel.frame,
            to: constrainedSize,
            anchoredAt: hostedContentLayout.horizontalAnchor,
            on: NSScreen.screens,
            margin: screenMargin
        )
        setPanelFrame(frame, animated: shouldAnimate(animated))
        frameStore.saveFrame(frame)
    }

    func windowDidMove(_ notification: Notification) {
        frameStore.saveFrame(panel.frame)
    }

    func windowDidResize(_ notification: Notification) {
        updateHostedContentViewportWidth()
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
        let chromeView = chromeHostingController.view
        let hostedView = hostingController.view
        hostingController.sizingOptions = [.intrinsicContentSize]
        chromeView.translatesAutoresizingMaskIntoConstraints = false
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        hostedView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hostedView.setContentHuggingPriority(.defaultLow, for: .vertical)
        hostedView.setContentCompressionResistancePriority(.required, for: .horizontal)
        hostedView.setContentCompressionResistancePriority(.required, for: .vertical)

        contentController.addChild(chromeHostingController)
        contentController.view.addSubview(chromeView)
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
        hostedContentLeadingConstraint = hostedView.leadingAnchor.constraint(
            equalTo: contentController.view.leadingAnchor
        )
        hostedContentCenterConstraint = hostedView.centerXAnchor.constraint(
            equalTo: contentController.view.centerXAnchor
        )
        hostedContentTrailingConstraint = hostedView.trailingAnchor.constraint(
            equalTo: contentController.view.trailingAnchor
        )
        NSLayoutConstraint.activate([
            chromeView.leadingAnchor.constraint(equalTo: contentController.view.leadingAnchor),
            chromeView.trailingAnchor.constraint(equalTo: contentController.view.trailingAnchor),
            chromeView.topAnchor.constraint(equalTo: contentController.view.topAnchor),
            chromeView.bottomAnchor.constraint(equalTo: contentController.view.bottomAnchor),
            hostedView.topAnchor.constraint(equalTo: contentController.view.topAnchor),
            minimumHostedContentWidthConstraint,
            minimumHostedContentHeightConstraint,
        ])
        updateHostedContentAnchor(.center)

        panel.contentViewController = contentController
        contentController.view.wantsLayer = true
        contentController.view.layer?.cornerRadius = 16
        contentController.view.layer?.cornerCurve = .continuous
        contentController.view.layer?.masksToBounds = true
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
        let placement = Self.snappedPlacement(
            clampedFrame,
            on: NSScreen.screens,
            margin: screenMargin
        )
        updateHostedContentAnchor(placement.horizontalAnchor)
        panel.setFrame(placement.frame, display: false)
        updateHostedContentViewportWidth()
        frameStore.saveFrame(placement.frame)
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
        let placement = Self.snappedPlacement(
            panel.frame,
            on: NSScreen.screens,
            margin: screenMargin
        )
        updateHostedContentAnchor(placement.horizontalAnchor)

        guard placement.frame != panel.frame else {
            frameStore.saveFrame(placement.frame)
            return
        }

        panel.setFrame(placement.frame, display: true, animate: shouldAnimate(animated))
        frameStore.saveFrame(placement.frame)
    }

    private func updateHostedContentAnchor(_ horizontalAnchor: HUDHorizontalAnchor) {
        NSLayoutConstraint.deactivate([
            hostedContentLeadingConstraint,
            hostedContentCenterConstraint,
            hostedContentTrailingConstraint,
        ])
        switch horizontalAnchor {
        case .leading:
            hostedContentLeadingConstraint.isActive = true
        case .center:
            hostedContentCenterConstraint.isActive = true
        case .trailing:
            hostedContentTrailingConstraint.isActive = true
        }
        hostedContentLayout.horizontalAnchor = horizontalAnchor
    }

    private func shouldAnimate(_ requested: Bool) -> Bool {
        requested && animationsAllowed()
    }

    private func setPanelFrame(_ frame: NSRect, animated: Bool) {
        guard animated else {
            panel.setFrame(frame, display: true)
            updateHostedContentViewportWidth()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = HUDMotion.expandCollapseDuration
            context.timingFunction = CAMediaTimingFunction(
                controlPoints:
                    Float(HUDMotion.expandCollapseControlPoint1.x),
                    Float(HUDMotion.expandCollapseControlPoint1.y),
                    Float(HUDMotion.expandCollapseControlPoint2.x),
                    Float(HUDMotion.expandCollapseControlPoint2.y)
            )
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func updateHostedContentViewportWidth() {
        let viewportWidth = max(1, panel.contentLayoutRect.width)
        guard abs(hostedContentLayout.viewportWidth - viewportWidth) > 0.25 else {
            return
        }
        hostedContentLayout.viewportWidth = viewportWidth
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
        let horizontalAnchor = nearestHorizontalAnchor(
            for: result,
            in: visibleFrame,
            margin: margin
        )
        result.origin.x = anchoredOriginX(
            for: result.width,
            horizontalAnchor: horizontalAnchor,
            in: availableFrame
        )
        result.origin.y = availableFrame.maxY - result.height
        return result
    }

    static func nearestHorizontalAnchor(
        for frame: NSRect,
        in visibleFrame: NSRect,
        margin: CGFloat = 12
    ) -> HUDHorizontalAnchor {
        let availableFrame = visibleFrame.insetBy(dx: margin, dy: margin)
        let width = min(max(1, frame.width), max(1, availableFrame.width))
        return HUDHorizontalAnchor.allCases.min {
            abs(
                anchoredOriginX(
                    for: width,
                    horizontalAnchor: $0,
                    in: availableFrame
                ) - frame.minX
            ) < abs(
                anchoredOriginX(
                    for: width,
                    horizontalAnchor: $1,
                    in: availableFrame
                ) - frame.minX
            )
        } ?? .center
    }

    static func resizedFrame(
        _ frame: NSRect,
        to size: NSSize,
        anchoredAt horizontalAnchor: HUDHorizontalAnchor,
        in visibleFrame: NSRect,
        margin: CGFloat = 12
    ) -> NSRect {
        let availableFrame = visibleFrame.insetBy(dx: margin, dy: margin)
        let constrainedSize = NSSize(
            width: min(max(1, size.width), max(1, availableFrame.width)),
            height: min(max(1, size.height), max(1, availableFrame.height))
        )
        let anchorX: CGFloat
        switch horizontalAnchor {
        case .leading:
            anchorX = frame.minX
        case .center:
            anchorX = frame.midX - constrainedSize.width / 2
        case .trailing:
            anchorX = frame.maxX - constrainedSize.width
        }
        return NSRect(
            x: min(
                max(anchorX, availableFrame.minX),
                availableFrame.maxX - constrainedSize.width
            ),
            y: min(
                max(frame.maxY - constrainedSize.height, availableFrame.minY),
                availableFrame.maxY - constrainedSize.height
            ),
            width: constrainedSize.width,
            height: constrainedSize.height
        )
    }

    private static func resizedFrame(
        _ frame: NSRect,
        to size: NSSize,
        anchoredAt horizontalAnchor: HUDHorizontalAnchor,
        on screens: [NSScreen],
        margin: CGFloat
    ) -> NSRect {
        guard let destinationScreen = destinationScreen(for: frame, in: screens) else {
            var result = frame
            result.origin.x = switch horizontalAnchor {
            case .leading:
                frame.minX
            case .center:
                frame.midX - size.width / 2
            case .trailing:
                frame.maxX - size.width
            }
            result.origin.y = frame.maxY - size.height
            result.size = size
            return result
        }
        return resizedFrame(
            frame,
            to: size,
            anchoredAt: horizontalAnchor,
            in: destinationScreen.visibleFrame,
            margin: margin
        )
    }

    private static func snappedPlacement(
        _ frame: NSRect,
        on screens: [NSScreen],
        margin: CGFloat
    ) -> (frame: NSRect, horizontalAnchor: HUDHorizontalAnchor) {
        guard let destinationScreen = destinationScreen(for: frame, in: screens) else {
            return (frame, .center)
        }
        let horizontalAnchor = nearestHorizontalAnchor(
            for: frame,
            in: destinationScreen.visibleFrame,
            margin: margin
        )
        let snappedFrame = snappedToNearestTopAnchor(
            frame,
            in: destinationScreen.visibleFrame,
            margin: margin
        )
        return (snappedFrame, horizontalAnchor)
    }

    private static func anchoredOriginX(
        for width: CGFloat,
        horizontalAnchor: HUDHorizontalAnchor,
        in availableFrame: NSRect
    ) -> CGFloat {
        switch horizontalAnchor {
        case .leading:
            availableFrame.minX
        case .center:
            availableFrame.midX - width / 2
        case .trailing:
            availableFrame.maxX - width
        }
    }

    private static func destinationScreen(
        for frame: NSRect,
        in screens: [NSScreen]
    ) -> NSScreen? {
        screens.max { lhs, rhs in
            intersectionArea(frame, lhs.visibleFrame)
                < intersectionArea(frame, rhs.visibleFrame)
        }
    }

    private static func intersectionArea(_ lhs: NSRect, _ rhs: NSRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull else {
            return 0
        }
        return intersection.width * intersection.height
    }
}
