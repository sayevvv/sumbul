import AppKit
import Combine
import SwiftUI

public enum NotchTab: String, CaseIterable, Identifiable, Sendable {
    case home = "Home"
    case shelf = "Shelf"
    case music = "Music"
    case calendar = "Calendar"
    case notes = "Notes"
    case clipboard = "Clips"
    case timer = "Timer"
    case monitor = "Monitor"
    case agents = "Agents"

    public var id: String { rawValue }

    /// All configurable notch dashboard tabs
    public static var primaryTabs: [NotchTab] {
        allCases
    }

    public var icon: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .shelf: return "tray.and.arrow.down.fill"
        case .music: return "music.note"
        case .calendar: return "calendar"
        case .notes: return "note.text"
        case .clipboard: return "doc.on.clipboard"
        case .timer: return "timer"
        case .monitor: return "gauge.with.dots.needle.33percent"
        case .agents: return "sparkles"
        }
    }
}

/// Three-stage lifecycle of the notch container:
/// - `collapsed`: tucked cleanly behind the physical MacBook notch (or minimal floating pill).
/// - `peek`: hovered — expands horizontally to the left & right of the physical notch, then reveals the cat head & paw after a beat.
/// - `expanded`: clicked — expands downward into the full dashboard.
public enum NotchExpansionState: Equatable, Sendable {
    case collapsed
    case peek
    case expanded
}

@MainActor
public final class NotchViewModel: ObservableObject {
    public static let shared = NotchViewModel()

    /// Delay after horizontal peek starts before the cat head slides ~80% out from behind the physical notch.
    public static let peekCatDelay: TimeInterval = 0.26

    @Published public private(set) var expansionState: NotchExpansionState = .collapsed {
        didSet {
            let nowExpanded = (expansionState == .expanded)
            if isExpanded != nowExpanded {
                isExpanded = nowExpanded
            }
            notifyLifecycleStateChanged()
        }
    }

    /// Backwards-compatible flag reflecting full downward dashboard expansion (`expansionState == .expanded`).
    @Published public var isExpanded: Bool = false {
        didSet {
            if isExpanded && expansionState != .expanded {
                expansionState = .expanded
            } else if !isExpanded && expansionState == .expanded {
                expansionState = .collapsed
            }
            notifyLifecycleStateChanged()
        }
    }

    /// Delayed visibility of the peeking pixel cat head (~80% emerging from the right side of the physical notch).
    @Published public var isPeekCatVisible: Bool = false
    /// True while `.peek` is displaying the Contextual Music Peek (mini title + Prev/Play-Pause/Next) instead of the cat head.
    @Published public var isMusicPeekMode: Bool = false
    /// Non-zero while showing the subtle pitch-black "DROP HERE" / "DROP N FILES" chin during Stage 1 of an external file drag.
    @Published public var externalDragHintCount: Int = 0
    /// Highlights a collapsed side pill (`.agents` or `.timer`) when hovered in Click mode without flickering into cat peek.
    @Published public var hoveredCollapsedPill: NotchTab? = nil

    @Published public var isPinned: Bool = false
    /// True while a note row is being dragged out of the notch; keeps the notch open so the drag is not cancelled
    @Published public var isTearingOffNote: Bool = false
    /// True while a parked file is being dragged out of the File Shelf into another app
    @Published public var isDraggingShelfItem: Bool = false
    @Published public var selectedTab: NotchTab = .home {
        didSet {
            notifyLifecycleStateChanged()
        }
    }
    /// Whether the Companion is currently detached from the Home card and following at the bottom-right of the cursor
    @Published public var isCompanionAttachedToCursor: Bool = false
    /// +1 when moving to a tab on the right, -1 when moving to a tab on the left
    @Published public var tabTransitionDirection: Int = 1

    public static let walkFrameCount = CompanionMotionState.walkFrameCount

    private var peekCatWorkItem: DispatchWorkItem?

    private init() {}

    public var isPeeking: Bool {
        expansionState == .peek
    }

    public var enabledPrimaryTabs: [NotchTab] {
        let device = DeviceNotchManager.shared
        let filtered = NotchTab.primaryTabs.filter { device.isTabEnabled($0) }
        return filtered.isEmpty ? [.home] : filtered
    }

    public func enforceValidSelectedTab() {
        let enabled = enabledPrimaryTabs
        if !enabled.contains(selectedTab), let first = enabled.first {
            selectedTab = first
        }
    }

    /// Synchronizes all feature services so disabled or inactive tabs release their RAM and stop timers
    public func notifyLifecycleStateChanged() {
        let device = DeviceNotchManager.shared
        let activeTab = selectedTab
        let expanded = (expansionState == .expanded)

        let isHomeActive = expanded && activeTab == .home && device.isTabEnabled(.home)

        MusicPlayerService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.music),
            isMusicTabActive: expanded && activeTab == .music,
            isHomeActive: isHomeActive,
            isNotchExpanded: expanded
        )

        CalendarService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.calendar),
            isCalendarTabActive: expanded && activeTab == .calendar
        )

        NotesService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.notes),
            isTabOrHomeActive: expanded && (activeTab == .notes || isHomeActive)
        )

        ClipboardService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.clipboard),
            isTabActive: expanded && activeTab == .clipboard
        )

        TimerStopwatchService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.timer),
            wantsFineTicks: expanded && activeTab == .timer
        )

        SystemMonitorService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.monitor),
            isTabActive: expanded && activeTab == .monitor
        )

        AgentMonitorService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.agents),
            isTabActive: expanded && activeTab == .agents
        )

        FileShelfService.shared.applyLifecycleState(
            isModuleEnabled: device.isTabEnabled(.shelf),
            isTabActive: expanded && activeTab == .shelf
        )
    }

    public func beginShelfDragOut() {
        isDraggingShelfItem = true
    }

    public func endShelfDragOut() {
        isDraggingShelfItem = false
        NotchWindowController.shared.notchDragEnded()
    }

    /// Hover stage: expands horizontally left & right from the physical notch, then slides ~80% of the cat head out after a delay.
    public func peek() {
        guard expansionState == .collapsed else { return }
        cancelPeekTimers()
        hoveredCollapsedPill = nil
        isPeekCatVisible = false
        isMusicPeekMode = false
        externalDragHintCount = 0

        withAnimation(.spring(response: 0.30, dampingFraction: 0.78, blendDuration: 0)) {
            expansionState = .peek
        }

        let catWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self,
                      self.expansionState == .peek,
                      !self.isMusicPeekMode,
                      self.externalDragHintCount == 0 else { return }
                self.peekCatWorkItem = nil
                withAnimation(.spring(response: 0.36, dampingFraction: 0.70, blendDuration: 0)) {
                    self.isPeekCatVisible = true
                }
            }
        }
        peekCatWorkItem = catWork
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.peekCatDelay, execute: catWork)
    }

    /// Contextual Music Peek stage: smoothly morphs the collapsed Dynamic Island Music Pill into inline mini controls
    /// (title + Prev / Play-Pause / Next) without dismissing the artwork/waveform or interrupting with the cat head.
    public func peekForMusic() {
        guard expansionState == .collapsed else { return }
        cancelPeekTimers()
        hoveredCollapsedPill = nil
        isPeekCatVisible = false
        externalDragHintCount = 0
        withAnimation(.spring(response: 0.30, dampingFraction: 0.80, blendDuration: 0)) {
            isMusicPeekMode = true
            expansionState = .peek
        }
    }

    /// External file drag hint stage: subtly peeks a pitch-black drop chin beneath the notch without summoning the cat head.
    public func peekForExternalDrag(itemCount: Int) {
        cancelPeekTimers()
        isPeekCatVisible = false
        isMusicPeekMode = false
        let normalized = max(1, itemCount)
        if externalDragHintCount != normalized {
            externalDragHintCount = normalized
        }
        guard expansionState != .peek else { return }
        withAnimation(.spring(response: 0.26, dampingFraction: 0.84, blendDuration: 0)) {
            expansionState = .peek
        }
    }

    /// Click stage: expands downward into the full dashboard.
    public func expand() {
        cancelPeekTimers()
        if hoveredCollapsedPill != nil {
            hoveredCollapsedPill = nil
        }
        if externalDragHintCount != 0 {
            externalDragHintCount = 0
        }
        if isMusicPeekMode {
            isMusicPeekMode = false
        }
        guard expansionState != .expanded else { return }
        enforceValidSelectedTab()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84, blendDuration: 0)) {
            isPeekCatVisible = false
            expansionState = .expanded
        }
    }

    /// Retracts the peeking cat head / music peek and collapses back behind the physical notch unless pinned.
    public func collapseIfUnpinned() {
        guard !isPinned else { return }
        cancelPeekTimers()
        if hoveredCollapsedPill != nil {
            hoveredCollapsedPill = nil
        }
        if externalDragHintCount != 0 {
            externalDragHintCount = 0
        }
        if isMusicPeekMode {
            isMusicPeekMode = false
        }
        guard expansionState != .collapsed else { return }
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86, blendDuration: 0)) {
            isPeekCatVisible = false
            expansionState = .collapsed
        }
    }

    private func cancelPeekTimers() {
        peekCatWorkItem?.cancel()
        peekCatWorkItem = nil
    }

    public func selectTab(_ newTab: NotchTab) {
        let all = NotchTab.allCases
        if let oldIdx = all.firstIndex(of: selectedTab),
           let newIdx = all.firstIndex(of: newTab),
           oldIdx != newIdx {
            tabTransitionDirection = newIdx > oldIdx ? 1 : -1
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            selectedTab = newTab
        }
    }

    /// Steps to the next (+1) or previous (-1) enabled tab via two-finger trackpad swipe
    public func stepTab(by offset: Int) {
        let tabs = enabledPrimaryTabs
        guard !tabs.isEmpty else { return }
        let currentIdx: Int
        if let idx = tabs.firstIndex(of: selectedTab) {
            currentIdx = idx
        } else {
            currentIdx = offset > 0 ? -1 : tabs.count
        }

        let targetIdx = max(0, min(tabs.count - 1, currentIdx + offset))
        let targetTab = tabs[targetIdx]
        guard targetTab != selectedTab else { return }

        tabTransitionDirection = offset > 0 ? 1 : -1
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            selectedTab = targetTab
        }
    }
}

public struct NotchRootView: View {
    @ObservedObject var vm = NotchViewModel.shared
    @ObservedObject var device = DeviceNotchManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabNamespace

    public init() {}

    /// Height when expanded: elongates downward on the tabs that need more room (Monitor, Agents)
    public var activeExpandedHeight: CGFloat {
        device.expandedHeight(for: vm.selectedTab)
    }

    private var isDragHintPeek: Bool {
        vm.expansionState == .peek && vm.externalDragHintCount > 0
    }

    private var isMusicPeek: Bool {
        vm.expansionState == .peek && vm.isMusicPeekMode
    }

    private var currentWidth: CGFloat {
        switch vm.expansionState {
        case .collapsed: return device.collapsedSize.width
        case .peek: return isDragHintPeek ? device.dragHintPeekSize.width : device.peekSize.width
        case .expanded: return device.expandedSize.width
        }
    }

    private var currentHeight: CGFloat {
        switch vm.expansionState {
        case .collapsed: return device.collapsedSize.height
        case .peek: return isDragHintPeek ? device.dragHintPeekSize.height : device.peekSize.height
        case .expanded: return activeExpandedHeight
        }
    }

    private var currentCornerRadius: CGFloat {
        switch vm.expansionState {
        case .collapsed: return 11
        case .peek: return isDragHintPeek ? 15 : 13
        case .expanded: return device.cornerRadius
        }
    }

    private var isContainerVisible: Bool {
        !isMusicPeek && (vm.expansionState != .collapsed || !device.actsAsPhysicalNotch)
    }

    /// Whether the navbar should display a tab title (with 5+ tabs enabled only the selected tab shows one)
    private func shouldShowTabTitle(for tab: NotchTab, isSelected: Bool, enabledCount: Int) -> Bool {
        if enabledCount >= 5 {
            return isSelected
        }
        return true
    }

    private var tabContentTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity.combined(
                with: .offset(x: vm.tabTransitionDirection > 0 ? 18 : -18)
            ),
            removal: .opacity.combined(
                with: .offset(x: vm.tabTransitionDirection > 0 ? -18 : 18)
            )
        )
    }

    public var body: some View {
        let enabledTabs = vm.enabledPrimaryTabs
        let isExpanded = (vm.expansionState == .expanded)
        let isPeeking = (vm.expansionState == .peek)

        ZStack(alignment: .top) {
            Color.clear

            // 1. Live Timer / Stopwatch Pill on the RIGHT side of the collapsed Notch
            if device.isTabEnabled(.timer) {
                TimerNotchPillSlot()
            }

            // 1b. AI agent pill on the LEFT side of the collapsed Notch while an agent works, waits or just finished
            if device.isTabEnabled(.agents) {
                AgentNotchPillSlot()
            }

            // 2. Main Morphing Notch Container (Collapsed -> Horizontal Peek -> Downward Expanded)
            ZStack(alignment: .top) {
                // Floating Pill label only when on a display WITHOUT a physical notch and collapsed
                if !device.actsAsPhysicalNotch {
                    HStack(spacing: 5) {
                        Image(systemName: "command")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(NotchTheme.Palette.creamDim)
                        Text("Sumbul")
                            .font(NotchFont.pixel(11, weight: 700))
                            .foregroundStyle(NotchTheme.Palette.cream)
                            .fixedSize()
                    }
                    .frame(height: device.collapsedSize.height)
                    .opacity(vm.expansionState == .collapsed ? 1 : 0)
                }

                // Horizontal Peek Bar Content (normal hover wings vs subtle external file-drag drop chin)
                if isDragHintPeek {
                    NotchDragHintPeekContent(
                        device: device,
                        itemCount: vm.externalDragHintCount
                    )
                    .frame(
                        width: device.dragHintPeekSize.width,
                        height: device.dragHintPeekSize.height,
                        alignment: .bottom
                    )
                    .transition(.opacity)
                } else {
                    NotchPeekBarContent(
                        device: device,
                        isPeeking: isPeeking,
                        isCatVisible: vm.isPeekCatVisible,
                        onTapExpand: {
                            vm.expand()
                        }
                    )
                    .frame(width: device.peekSize.width, height: device.peekSize.height, alignment: .center)
                    .opacity(isPeeking ? 1.0 : 0.0)
                    .allowsHitTesting(isPeeking)
                }

                // Expanded Dashboard Content (Slides open downward on click)
                VStack(spacing: 7) {
                    // Navigation Bar positioned right below the physical camera housing height
                    HStack(spacing: 3) {
                        ForEach(enabledTabs) { tab in
                            let isSelected = vm.selectedTab == tab
                            let showTitle = shouldShowTabTitle(for: tab, isSelected: isSelected, enabledCount: enabledTabs.count)

                            Button {
                                vm.selectTab(tab)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 9.5, weight: .medium))
                                    if showTitle {
                                        Text(tab.rawValue)
                                            .font(NotchFont.pixel(10, weight: isSelected ? 700 : 500))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                }
                                .foregroundStyle(isSelected ? NotchCardStyle.cream.foreground : NotchTheme.Palette.creamDim)
                                .padding(.horizontal, showTitle ? 7.5 : 7)
                                .padding(.vertical, 4.5)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(NotchCardStyle.cream.surface)
                                            .matchedGeometryEffect(id: "activeTab", in: tabNamespace)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tab.rawValue)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .help(tab.rawValue)
                        }

                        Spacer(minLength: 4)

                        // Top-Right Actions: Pin Open + Standalone Settings Island
                        HStack(spacing: 3) {
                            Button {
                                vm.isPinned.toggle()
                            } label: {
                                Image(systemName: vm.isPinned ? "pin.fill" : "pin")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(vm.isPinned ? NotchCardStyle.saffron.foreground : NotchTheme.Palette.creamDim)
                                    .frame(width: 22, height: 22)
                                    .background(vm.isPinned ? NotchCardStyle.saffron.surface : Color.clear, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(vm.isPinned ? "Unpin notch" : "Pin notch open")
                            .help(vm.isPinned ? "Unpin notch" : "Pin notch open")

                            Button {
                                SettingsWindowController.shared.show()
                            } label: {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(NotchTheme.Palette.creamDim)
                                    .frame(width: 22, height: 22)
                                    .background(Color.white.opacity(0.06), in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open Settings")
                            .help("Settings (⌘,)")
                        }
                    }
                    .padding(.top, max(device.physicalNotchSize.height + 2, 32))
                    .padding(.horizontal, 14)

                    // Active Tab Content with Directional Horizontal Swipe Transition (Mounted only when expanded)
                    ZStack {
                        if isExpanded {
                            Group {
                                switch vm.selectedTab {
                                case .home:
                                    HomeTabView()
                                case .shelf:
                                    ShelfTabView()
                                case .music:
                                    MusicTabView()
                                case .calendar:
                                    CalendarTabView()
                                case .notes:
                                    NotesTabView()
                                case .clipboard:
                                    ClipboardTabView()
                                case .timer:
                                    TimerTabView()
                                case .monitor:
                                    MonitorTabView()
                                case .agents:
                                    AgentsTabView()
                                }
                            }
                            .id(vm.selectedTab)
                            .transition(tabContentTransition)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .clipped()
                }
                .frame(
                    width: device.expandedSize.width,
                    height: activeExpandedHeight,
                    alignment: .top
                )
                .scaleEffect(isExpanded || reduceMotion ? 1.0 : 0.90, anchor: .top)
                .opacity(isExpanded ? 1.0 : 0.0)
                .allowsHitTesting(isExpanded)
            }
            .frame(width: currentWidth, height: currentHeight, alignment: .top)
            .clipped()
            .background {
                let bottomR = currentCornerRadius
                let pitchBlackShape = UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: bottomR,
                    bottomTrailingRadius: bottomR,
                    topTrailingRadius: 0,
                    style: .continuous
                )

                ZStack {
                    // Always pitch black and flush to the top edge (mimics physical MacBook notch on non-notch displays too)
                    pitchBlackShape
                        .fill(Color.black)
                        .padding(.top, -50)
                        .opacity(isExpanded ? 0.0 : 1.0)

                    if isExpanded {
                        Color.clear
                            .notchSurface(
                                style: device.materialStyle,
                                cornerRadius: device.cornerRadius,
                                bottomCornersOnly: true
                            )
                            .transition(.opacity)
                    }
                }
            }
            .opacity(isContainerVisible ? 1.0 : 0.0)
            .allowsHitTesting(isContainerVisible)

            // 3. Collapsed Dynamic Island Music Pill (mounted ONLY when collapsed & playing:
            //    mini album art left + animated waveform right around the physical notch, or floating pill on non-notch screens)
            if device.isTabEnabled(.music) {
                MusicNotchPillSlot()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Subtle Pitch-Black Drop Chin During External File Drag (Stage 1 of Hybrid Drag UX)

private struct NotchDragHintPeekContent: View {
    @ObservedObject var device: DeviceNotchManager
    let itemCount: Int

    var body: some View {
        VStack(spacing: 0) {
            if device.actsAsPhysicalNotch {
                Spacer(minLength: 0)
            }

            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.Palette.saffron)

                Text(itemCount > 1 ? "DROP \(itemCount) FILES" : "DROP HERE")
                    .font(NotchFont.pixel(9.5, weight: 600))
                    .foregroundStyle(NotchTheme.Palette.cream)
                    .tracking(0.4)
                    .lineLimit(1)
            }
            .frame(height: device.actsAsPhysicalNotch ? 24 : 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Drop files on Sumbul Notch")
    }
}

// MARK: - Horizontal Peek Bar Content (Left & Right Wings Around Physical Mac Notch)

private struct NotchPeekBarContent: View {
    @ObservedObject var device: DeviceNotchManager
    let isPeeking: Bool
    let isCatVisible: Bool
    let onTapExpand: () -> Void

    var body: some View {
        Button(action: onTapExpand) {
            HStack(spacing: 0) {
                // LEFT WING: pure pitch-black extension matching the physical notch cleanly
                Color.clear
                    .frame(width: device.peekWingWidth, height: device.peekSize.height)

                // CENTER: physical hardware camera notch footprint (empty on notch Macs; wordmark on Pill displays)
                Spacer(minLength: 0)
                if !device.actsAsPhysicalNotch {
                    Text("Sumbul")
                        .font(NotchFont.pixel(11, weight: 600))
                        .foregroundStyle(NotchTheme.Palette.cream)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                // RIGHT WING: delayed cat head sliding ~80% out from behind the right wall of the physical Mac notch
                NotchPeekingCatWing(
                    device: device,
                    isCatVisible: isCatVisible
                )
                .frame(width: device.peekWingWidth, height: device.peekSize.height, alignment: .leading)
                .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Expand Sumbul Notch")
        .help("Click to open Sumbul")
    }
}

// MARK: - Delayed 80%-Peek Cat Head Emerging From Behind the Physical Mac Notch

/// Isolated observer for cursor tracking while the pixel cat head peeks ~80% out from behind the physical notch.
private struct NotchPeekingCatWing: View {
    @ObservedObject var device: DeviceNotchManager
    @ObservedObject var motion = CompanionMotionState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isCatVisible: Bool

    private let headWidth: CGFloat = 34
    private let headHeight: CGFloat = 31

    /// Subtle eye-follow look vector toward the user's cursor while peeking.
    private var peekLookVector: CGPoint {
        guard !reduceMotion, isCatVisible, let screen = DeviceNotchManager.shared.targetScreen() else {
            return CGPoint(x: 0.25, y: 0.15)
        }
        let catScreenX = screen.frame.midX + (device.physicalNotchSize.width / 2.0) + 14
        let catScreenY = screen.frame.maxY - 17
        let dx = motion.mouseLocation.x - catScreenX
        let dy = catScreenY - motion.mouseLocation.y
        return CGPoint(
            x: max(-1.0, min(1.0, dx / 220.0)),
            y: max(-1.0, min(1.0, dy / 180.0))
        )
    }

    var body: some View {
        // When hidden: tucked completely behind the physical notch's right edge (-headWidth).
        // When visible: ~20% of the left edge stays tucked behind the physical notch, so ~80% of the head peeks out!
        let hiddenOffsetX = -headWidth
        let peekOffsetX = -(headWidth * 0.20)

        ZStack(alignment: .bottomLeading) {
            Color.clear

            PixelCompanionView(look: peekLookVector)
                .frame(width: headWidth, height: headHeight)
                .rotationEffect(.degrees(isCatVisible ? 9 : -4), anchor: .bottomLeading)
                .offset(
                    x: isCatVisible ? peekOffsetX : hiddenOffsetX,
                    y: -1
                )
                .opacity(isCatVisible ? 1.0 : 0.0)
                .animation(.spring(response: 0.36, dampingFraction: 0.70), value: isCatVisible)
        }
        .accessibilityHidden(true)
    }
}

/// Shared geometry constants for the Dynamic Island Music Pill & Contextual Music Peek
/// so sibling pills, hover hit-testing, and morphing widths align cleanly.
public enum MusicNotchPillMetrics {
    /// Width of each pitch-black flanking ear (left album art, right animated waveform) while collapsed on notched Macs.
    public static let wingWidth: CGFloat = 38
    /// Expanded width of each pitch-black wing when hovering the Music Pill (left: art + title/artist; right: Prev/Play/Next + waveform).
    public static let peekWingWidth: CGFloat = 108
    /// Virtual notch dimensions on non-notch displays while collapsed vs hovered in Contextual Music Peek.
    /// Flush against the top screen edge with flat top corners and continuous rounded bottom corners (mimicking a physical MacBook notch).
    public static let floatingPillWidth: CGFloat = 204
    public static let floatingPillHeight: CGFloat = 28
    public static let floatingPeekWidth: CGFloat = 308
    public static let floatingPeekHeight: CGFloat = 34

    /// Extra horizontal margin occupied on each side of the collapsed notch when the Music Pill is active.
    @MainActor
    public static func sideExtension(for device: DeviceNotchManager) -> CGFloat {
        if device.actsAsPhysicalNotch {
            return wingWidth
        }
        return max(0, (floatingPillWidth - device.collapsedSize.width) / 2.0)
    }
}

/// Unified Dynamic Island Music Pill & Contextual Music Peek:
/// - **Collapsed (playing)**: pitch-black flanking ears with mini album art LEFT and animated 4-bar waveform RIGHT.
/// - **Hover (Contextual Music Peek)**: stays mounted and smoothly morphs wider in place — NO cat interruption and
///   NO visual jump! Left expands to show track title/artist (click to open full Music tab); right expands to show
///   instant `⏮ / ⏯ / ⏭` controls beside the waveform.
/// - **Non-notch displays**: morphs smoothly between compact floating pill and inline mini-player pill.
private struct MusicNotchPillSlot: View {
    @ObservedObject var vm = NotchViewModel.shared
    @ObservedObject var device = DeviceNotchManager.shared
    @ObservedObject var music = MusicPlayerService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMusicPeek: Bool {
        vm.expansionState == .peek && vm.isMusicPeekMode
    }

    private var isVisible: Bool {
        device.isTabEnabled(.music) && ((vm.expansionState == .collapsed && music.isPlaying) || isMusicPeek)
    }

    private func expandToMusicDashboard() {
        vm.selectedTab = .music
        vm.expand()
        NotchWindowController.shared.focusPanel()
    }

    var body: some View {
        if isVisible {
            Group {
                if device.actsAsPhysicalNotch {
                    notchedDynamicIsland
                } else {
                    floatingMusicPill
                }
            }
            .allowsHitTesting(isMusicPeek)
            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80), value: isMusicPeek)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: isVisible)
        }
    }

    private var notchedDynamicIsland: some View {
        let wing = isMusicPeek ? MusicNotchPillMetrics.peekWingWidth : MusicNotchPillMetrics.wingWidth
        let totalWidth = device.physicalNotchSize.width + (wing * 2.0)
        let height = isMusicPeek ? max(device.physicalNotchSize.height + 6, 38) : max(device.physicalNotchSize.height, 32)
        let bottomRadius: CGFloat = isMusicPeek ? 14 : 12

        return HStack(spacing: 0) {
            // LEFT WING: Anchored Mini Album Art -> expands smoothly on hover to show Title & Artist (click expands to Music tab)
            Button(action: expandToMusicDashboard) {
                HStack(spacing: isMusicPeek ? 7 : 0) {
                    if !isMusicPeek {
                        Spacer(minLength: 0)
                    }

                    miniArtworkBadge(size: isMusicPeek ? 22 : 20, cornerRadius: 5.5)

                    if isMusicPeek {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(music.trackTitle)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(NotchTheme.Palette.cream)
                                .lineLimit(1)
                            Text(music.trackArtist)
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(NotchTheme.Palette.creamDim)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                    }
                }
                .padding(.leading, isMusicPeek ? 10 : 0)
                .padding(.trailing, isMusicPeek ? 6 : 7)
                .frame(width: wing, height: height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Music: \(music.trackTitle) by \(music.trackArtist)")
            .help("Click to open Sumbul Music")

            // CENTER: Physical hardware camera notch footprint (opaque near-zero fill guarantees reliable hit-testing)
            Button(action: expandToMusicDashboard) {
                Color.black.opacity(0.001)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Expand Sumbul Music")

            // RIGHT WING: Smoothly reveals inline Prev / Play-Pause / Next beside the anchored animated waveform
            HStack(spacing: isMusicPeek ? 4 : 0) {
                if isMusicPeek {
                    miniTransportControls
                        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .trailing)))
                }

                MusicWaveformBarsView(isAnimating: isVisible && music.isPlaying)
                    .padding(.leading, isMusicPeek ? 4 : 8)

                if !isMusicPeek {
                    Spacer(minLength: 0)
                }
            }
            .padding(.leading, isMusicPeek ? 5 : 0)
            .padding(.trailing, isMusicPeek ? 10 : 0)
            .frame(width: wing, height: height)
        }
        .frame(width: totalWidth, height: height)
        .clipped()
        .background {
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: bottomRadius,
                bottomTrailingRadius: bottomRadius,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(Color.black)
            .padding(.top, -40)
        }
    }

    private var floatingMusicPill: some View {
        let width = isMusicPeek ? MusicNotchPillMetrics.floatingPeekWidth : MusicNotchPillMetrics.floatingPillWidth
        let height = isMusicPeek ? MusicNotchPillMetrics.floatingPeekHeight : MusicNotchPillMetrics.floatingPillHeight
        let bottomRadius: CGFloat = isMusicPeek ? 14 : 11

        return HStack(spacing: 7) {
            Button(action: expandToMusicDashboard) {
                HStack(spacing: 7) {
                    miniArtworkBadge(size: isMusicPeek ? 20 : 18, cornerRadius: isMusicPeek ? 5 : 4.5)

                    Text(music.trackTitle)
                        .font(NotchFont.pixel(10, weight: 600))
                        .foregroundStyle(NotchTheme.Palette.cream)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to open Sumbul Music")

            if isMusicPeek {
                miniTransportControls
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .trailing)))
            }

            MusicWaveformBarsView(isAnimating: isVisible && music.isPlaying)
        }
        .padding(.horizontal, isMusicPeek ? 11 : 10)
        .frame(width: width, height: height)
        .clipped()
        .background {
            // Mimics the physical MacBook notch: flat top edge flush with screen top, continuous rounded bottom corners
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: bottomRadius,
                bottomTrailingRadius: bottomRadius,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(Color.black)
            .padding(.top, -40)
        }
    }

    private var miniTransportControls: some View {
        HStack(spacing: 3.5) {
            Button {
                music.previousTrack()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.Palette.cream.opacity(0.88))
                    .frame(width: 19, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous Track")
            .help("Previous Track")

            Button {
                music.togglePlayPause()
            } label: {
                Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(NotchCardStyle.cream.foreground)
                    .frame(width: 21, height: 21)
                    .background(NotchCardStyle.cream.surface, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(music.isPlaying ? "Pause" : "Play")
            .help(music.isPlaying ? "Pause" : "Play")

            Button {
                music.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.Palette.cream.opacity(0.88))
                    .frame(width: 19, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next Track")
            .help("Next Track")
        }
    }

    @ViewBuilder
    private func miniArtworkBadge(size: CGFloat, cornerRadius: CGFloat) -> some View {
        if let art = music.artworkImage {
            Image(nsImage: art)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(NotchTheme.Palette.cream.opacity(0.22), lineWidth: 0.6)
                }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(NotchCardStyle.red.surface)
                Image(systemName: music.activeSourceSymbol)
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(NotchTheme.Palette.cream)
            }
            .frame(width: size, height: size)
        }
    }
}

/// Smooth 4-bar audio visualizer using `TimelineView` (zero Timer overhead; auto-pauses when hidden or Reduce Motion is on).
public struct MusicWaveformBarsView: View {
    public let isAnimating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let barWidth: CGFloat = 2.4
    private let maxBarHeight: CGFloat = 13
    private let minBarHeight: CGFloat = 3.5
    private let phases: [Double] = [0.4, 1.85, 3.1, 4.45]
    private let speeds: [Double] = [5.1, 6.7, 5.8, 7.2]
    private let staticRatios: [CGFloat] = [0.48, 0.92, 0.68, 0.40]

    public init(isAnimating: Bool) {
        self.isAnimating = isAnimating
    }

    private func barHeight(index idx: Int, time t: TimeInterval, shouldAnimate: Bool) -> CGFloat {
        let ratio: CGFloat
        if shouldAnimate {
            let speed = speeds[idx]
            let phase = phases[idx]
            let wave1: Double = Foundation.sin(t * speed + phase)
            let wave2: Double = Foundation.sin(t * (speed * 0.57) + phase * 1.7)
            let normalized: Double = (wave1 * 0.65 + wave2 * 0.35 + 1.0) * 0.5
            ratio = CGFloat(0.25 + normalized * 0.75)
        } else {
            ratio = staticRatios[idx]
        }
        return minBarHeight + (maxBarHeight - minBarHeight) * ratio
    }

    public var body: some View {
        let shouldAnimate = isAnimating && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !shouldAnimate)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.0) {
                ForEach(0..<4, id: \.self) { idx in
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [NotchTheme.Palette.cream, NotchTheme.Palette.saffron],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: barWidth, height: barHeight(index: idx, time: t, shouldAnimate: shouldAnimate))
                }
            }
            .frame(height: maxBarHeight)
        }
    }
}

/// Isolated observer for the right-side Timer/Stopwatch pill so 20Hz stopwatch ticks never redraw `NotchRootView`.
private struct TimerNotchPillSlot: View {
    @ObservedObject var vm = NotchViewModel.shared
    @ObservedObject var device = DeviceNotchManager.shared
    @ObservedObject var timerService = TimerStopwatchService.shared
    @ObservedObject var music = MusicPlayerService.shared

    private var isVisible: Bool {
        vm.expansionState == .collapsed && timerService.isAnyActive
    }

    private var offsetX: CGFloat {
        let notchHalfWidth = (device.actsAsPhysicalNotch ? device.physicalNotchSize.width : device.collapsedSize.width) / 2.0
        let musicExtra: CGFloat = (device.isTabEnabled(.music) && music.isPlaying)
            ? MusicNotchPillMetrics.sideExtension(for: device)
            : 0
        let pillWidth: CGFloat = 78
        let gap: CGFloat = 8
        return isVisible ? (notchHalfWidth + musicExtra + gap + (pillWidth / 2.0)) : 0
    }

    var body: some View {
        if timerService.isAnyActive {
            let isHovered = isVisible && vm.hoveredCollapsedPill == .timer
            HStack(spacing: 5) {
                Image(systemName: timerService.isTimerRunning ? "timer" : "stopwatch")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovered ? NotchTheme.Palette.saffron : NotchTheme.Palette.creamDim)

                Text(timerService.compactBadgeText ?? "00:00")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.Palette.cream)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .notchSurface(
                style: device.materialStyle,
                cornerRadius: 12,
                bottomCornersOnly: false
            )
            .overlay {
                if isHovered {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(NotchTheme.Palette.saffron.opacity(0.65), lineWidth: 1)
                }
            }
            .padding(.top, device.collapsedPillTopPadding)
            .offset(x: offsetX)
            .scaleEffect(isVisible ? (isHovered ? 1.04 : 1.0) : 0.75)
            .opacity(isVisible ? 1.0 : 0.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isHovered)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: isVisible)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: timerService.isAnyActive)
        }
    }
}

/// Places the agent pill left of the collapsed notch; it watches the agent list itself so a scan never redraws the notch
private struct AgentNotchPillSlot: View {
    @ObservedObject var vm = NotchViewModel.shared
    @ObservedObject var device = DeviceNotchManager.shared
    @ObservedObject var agents = AgentMonitorService.shared
    @ObservedObject var music = MusicPlayerService.shared

    private var isVisible: Bool {
        vm.expansionState == .collapsed && agents.pillSession != nil
    }

    private var offsetX: CGFloat {
        let notchHalfWidth = (device.actsAsPhysicalNotch ? device.physicalNotchSize.width : device.collapsedSize.width) / 2.0
        let musicExtra: CGFloat = (device.isTabEnabled(.music) && music.isPlaying)
            ? MusicNotchPillMetrics.sideExtension(for: device)
            : 0
        return -(notchHalfWidth + musicExtra + 8 + AgentNotchPill.width / 2.0)
    }

    var body: some View {
        let isHovered = isVisible && vm.hoveredCollapsedPill == .agents
        AgentNotchPill()
            .notchSurface(
                style: device.materialStyle,
                cornerRadius: 12,
                bottomCornersOnly: false
            )
            .overlay {
                if isHovered {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(NotchTheme.Palette.saffron.opacity(0.65), lineWidth: 1)
                }
            }
            .padding(.top, device.collapsedPillTopPadding)
            .offset(x: offsetX)
            .scaleEffect(isVisible ? (isHovered ? 1.04 : 1.0) : 0.75)
            .opacity(isVisible ? 1.0 : 0.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isHovered)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: isVisible)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: agents.pillSession?.activity)
    }
}
