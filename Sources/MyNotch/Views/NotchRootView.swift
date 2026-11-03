import AppKit
import Combine
import SwiftUI

public enum NotchTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case music = "Music"
    case calendar = "Calendar"
    case notes = "Notes"
    case clipboard = "Clips"
    case timer = "Timer"
    case monitor = "Monitor"
    case settings = "Settings"

    public var id: String { rawValue }

    /// All configurable primary tabs
    public static var primaryTabs: [NotchTab] {
        [.home, .music, .calendar, .notes, .clipboard, .timer, .monitor]
    }

    public var icon: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .music: return "music.note"
        case .calendar: return "calendar"
        case .notes: return "note.text"
        case .clipboard: return "doc.on.clipboard"
        case .timer: return "timer"
        case .monitor: return "gauge.with.dots.needle.33percent"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
public final class NotchViewModel: ObservableObject {
    public static let shared = NotchViewModel()

    @Published public var isExpanded: Bool = false {
        didSet {
            notifyLifecycleStateChanged()
        }
    }
    @Published public var isPinned: Bool = false
    /// True while a note row is being dragged out of the notch; keeps the notch open so the drag is not cancelled
    @Published public var isTearingOffNote: Bool = false
    @Published public var selectedTab: NotchTab = .home {
        didSet {
            notifyLifecycleStateChanged()
        }
    }
    @Published public var mouseLocation: CGPoint = NSEvent.mouseLocation
    /// Whether the Companion is currently detached from the Home card and following at the bottom-right of the cursor
    @Published public var isCompanionAttachedToCursor: Bool = false
    /// Normalized direction vector (-1...1, -1...1) of recent cursor motion
    @Published public var cursorLookDirection: CGPoint = .zero
    /// Number of frames in the Companion's walk cycle
    public static let walkFrameCount = 6
    /// Current walk-cycle frame, advanced by cursor distance while the Companion follows the cursor
    @Published public var companionWalkFrame: Int = 0
    @Published public var companionIsWalking: Bool = false
    /// The walk sprites face right; the view mirrors them when the cursor moves left
    @Published public var companionFacingRight: Bool = true
    /// Number of poses in the Companion's typing cycle
    public static let typeFrameCount = 4
    /// Current typing pose, advanced by key presses while the Companion follows the cursor
    @Published public var companionTypeFrame: Int = 0
    @Published public var companionIsTyping: Bool = false
    /// +1 when moving to a tab on the right, -1 when moving to a tab on the left
    @Published public var tabTransitionDirection: Int = 1

    private init() {}

    public var enabledPrimaryTabs: [NotchTab] {
        let device = DeviceNotchManager.shared
        let filtered = NotchTab.primaryTabs.filter { device.isTabEnabled($0) }
        return filtered.isEmpty ? [.home] : filtered
    }

    public func enforceValidSelectedTab() {
        guard selectedTab != .settings else { return }
        let enabled = enabledPrimaryTabs
        if !enabled.contains(selectedTab), let first = enabled.first {
            selectedTab = first
        }
    }

    /// Synchronizes all feature services so disabled or inactive tabs release their RAM and stop timers
    public func notifyLifecycleStateChanged() {
        let device = DeviceNotchManager.shared
        let activeTab = selectedTab
        let expanded = isExpanded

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
    }

    public func expand() {
        guard !isExpanded else { return }
        enforceValidSelectedTab()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86, blendDuration: 0)) {
            isExpanded = true
        }
    }

    public func collapseIfUnpinned() {
        guard !isPinned, isExpanded else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88, blendDuration: 0)) {
            isExpanded = false
        }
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
    @ObservedObject var timerService = TimerStopwatchService.shared
    @Namespace private var tabNamespace

    public init() {}

    /// Height when expanded: elongates downward on the tabs that need more room (Settings, Monitor)
    public var activeExpandedHeight: CGFloat {
        device.expandedHeight(for: vm.selectedTab)
    }

    private var currentWidth: CGFloat {
        vm.isExpanded ? device.expandedSize.width : device.collapsedSize.width
    }

    private var currentHeight: CGFloat {
        vm.isExpanded ? activeExpandedHeight : device.collapsedSize.height
    }

    /// Whether the right-side Timer/Stopwatch Pill should be visible next to the collapsed notch
    private var showRightTimerPill: Bool {
        !vm.isExpanded && device.isTabEnabled(.timer) && timerService.isAnyActive
    }

    /// Horizontal offset from top-center to place the pill directly to the right of the physical notch
    private var rightTimerPillOffsetX: CGFloat {
        let notchHalfWidth = (device.actsAsPhysicalNotch ? device.physicalNotchSize.width : device.collapsedSize.width) / 2.0
        let pillWidth: CGFloat = 78
        let gap: CGFloat = 8
        return showRightTimerPill ? (notchHalfWidth + gap + (pillWidth / 2.0)) : 0
    }

    /// Whether the navbar should display a tab title (with 5+ tabs enabled only the selected tab shows one)
    private func shouldShowTabTitle(for tab: NotchTab, isSelected: Bool, enabledCount: Int) -> Bool {
        if enabledCount >= 5 {
            return isSelected
        }
        return true
    }

    public var body: some View {
        let enabledTabs = vm.enabledPrimaryTabs

        ZStack(alignment: .top) {
            Color.clear

            // 1. Live Timer / Stopwatch Pill on the RIGHT side of the Notch when running & collapsed
            if device.isTabEnabled(.timer) && timerService.isAnyActive {
                HStack(spacing: 5) {
                    Image(systemName: timerService.isTimerRunning ? "timer" : "stopwatch")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NotchTheme.Palette.creamDim)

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
                .padding(.top, max(3, (device.physicalNotchSize.height - 24) / 2.0))
                .offset(x: rightTimerPillOffsetX)
                .scaleEffect(showRightTimerPill ? 1.0 : 0.75)
                .opacity(showRightTimerPill ? 1.0 : 0.0)
                .animation(.spring(response: 0.34, dampingFraction: 0.82), value: showRightTimerPill)
                .animation(.spring(response: 0.34, dampingFraction: 0.82), value: timerService.isAnyActive)
            }

            // 2. Main Morphing Notch Container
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
                    .opacity(vm.isExpanded ? 0 : 1)
                }

                // Expanded Dashboard Content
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
                            .help(tab.rawValue)
                        }

                        Spacer(minLength: 4)

                        // Top-Right Actions: Pin + Gear Settings Icon
                        HStack(spacing: 5) {
                            Button {
                                vm.isPinned.toggle()
                            } label: {
                                Image(systemName: vm.isPinned ? "pin.fill" : "pin")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(vm.isPinned ? NotchCardStyle.saffron.foreground : NotchTheme.Palette.creamDim)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(vm.isPinned ? NotchCardStyle.saffron.surface : Color.clear))
                            }
                            .buttonStyle(.plain)
                            .help("Pin open")

                            Button {
                                vm.selectTab(vm.selectedTab == .settings ? (enabledTabs.first ?? .home) : .settings)
                            } label: {
                                Image(systemName: vm.selectedTab == .settings ? "gearshape.fill" : "gearshape")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(vm.selectedTab == .settings ? NotchCardStyle.cream.foreground : NotchTheme.Palette.creamDim)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(vm.selectedTab == .settings ? NotchCardStyle.cream.surface : Color.clear))
                            }
                            .buttonStyle(.plain)
                            .help("Style & Device Settings")
                        }
                    }
                    .padding(.top, max(device.physicalNotchSize.height + 2, 32))
                    .padding(.horizontal, 14)

                    // Active Tab Content with Directional Horizontal Swipe Transition (Mounted only when expanded)
                    ZStack {
                        if vm.isExpanded {
                            Group {
                                switch vm.selectedTab {
                                case .home:
                                    HomeTabView()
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
                                case .settings:
                                    DeviceSettingsTabView()
                                }
                            }
                            .id(vm.selectedTab)
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(
                                        with: .offset(x: vm.tabTransitionDirection > 0 ? 18 : -18)
                                    ),
                                    removal: .opacity.combined(
                                        with: .offset(x: vm.tabTransitionDirection > 0 ? -18 : 18)
                                    )
                                )
                            )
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
                .scaleEffect(vm.isExpanded ? 1.0 : 0.88, anchor: .top)
                .opacity(vm.isExpanded ? 1.0 : 0.0)
                .allowsHitTesting(vm.isExpanded)
            }
            .frame(width: currentWidth, height: currentHeight, alignment: .top)
            .notchSurface(
                style: device.materialStyle,
                cornerRadius: vm.isExpanded ? device.cornerRadius : 8,
                bottomCornersOnly: true
            )
            .opacity((vm.isExpanded || !device.actsAsPhysicalNotch) ? 1.0 : 0.0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}
