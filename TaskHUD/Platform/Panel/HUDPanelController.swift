import AppKit
import SwiftUI

enum HUDHorizontalAnchor: CaseIterable, Equatable {
    case leading
    case center
    case trailing
}

enum HUDVerticalAnchor: Equatable {
    case top
    case center
    case bottom
}

enum HUDPanelAnchor: CaseIterable, Equatable {
    case topLeading
    case top
    case topTrailing
    case leading
    case trailing
    case bottomLeading
    case bottom
    case bottomTrailing

    var horizontalAnchor: HUDHorizontalAnchor {
        switch self {
        case .topLeading, .leading, .bottomLeading:
            .leading
        case .top, .bottom:
            .center
        case .topTrailing, .trailing, .bottomTrailing:
            .trailing
        }
    }

    var verticalAnchor: HUDVerticalAnchor {
        switch self {
        case .topLeading, .top, .topTrailing:
            .top
        case .leading, .trailing:
            .center
        case .bottomLeading, .bottom, .bottomTrailing:
            .bottom
        }
    }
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
    @Published var panelAnchor = HUDPanelAnchor.top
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
            .environment(\.hudHorizontalAnchor, layout.panelAnchor.horizontalAnchor)
            .environment(\.hudViewportWidth, layout.viewportWidth)
            .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: alignment
            )
    }

    private var alignment: Alignment {
        switch layout.panelAnchor.horizontalAnchor {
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

    var didBecomeKey: (() -> Void)?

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

    var hostedPanelAnchor: HUDPanelAnchor {
        hostedContentLayout.panelAnchor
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

    /// Updates the window size while preserving its snapped perimeter anchor.
    func resizeContent(to size: NSSize, animated: Bool = true) {
        let constrainedSize = NSSize(
            width: max(1, size.width),
            height: max(1, size.height)
        )
        let frame = Self.resizedFrame(
            panel.frame,
            to: constrainedSize,
            anchoredAt: hostedContentLayout.panelAnchor,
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

    func windowDidBecomeKey(_ notification: Notification) {
        didBecomeKey?()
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
        updateHostedContentAnchor(.top)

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
            self?.snapToNearestAnchor(animated: true)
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
        updateHostedContentAnchor(placement.anchor)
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
        snapToNearestAnchor(animated: false)
    }

    private func snapToNearestAnchor(animated: Bool) {
        let placement = Self.snappedPlacement(
            panel.frame,
            on: NSScreen.screens,
            margin: screenMargin
        )
        updateHostedContentAnchor(placement.anchor)

        guard placement.frame != panel.frame else {
            frameStore.saveFrame(placement.frame)
            return
        }

        panel.setFrame(placement.frame, display: true, animate: shouldAnimate(animated))
        frameStore.saveFrame(placement.frame)
    }

    private func updateHostedContentAnchor(_ panelAnchor: HUDPanelAnchor) {
        NSLayoutConstraint.deactivate([
            hostedContentLeadingConstraint,
            hostedContentCenterConstraint,
            hostedContentTrailingConstraint,
        ])
        switch panelAnchor.horizontalAnchor {
        case .leading:
            hostedContentLeadingConstraint.isActive = true
        case .center:
            hostedContentCenterConstraint.isActive = true
        case .trailing:
            hostedContentTrailingConstraint.isActive = true
        }
        hostedContentLayout.panelAnchor = panelAnchor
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

    /// Places the panel at the nearest of eight anchors around the screen perimeter.
    static func snappedToNearestAnchor(
        _ frame: NSRect,
        in visibleFrame: NSRect,
        margin: CGFloat = 12
    ) -> NSRect {
        let availableFrame = visibleFrame.insetBy(dx: margin, dy: margin)
        var result = frame
        result.size.width = min(max(1, result.width), max(1, availableFrame.width))
        result.size.height = min(max(1, result.height), max(1, availableFrame.height))
        let anchor = nearestAnchor(
            for: result,
            in: visibleFrame,
            margin: margin
        )
        result.origin = anchoredOrigin(
            for: result.size,
            anchor: anchor,
            in: availableFrame
        )
        return result
    }

    static func nearestAnchor(
        for frame: NSRect,
        in visibleFrame: NSRect,
        margin: CGFloat = 12
    ) -> HUDPanelAnchor {
        let availableFrame = visibleFrame.insetBy(dx: margin, dy: margin)
        let size = NSSize(
            width: min(max(1, frame.width), max(1, availableFrame.width)),
            height: min(max(1, frame.height), max(1, availableFrame.height))
        )
        return HUDPanelAnchor.allCases.min {
            squaredDistance(
                from: frame.origin,
                to: anchoredOrigin(for: size, anchor: $0, in: availableFrame)
            ) < squaredDistance(
                from: frame.origin,
                to: anchoredOrigin(for: size, anchor: $1, in: availableFrame)
            )
        } ?? .top
    }

    static func resizedFrame(
        _ frame: NSRect,
        to size: NSSize,
        anchoredAt anchor: HUDPanelAnchor,
        in visibleFrame: NSRect,
        margin: CGFloat = 12
    ) -> NSRect {
        let availableFrame = visibleFrame.insetBy(dx: margin, dy: margin)
        let constrainedSize = NSSize(
            width: min(max(1, size.width), max(1, availableFrame.width)),
            height: min(max(1, size.height), max(1, availableFrame.height))
        )
        let anchorX = switch anchor.horizontalAnchor {
        case .leading:
            frame.minX
        case .center:
            frame.midX - constrainedSize.width / 2
        case .trailing:
            frame.maxX - constrainedSize.width
        }
        let anchorY = switch anchor.verticalAnchor {
        case .top:
            frame.maxY - constrainedSize.height
        case .center:
            frame.midY - constrainedSize.height / 2
        case .bottom:
            frame.minY
        }
        return NSRect(
            x: min(
                max(anchorX, availableFrame.minX),
                availableFrame.maxX - constrainedSize.width
            ),
            y: min(
                max(anchorY, availableFrame.minY),
                availableFrame.maxY - constrainedSize.height
            ),
            width: constrainedSize.width,
            height: constrainedSize.height
        )
    }

    private static func resizedFrame(
        _ frame: NSRect,
        to size: NSSize,
        anchoredAt anchor: HUDPanelAnchor,
        on screens: [NSScreen],
        margin: CGFloat
    ) -> NSRect {
        guard let destinationScreen = destinationScreen(for: frame, in: screens) else {
            var result = frame
            result.origin.x = switch anchor.horizontalAnchor {
            case .leading:
                frame.minX
            case .center:
                frame.midX - size.width / 2
            case .trailing:
                frame.maxX - size.width
            }
            result.origin.y = switch anchor.verticalAnchor {
            case .top:
                frame.maxY - size.height
            case .center:
                frame.midY - size.height / 2
            case .bottom:
                frame.minY
            }
            result.size = size
            return result
        }
        return resizedFrame(
            frame,
            to: size,
            anchoredAt: anchor,
            in: destinationScreen.visibleFrame,
            margin: margin
        )
    }

    private static func snappedPlacement(
        _ frame: NSRect,
        on screens: [NSScreen],
        margin: CGFloat
    ) -> (frame: NSRect, anchor: HUDPanelAnchor) {
        guard let destinationScreen = destinationScreen(for: frame, in: screens) else {
            return (frame, .top)
        }
        let anchor = nearestAnchor(
            for: frame,
            in: destinationScreen.visibleFrame,
            margin: margin
        )
        let snappedFrame = snappedToNearestAnchor(
            frame,
            in: destinationScreen.visibleFrame,
            margin: margin
        )
        return (snappedFrame, anchor)
    }

    private static func anchoredOrigin(
        for size: NSSize,
        anchor: HUDPanelAnchor,
        in availableFrame: NSRect
    ) -> NSPoint {
        let x = switch anchor.horizontalAnchor {
        case .leading:
            availableFrame.minX
        case .center:
            availableFrame.midX - size.width / 2
        case .trailing:
            availableFrame.maxX - size.width
        }
        let y = switch anchor.verticalAnchor {
        case .top:
            availableFrame.maxY - size.height
        case .center:
            availableFrame.midY - size.height / 2
        case .bottom:
            availableFrame.minY
        }
        return NSPoint(x: x, y: y)
    }

    private static func squaredDistance(from lhs: NSPoint, to rhs: NSPoint) -> CGFloat {
        let deltaX = lhs.x - rhs.x
        let deltaY = lhs.y - rhs.y
        return deltaX * deltaX + deltaY * deltaY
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
