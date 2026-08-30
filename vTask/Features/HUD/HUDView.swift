import SwiftUI
import VikunjaKit

struct HUDView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.hudHorizontalAnchor) private var horizontalAnchor
    @Environment(\.hudViewportWidth) private var viewportWidth
    @State private var collapseRotationDegrees = 0.0
    @State private var queueCollapseProgress = 0.0
    @State private var refreshRotationDegrees = 0.0
    @State private var refreshRotationSequence = RefreshRotationSequence()

    var body: some View {
        VStack(spacing: 0) {
            switch model.setupPhase {
            case .loading:
                loadingView
            case .connection:
                OnboardingConnectionView(model: model)
            case .projects:
                ProjectSelectionView(model: model)
            case .ready:
                queueView
            }
        }
        .frame(
            minWidth: model.isCollapsed ? nil : HUDLayout.expandedWidth,
            maxWidth: HUDLayout.expandedWidth
        )
        .fixedSize(horizontal: model.isCollapsed, vertical: false)
    }

    private var loadingView: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("Loading vTask…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
    }

    private var queueView: some View {
        VStack(spacing: 0) {
            header

            queueContent
        }
    }

    private var queueContent: some View {
        HUDQueueCrossfadeLayout(
            isCollapsed: model.isCollapsed,
            horizontalAnchor: horizontalAnchor
        ) {
            expandedContent
                .frame(width: HUDLayout.expandedWidth)
                .opacity(1 - queueCollapseProgress)
                .allowsHitTesting(!model.isCollapsed)
                .accessibilityHidden(model.isCollapsed)

            VStack(spacing: 0) {
                collapsedContent
            }
                .fixedSize(horizontal: true, vertical: true)
                .opacity(queueCollapseProgress)
                .allowsHitTesting(model.isCollapsed)
                .accessibilityHidden(!model.isCollapsed)
        }
        .onAppear {
            queueCollapseProgress = model.isCollapsed ? 1 : 0
        }
        .onChange(of: model.isCollapsed) { _, isCollapsed in
            withAnimation(queueCrossfadeAnimation) {
                queueCollapseProgress = isCollapsed ? 1 : 0
            }
        }
    }

    @ViewBuilder
    private var collapsedContent: some View {
        if model.hasLoadedTasks, !model.pinnedTasks.isEmpty {
            Divider().opacity(0.45)
            compactTaskQueue
        }
    }

    private var expandedContent: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.45)

            if !model.hasLoadedTasks {
                initialTaskLoadState
            } else if model.tasks.isEmpty {
                emptyState
            } else {
                expandedTaskQueue
            }

            Divider().opacity(0.45)
            if model.isQuickEntryPresented {
                QuickEntryView(model: model, motionAnimation: motionAnimation)
                    .transition(.identity)
            } else {
                addTaskRow
                    .transition(.identity)
            }

            if let message = model.errorMessage {
                ErrorBanner(message: message) {
                    model.errorMessage = nil
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(motionAnimation, value: model.hasLoadedTasks)
        .animation(motionAnimation, value: model.tasks.map(\.id))
        .animation(motionAnimation, value: model.isQuickEntryPresented)
        .animation(motionAnimation, value: model.errorMessage != nil)
    }

    private var header: some View {
        HUDHeaderViewportLayout(
            viewportWidth: viewportWidth,
            horizontalAnchor: horizontalAnchor
        ) {
            HStack(spacing: 8) {
                Image(systemName: "checklist")
                    .foregroundStyle(.tint)
                    .font(.system(size: 14))

                Text(taskCountTitle)
                    .font(.subheadline.weight(.semibold))

                Spacer(minLength: 8)

                HUDIconButton(
                    systemName: "arrow.clockwise",
                    help: "Refresh",
                    rotationDegrees: refreshRotationDegrees,
                    rotationCenterOffset: CGSize(width: 0.05, height: -1.35),
                    rotationAnchorOffset: CGSize(width: 0.125, height: -0.125)
                ) {
                    Task {
                        guard await model.commitTaskTitleEditIfNeeded() else { return }
                        await model.refresh(showProgress: true)
                    }
                }
                .disabled(
                    model.isRefreshing
                        || model.mutatingTaskID != nil
                )
                .accessibilityLabel(
                    model.isRefreshIndicatorVisible ? "Refreshing tasks" : "Refresh"
                )
                .accessibilityIdentifier("vtask.refresh")

                HUDIconButton(
                    systemName: "chevron.up",
                    help: model.isCollapsed ? "Expand" : "Collapse",
                    rotationDegrees: collapseRotationDegrees
                ) {
                    Task {
                        guard await model.commitTaskTitleEditIfNeeded() else { return }
                        model.toggleCollapsed()
                    }
                }
                .accessibilityIdentifier("vtask.collapse")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .onAppear {
                collapseRotationDegrees = model.isCollapsed ? -90 : 0
                updateRefreshRotation(isRefreshing: model.isRefreshIndicatorVisible)
            }
            .onChange(of: model.isCollapsed) { _, isCollapsed in
                withAnimation(expandCollapseAnimation) {
                    collapseRotationDegrees = isCollapsed ? -90 : 0
                }
            }
            .onChange(of: model.isRefreshIndicatorVisible) { _, isRefreshing in
                updateRefreshRotation(isRefreshing: isRefreshing)
            }
            .onChange(of: model.interfaceAnimationsEnabled) {
                updateRefreshRotation(isRefreshing: model.isRefreshIndicatorVisible)
            }
            .onChange(of: accessibilityReduceMotion) {
                updateRefreshRotation(isRefreshing: model.isRefreshIndicatorVisible)
            }
        }
    }

    private var expandedTaskQueue: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(model.tasks) { task in
                    TaskRowView(
                        model: model,
                        task: task,
                        motionAnimation: motionAnimation
                    )
                    .transition(taskRowTransition)
                    .overlay(alignment: .bottom) {
                        if task.id != model.tasks.last?.id {
                            Divider()
                                .padding(.leading, 50)
                                .opacity(0.35)
                        }
                    }
                }
            }
        }
        .scrollIndicators(model.tasks.count > 3 ? .visible : .hidden)
        .frame(height: expandedQueueHeight)
        .accessibilityIdentifier("vtask.queue")
    }

    private var compactTaskQueue: some View {
        ScrollView(.vertical) {
            HUDCompactTaskQueueLayout {
                ForEach(model.pinnedTasks) { task in
                    CompactTaskRowView(
                        task: task,
                        isCompleting: model.mutatingTaskID == task.id
                            && model.pinningTaskID != task.id,
                        isPinning: model.pinningTaskID == task.id,
                        mutationBlocked: model.mutatingTaskID != nil,
                        motionAnimation: motionAnimation,
                        toggleCompletion: { Task { await model.toggleCompletion(task) } },
                        togglePinned: { Task { await model.togglePinned(task) } }
                    )
                    .transition(taskRowTransition)
                    .overlay(alignment: .bottom) {
                        if task.id != model.pinnedTasks.last?.id {
                            Divider()
                                .padding(.leading, 48)
                                .opacity(0.35)
                        }
                    }
                }
            }
        }
        .scrollIndicators(model.pinnedTasks.count > 3 ? .visible : .hidden)
        .frame(height: compactQueueHeight)
        .animation(motionAnimation, value: model.pinnedTasks.map(\.id))
        .accessibilityIdentifier("vtask.compactQueue")
    }

    private var expandedQueueHeight: CGFloat {
        HUDLayout.queueHeight(taskCount: model.tasks.count, rowHeight: TaskRowView.rowHeight)
    }

    private var compactQueueHeight: CGFloat {
        HUDLayout.queueHeight(
            taskCount: model.pinnedTasks.count,
            rowHeight: CompactTaskRowView.rowHeight
        )
    }

    private var addTaskRow: some View {
        Button {
            Task {
                guard await model.commitTaskTitleEditIfNeeded() else { return }
                model.presentQuickEntry()
            }
        } label: {
            HStack(spacing: QuickEntryLayout.titleSpacing) {
                Image(systemName: "plus")
                    .frame(
                        width: QuickEntryLayout.leadingControlSize,
                        height: QuickEntryLayout.leadingControlSize
                    )

                Text("Add task…")

                Spacer(minLength: 0)
            }
            .padding(.horizontal, QuickEntryLayout.horizontalPadding)
            .frame(height: QuickEntryLayout.titleRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(model.mutatingTaskID != nil)
        .accessibilityIdentifier("vtask.add")
    }

    private var taskCountTitle: String {
        guard model.hasLoadedTasks else { return "Tasks" }
        if model.openTasks.isEmpty, !model.recentlyCompletedTasks.isEmpty {
            let recentCount = model.recentlyCompletedTasks.count
            return "All clear · \(recentCount) recent"
        }
        let taskCount = model.openTasks.count == 1 ? "1 task" : "\(model.openTasks.count) tasks"
        return "\(taskCount) · \(model.pinnedTasks.count) current"
    }

    private var motionAnimation: Animation? {
        guard MotionPolicy.allowsAnimations(
            userEnabled: model.interfaceAnimationsEnabled,
            reduceMotion: accessibilityReduceMotion
        ) else { return nil }
        return .easeInOut(duration: 0.18)
    }

    private func updateRefreshRotation(isRefreshing: Bool) {
        let action = refreshRotationSequence.refreshActivityChanged(
            isActive: isRefreshing,
            animationsAllowed: refreshAnimationsAllowed
        )
        performRefreshRotationAction(action)
    }

    private func performRefreshRotationAction(_ action: RefreshRotationSequence.Action?) {
        switch action {
        case .spinLinearly:
            animateRefreshSegment(using: .linear(duration: 0.2))
        case .easeToStop:
            animateRefreshSegment(using: .easeOut(duration: 0.2))
        case .stop:
            refreshRotationDegrees = 0
        case nil:
            break
        }
    }

    private func animateRefreshSegment(using animation: Animation) {
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            refreshRotationDegrees += 180
        } completion: {
            let action = refreshRotationSequence.segmentCompleted(
                animationsAllowed: refreshAnimationsAllowed
            )
            performRefreshRotationAction(action)
        }
    }

    private var refreshAnimationsAllowed: Bool {
        MotionPolicy.allowsAnimations(
            userEnabled: model.interfaceAnimationsEnabled,
            reduceMotion: accessibilityReduceMotion
        )
    }

    private var expandCollapseAnimation: Animation? {
        guard MotionPolicy.allowsAnimations(
            userEnabled: model.interfaceAnimationsEnabled,
            reduceMotion: accessibilityReduceMotion
        ) else { return nil }
        return .timingCurve(
            HUDMotion.expandCollapseControlPoint1.x,
            HUDMotion.expandCollapseControlPoint1.y,
            HUDMotion.expandCollapseControlPoint2.x,
            HUDMotion.expandCollapseControlPoint2.y,
            duration: HUDMotion.expandCollapseDuration
        )
    }

    private var queueCrossfadeAnimation: Animation? {
        guard MotionPolicy.allowsAnimations(
            userEnabled: model.interfaceAnimationsEnabled,
            reduceMotion: accessibilityReduceMotion
        ) else { return nil }
        return .linear(duration: HUDMotion.expandCollapseDuration)
    }

    private var taskRowTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .top)),
            removal: .opacity.combined(with: .scale(scale: 0.98))
        )
    }

    private var initialTaskLoadState: some View {
        HStack(spacing: 10) {
            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            Text(model.isRefreshing ? "Loading tasks…" : "Tasks could not be loaded.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityIdentifier("vtask.tasks-loading")
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
            Text("All clear")
                .font(.headline)
            Text("No incomplete tasks in the selected projects.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityIdentifier("vtask.empty")
    }
}

/// Reports the widest compact row as the queue's ideal width. A lazy stack only
/// reports its compressible width inside a vertical scroll view, which can make
/// the collapsed HUD stop at the header width and truncate tasks unnecessarily.
struct HUDCompactTaskQueueLayout: Layout {
    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let idealSizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let idealWidth = idealSizes.map(\.width).max() ?? 0
        let proposedWidth = proposal.width.map { max(0, $0) }

        return CGSize(
            width: min(idealWidth, proposedWidth ?? idealWidth),
            height: idealSizes.reduce(0) { $0 + $1.height }
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var y = bounds.minY

        for subview in subviews {
            let height = subview.sizeThatFits(.unspecified).height
            subview.place(
                at: CGPoint(x: bounds.minX, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: height)
            )
            y += height
        }
    }
}

enum HUDLayout {
    static let expandedWidth: CGFloat = 400
    static let maximumVisibleTaskRows = 3

    static func queueHeight(taskCount: Int, rowHeight: CGFloat) -> CGFloat {
        CGFloat(min(max(taskCount, 1), maximumVisibleTaskRows)) * rowHeight
    }
}

/// Keeps the header's intrinsic size available for target panel measurement while
/// laying out its controls against the panel's live width during a resize.
struct HUDHeaderViewportLayout: Layout {
    let viewportWidth: CGFloat?
    let horizontalAnchor: HUDHorizontalAnchor

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        return subview.sizeThatFits(proposal)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        let contentWidth = viewportWidth ?? bounds.width
        let contentProposal = ProposedViewSize(
            width: contentWidth,
            height: bounds.height
        )
        subview.place(
            at: CGPoint(
                x: Self.horizontalOrigin(
                    in: bounds,
                    contentWidth: contentWidth,
                    anchor: horizontalAnchor
                ),
                y: bounds.minY
            ),
            anchor: .topLeading,
            proposal: contentProposal
        )
    }

    static func horizontalOrigin(
        in bounds: CGRect,
        contentWidth: CGFloat,
        anchor: HUDHorizontalAnchor
    ) -> CGFloat {
        switch anchor {
        case .leading:
            bounds.minX
        case .center:
            bounds.midX - contentWidth / 2
        case .trailing:
            bounds.maxX - contentWidth
        }
    }
}

struct HUDQueueCrossfadeLayout: Layout {
    let isCollapsed: Bool
    let horizontalAnchor: HUDHorizontalAnchor

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        return subviews[isCollapsed ? 1 : 0].sizeThatFits(.unspecified)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let x: CGFloat
            switch horizontalAnchor {
            case .leading:
                x = bounds.minX
            case .center:
                x = bounds.midX - size.width / 2
            case .trailing:
                x = bounds.maxX - size.width
            }
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
        }
    }
}

struct RefreshRotationSequence {
    enum Phase: Equatable {
        case idle
        case approachingEaseBoundary
        case passingEaseBoundary
        case finishing
    }

    enum Action: Equatable {
        case spinLinearly
        case easeToStop
        case stop
    }

    private(set) var phase = Phase.idle
    private var isRefreshActive = false

    mutating func refreshActivityChanged(
        isActive: Bool,
        animationsAllowed: Bool
    ) -> Action? {
        isRefreshActive = isActive
        guard phase == .idle, isActive, animationsAllowed else { return nil }

        phase = .approachingEaseBoundary
        return .spinLinearly
    }

    mutating func segmentCompleted(animationsAllowed: Bool) -> Action? {
        guard animationsAllowed else {
            phase = .idle
            return .stop
        }

        switch phase {
        case .idle:
            return nil
        case .approachingEaseBoundary:
            guard !isRefreshActive else {
                phase = .passingEaseBoundary
                return .spinLinearly
            }

            phase = .finishing
            return .easeToStop
        case .passingEaseBoundary:
            phase = .approachingEaseBoundary
            return .spinLinearly
        case .finishing:
            guard isRefreshActive else {
                phase = .idle
                return .stop
            }

            phase = .approachingEaseBoundary
            return .spinLinearly
        }
    }
}

struct HUDIconButton: View {
    let systemName: String
    let help: String
    let rotationDegrees: Double
    let rotationCenterOffset: CGSize
    let rotationAnchorOffset: CGSize
    let action: () -> Void

    init(
        systemName: String,
        help: String,
        rotationDegrees: Double = 0,
        rotationCenterOffset: CGSize = .zero,
        rotationAnchorOffset: CGSize = .zero,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.help = help
        self.rotationDegrees = rotationDegrees
        self.rotationCenterOffset = rotationCenterOffset
        self.rotationAnchorOffset = rotationAnchorOffset
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: systemName)
                    .frame(width: 18, height: 18)
                    .offset(
                        x: rotationCenterOffset.width,
                        y: rotationCenterOffset.height
                    )
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .rotationEffect(
                .degrees(rotationDegrees),
                anchor: UnitPoint(
                    x: 0.5 + rotationAnchorOffset.width / 30,
                    y: 0.5 + rotationAnchorOffset.height / 30
                )
            )
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss error")
        }
        .padding(10)
        .background(.orange.opacity(0.10))
        .accessibilityIdentifier("vtask.error")
    }
}
