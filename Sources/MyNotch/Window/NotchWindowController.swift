import AppKit
import Combine
import Darwin
import SwiftUI

public final class NotchPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }
    public override var isKeyWindow: Bool { true }
}

@MainActor
public final class NotchWindowController: NSObject {
    public static let shared = NotchWindowController()

    private var panel: NotchPanel?
    private var companionPanel: NSPanel?
    private var lastCursorPoint: CGPoint = NSEvent.mouseLocation
    private var lastEvaluatedMouseLoc: CGPoint = .zero
    /// Cursor distance travelled since the last walk frame; one frame advances per `strideLength` points
    private var walkDistance: CGFloat = 0
    private var walkFrameIndex = 0
    private var lastWalkFrameTime: TimeInterval = 0
    private var walkIdleWorkItem: DispatchWorkItem?
    private let strideLength: CGFloat = 32
    /// Frames never change faster than this, however fast the cursor moves
    private let minWalkFrameInterval: TimeInterval = 0.12
    private var typeFrameIndex = 0
    private var lastTypeFrameTime: TimeInterval = 0
    private var typeIdleWorkItem: DispatchWorkItem?
    /// Typing poses never change faster than this, however fast the keys are hit
    private let minTypeFrameInterval: TimeInterval = 0.09
    private let typeIdleDelay: TimeInterval = 0.6
    private var didPromptForKeyMonitoring = false

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var hoverPollTimer: Timer?
    private var collapseWorkItem: DispatchWorkItem?
    private var heapReliefWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    // Trackpad 2-finger horizontal swipe state
    private var swipeAccumulatedX: CGFloat = 0
    private var swipeLockedForGesture: Bool = false
    private var lastSwipeTriggerTime: TimeInterval = 0

    private let canvasWidth: CGFloat = 460
    private let canvasHeight: CGFloat = 360

    private override init() {
        super.init()
    }

    public func setupAndShow() {
        guard panel == nil else {
            repositionPanel()
            panel?.orderFrontRegardless()
            return
        }

        let contentRect = NSRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        let notchPanel = NotchPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        notchPanel.appearance = NSAppearance(named: .darkAqua)
        notchPanel.isFloatingPanel = true
        notchPanel.becomesKeyOnlyIfNeeded = false
        notchPanel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        notchPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        notchPanel.isOpaque = false
        notchPanel.backgroundColor = .clear
        notchPanel.hasShadow = false
        notchPanel.titleVisibility = .hidden
        notchPanel.titlebarAppearsTransparent = true
        notchPanel.isMovable = false
        notchPanel.acceptsMouseMovedEvents = true
        notchPanel.ignoresMouseEvents = true

        let hostingView = NSHostingView(rootView: NotchRootView())
        hostingView.frame = contentRect
        hostingView.autoresizingMask = [.width, .height]
        notchPanel.contentView = hostingView

        self.panel = notchPanel
        repositionPanel()
        notchPanel.orderFrontRegardless()

        setupBindings()
        startMouseTracking()
        startKeyTracking()
    }

    private func ensureCompanionCursorPanel() -> NSPanel {
        if let existing = companionPanel {
            return existing
        }
        let rect = NSRect(x: 0, y: 0, width: 120, height: 86)
        let cPanel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        cPanel.appearance = NSAppearance(named: .darkAqua)
        cPanel.isFloatingPanel = true
        cPanel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.cursorWindow)) - 1)
        cPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        cPanel.isOpaque = false
        cPanel.backgroundColor = .clear
        cPanel.hasShadow = false
        cPanel.ignoresMouseEvents = true
        cPanel.isReleasedWhenClosed = false

        let host = NSHostingView(rootView: FloatingCursorCompanionView())
        host.frame = rect
        cPanel.contentView = host
        self.companionPanel = cPanel
        return cPanel
    }

    public func repositionPanel(on targetScreen: NSScreen? = nil) {
        guard let panel = panel,
              let screen = targetScreen ?? DeviceNotchManager.shared.targetScreen() else {
            return
        }

        DeviceNotchManager.shared.updateScreenMetrics(for: screen)

        let screenFrame = screen.frame
        let originX = screenFrame.midX - (canvasWidth / 2.0)
        let originY = screenFrame.maxY - canvasHeight
        let newFrame = NSRect(x: originX, y: originY, width: canvasWidth, height: canvasHeight)

        if panel.frame != newFrame {
            panel.setFrame(newFrame, display: true)
        }
    }

    private func setupBindings() {
        NotchViewModel.shared.$isExpanded
            .receive(on: RunLoop.main)
            .sink { [weak self] expanded in
                guard let self = self, let panel = self.panel else { return }
                if expanded {
                    self.heapReliefWorkItem?.cancel()
                    self.heapReliefWorkItem = nil
                    panel.alphaValue = 1.0
                    panel.ignoresMouseEvents = false
                    panel.orderFrontRegardless()
                    MusicPlayerService.shared.onNotchExpansionChanged(isExpanded: true)
                } else {
                    MusicPlayerService.shared.onNotchExpansionChanged(isExpanded: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
                        if !NotchViewModel.shared.isExpanded {
                            panel.ignoresMouseEvents = true
                        }
                    }
                    self.scheduleHeapRelief()
                }
            }
            .store(in: &cancellables)

        NotchViewModel.shared.$isCompanionAttachedToCursor
            .receive(on: RunLoop.main)
            .sink { [weak self] attached in
                guard let self = self else { return }
                if attached {
                    self.requestKeyMonitoringAccessIfNeeded()
                    let cPanel = self.ensureCompanionCursorPanel()
                    self.updateCompanionCursorPosition(mouseLoc: NSEvent.mouseLocation)
                    cPanel.alphaValue = 1.0
                    cPanel.orderFrontRegardless()
                } else {
                    self.companionPanel?.orderOut(nil)
                    self.companionPanel?.contentView = nil
                    self.companionPanel = nil
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.repositionPanel()
            }
            .store(in: &cancellables)
    }

    /// The tabs build and release many small objects while the notch is open. Once it has stayed closed for a moment
    /// (tab data is unloaded by then), hand the freed heap pages back so the idle app does not keep holding them.
    private func scheduleHeapRelief() {
        heapReliefWorkItem?.cancel()
        let work = DispatchWorkItem {
            guard !MainActor.assumeIsolated({ NotchViewModel.shared.isExpanded }) else { return }
            DispatchQueue.global(qos: .utility).async {
                _ = malloc_zone_pressure_relief(nil, 0)
            }
        }
        heapReliefWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func updateCompanionCursorPosition(mouseLoc: CGPoint) {
        guard let cPanel = companionPanel, NotchViewModel.shared.isCompanionAttachedToCursor else { return }

        let targetOrigin = NSPoint(x: mouseLoc.x + 8, y: mouseLoc.y - 90)
        cPanel.setFrameOrigin(targetOrigin)

        let dx = mouseLoc.x - lastCursorPoint.x
        let dy = lastCursorPoint.y - mouseLoc.y
        lastCursorPoint = mouseLoc

        let vm = NotchViewModel.shared
        let normX = max(-1.0, min(1.0, dx / 18.0))
        let normY = max(-1.0, min(1.0, dy / 18.0))
        let blendedX = vm.cursorLookDirection.x * 0.65 + normX * 0.35
        let blendedY = vm.cursorLookDirection.y * 0.65 + normY * 0.35
        if hypot(blendedX - vm.cursorLookDirection.x, blendedY - vm.cursorLookDirection.y) > 0.03 {
            vm.cursorLookDirection = CGPoint(x: blendedX, y: blendedY)
        }

        updateCompanionWalk(dx: dx, dy: dy)
    }

    /// Advances the Companion's walk cycle by cursor distance and turns it toward the horizontal direction of travel
    private func updateCompanionWalk(dx: CGFloat, dy: CGFloat) {
        let vm = NotchViewModel.shared
        let distance = hypot(dx, dy)
        guard distance > 0.5 else { return }

        if abs(dx) >= 1.5 {
            let facingRight = dx > 0
            if vm.companionFacingRight != facingRight { vm.companionFacingRight = facingRight }
        }

        // Advance one frame at a time so a fast sweep never skips or strobes through the cycle
        walkDistance += distance
        let now = ProcessInfo.processInfo.systemUptime
        if !vm.companionIsWalking {
            vm.companionIsWalking = true
            walkFrameIndex = 1
            lastWalkFrameTime = now
            vm.companionWalkFrame = walkFrameIndex
            walkDistance = 0
        } else if walkDistance >= strideLength, now - lastWalkFrameTime >= minWalkFrameInterval {
            walkDistance = 0
            lastWalkFrameTime = now
            walkFrameIndex = (walkFrameIndex + 1) % NotchViewModel.walkFrameCount
            vm.companionWalkFrame = walkFrameIndex
        }

        walkIdleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.walkDistance = 0
                self?.walkFrameIndex = 0
                NotchViewModel.shared.companionIsWalking = false
                NotchViewModel.shared.companionWalkFrame = 0
            }
        }
        walkIdleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
    }

    /// Steps the Companion through its typing poses, one pose per key press, and rests it shortly after the last key
    private func updateCompanionTyping() {
        let vm = NotchViewModel.shared
        guard vm.isCompanionAttachedToCursor else { return }

        let now = ProcessInfo.processInfo.systemUptime
        if !vm.companionIsTyping {
            vm.companionIsTyping = true
            typeFrameIndex = 1
            lastTypeFrameTime = now
            vm.companionTypeFrame = typeFrameIndex
        } else if now - lastTypeFrameTime >= minTypeFrameInterval {
            lastTypeFrameTime = now
            typeFrameIndex = (typeFrameIndex + 1) % NotchViewModel.typeFrameCount
            vm.companionTypeFrame = typeFrameIndex
        }

        typeIdleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.typeFrameIndex = 0
                NotchViewModel.shared.companionIsTyping = false
                NotchViewModel.shared.companionTypeFrame = 0
            }
        }
        typeIdleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + typeIdleDelay, execute: item)
    }

    /// Seeing key presses in other apps needs Accessibility access; ask once when the Companion is first picked up.
    /// The local monitor still covers typing inside MyNotch itself.
    private func requestKeyMonitoringAccessIfNeeded() {
        guard !didPromptForKeyMonitoring, !AXIsProcessTrusted() else { return }
        didPromptForKeyMonitoring = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// A global key monitor registered before Accessibility is granted never receives events, so it is
    /// installed only once access is trusted (checked on pick-up and from the poll timer)
    private func installGlobalKeyMonitorIfTrusted() {
        guard globalKeyMonitor == nil, AXIsProcessTrusted() else { return }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateCompanionTyping()
            }
        }
    }

    private func startKeyTracking() {
        installGlobalKeyMonitorIfTrusted()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.updateCompanionTyping()
            }
            return event
        }
    }

    private func startMouseTracking() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                if event.type == .scrollWheel {
                    self?.handleScrollWheelSwipe(event)
                } else {
                    self?.evaluateMouseLocation()
                }
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseDown, NotchViewModel.shared.isExpanded, !(event.window is FloatingNotePanel) {
                    NSApp.activate(ignoringOtherApps: true)
                    self?.panel?.makeKey()
                }
                if event.type == .scrollWheel {
                    self?.handleScrollWheelSwipe(event)
                } else {
                    self?.evaluateMouseLocation()
                }
            }
            return event
        }

        // Low-frequency fallback timer (4 Hz with tolerance) instead of 25 Hz
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.installGlobalKeyMonitorIfTrusted()
                self?.evaluateMouseLocation()
            }
        }
        timer.tolerance = 0.08
        hoverPollTimer = timer
    }

    private func handleScrollWheelSwipe(_ event: NSEvent) {
        let vm = NotchViewModel.shared
        guard vm.isExpanded else { return }

        let mouseLoc = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main else {
            return
        }
        let expandedSize = DeviceNotchManager.shared.expandedSize
        let notchRect = NSRect(
            x: screen.frame.midX - (expandedSize.width / 2.0) - 16,
            y: screen.frame.maxY - expandedSize.height - 16,
            width: expandedSize.width + 32,
            height: expandedSize.height + 24
        )
        guard notchRect.contains(mouseLoc) else { return }

        guard event.momentumPhase == [] else { return }

        if event.phase == .began {
            swipeAccumulatedX = 0
            swipeLockedForGesture = false
        } else if event.phase == .ended || event.phase == .cancelled {
            swipeAccumulatedX = 0
            swipeLockedForGesture = false
            return
        }

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY

        guard abs(dx) > abs(dy) * 1.15 else { return }
        guard !swipeLockedForGesture else { return }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSwipeTriggerTime > 0.22 else { return }

        swipeAccumulatedX += dx
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 24.0 : 3.0

        if abs(swipeAccumulatedX) >= threshold {
            swipeLockedForGesture = true
            lastSwipeTriggerTime = now
            let step = swipeAccumulatedX < 0 ? 1 : -1
            swipeAccumulatedX = 0
            vm.stepTab(by: step)
        }
    }

    /// Screen rect of the visible expanded notch (not the larger transparent canvas panel)
    public var notchContentFrame: NSRect? {
        guard let screen = panel?.screen ?? DeviceNotchManager.shared.targetScreen() else { return nil }
        let device = DeviceNotchManager.shared
        let size = device.expandedSize
        return NSRect(
            x: screen.frame.midX - (size.width / 2.0),
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    /// Called when a note drag ends: re-run the hover check now so the notch collapses if the cursor is outside
    public func notchDragEnded() {
        lastEvaluatedMouseLoc = .zero
        evaluateMouseLocation()
    }

    private func evaluateMouseLocation() {
        let mouseLoc = NSEvent.mouseLocation
        guard mouseLoc != lastEvaluatedMouseLoc else { return }
        lastEvaluatedMouseLoc = mouseLoc

        let vm = NotchViewModel.shared

        // Only publish cursor coordinates to SwiftUI when the Home Companion card is actually visible
        if vm.isExpanded && vm.selectedTab == .home && !vm.isCompanionAttachedToCursor {
            if hypot(mouseLoc.x - vm.mouseLocation.x, mouseLoc.y - vm.mouseLocation.y) >= 2.0 {
                vm.mouseLocation = mouseLoc
            }
        }

        if vm.isCompanionAttachedToCursor {
            updateCompanionCursorPosition(mouseLoc: mouseLoc)
        }

        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main else {
            return
        }

        if !vm.isExpanded, let panelScreen = panel?.screen, panelScreen != screen {
            repositionPanel(on: screen)
        }

        let device = DeviceNotchManager.shared
        let screenFrame = screen.frame

        let collapsedSize = device.collapsedSize
        let pillExtraRight: CGFloat = TimerStopwatchService.shared.isAnyActive ? 88 : 0
        let triggerWidth = collapsedSize.width + 20
        let triggerHeight = collapsedSize.height + device.hoverTriggerBelowNotch
        let triggerRect = NSRect(
            x: screenFrame.midX - (triggerWidth / 2.0),
            y: screenFrame.maxY - triggerHeight,
            width: triggerWidth + pillExtraRight,
            height: triggerHeight + 6
        )

        if !vm.isExpanded {
            if triggerRect.contains(mouseLoc) {
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                vm.mouseLocation = mouseLoc
                vm.expand()
            }
        } else {
            let expandedSize = device.expandedSize
            let effectiveExpandedHeight = device.expandedHeight(for: vm.selectedTab)
            let keepOpenWidth = expandedSize.width + 20
            let keepOpenHeight = effectiveExpandedHeight + 16
            let keepOpenRect = NSRect(
                x: screenFrame.midX - (keepOpenWidth / 2.0),
                y: screenFrame.maxY - keepOpenHeight,
                width: keepOpenWidth,
                height: keepOpenHeight + 8
            )

            if keepOpenRect.contains(mouseLoc) || vm.isPinned || vm.isTearingOffNote {
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
            } else if collapseWorkItem == nil {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self = self else { return }
                        self.collapseWorkItem = nil
                        NotchViewModel.shared.collapseIfUnpinned()
                    }
                }
                collapseWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
            }
        }
    }
}
