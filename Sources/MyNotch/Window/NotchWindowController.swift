import AppKit
import Combine
import Darwin
import SwiftUI

/// Stage of Sumbul's Hybrid external file drag UX:
/// - `none`: ordinary click or sub-threshold motion (notch stays hidden).
/// - `hintPeek`: file drag started elsewhere on screen -> subtle pitch-black "DROP HERE" chin under the notch.
/// - `expandedDropOverlay`: cursor entered the wide early-approach funnel (~210 pt below top edge) ->
///   full 3-zone Drop Overlay opens well before the cursor can hit macOS's top-edge Mission Control / tiling trigger.
public enum ExternalDragStage: Equatable, Sendable {
    case none
    case hintPeek
    case expandedDropOverlay
}

/// Pure, deterministic geometry & hysteresis rules for Sumbul's Hybrid drag-to-notch funnel.
public enum NotchDragApproachGeometry {
    /// Minimum cursor travel (in points) during an external file drag before showing the subtle top hint chin.
    public static let dragHintMinTravelDistance: CGFloat = 24.0
    /// Vertical distance below the top edge of the screen where the 3-zone Drop Overlay opens early.
    public static let approachHeight: CGFloat = 210.0

    /// Wide early-approach zone below the notch so users drop comfortably at 70–210 pt from the top edge
    /// instead of overshooting into macOS's top-edge Mission Control / Spaces switcher.
    public static func approachRect(for screenFrame: CGRect, expandedWidth: CGFloat) -> CGRect {
        let width = min(screenFrame.width, max(expandedWidth + 120.0, 564.0))
        let height = min(approachHeight, screenFrame.height * 0.28)
        return CGRect(
            x: screenFrame.midX - (width / 2.0),
            y: screenFrame.maxY - height,
            width: width,
            height: height
        )
    }

    /// Slightly larger keep-open zone (hysteresis) while the 3-zone Drop Overlay is already expanded.
    public static func keepExpandedDragRect(for screenFrame: CGRect, expandedSize: CGSize) -> CGRect {
        let width = min(screenFrame.width, max(expandedSize.width + 120.0, 564.0))
        let height = min(expandedSize.height + 52.0, screenFrame.height * 0.36)
        return CGRect(
            x: screenFrame.midX - (width / 2.0),
            y: screenFrame.maxY - height,
            width: width,
            height: height
        )
    }

    public static func evaluateStage(
        mouseLoc: CGPoint,
        dragStartLoc: CGPoint,
        screenFrame: CGRect,
        expandedSize: CGSize,
        currentlyExpandedForDrop: Bool
    ) -> ExternalDragStage {
        if currentlyExpandedForDrop {
            let keepRect = keepExpandedDragRect(for: screenFrame, expandedSize: expandedSize)
            return keepRect.contains(mouseLoc) ? .expandedDropOverlay : .hintPeek
        }

        if approachRect(for: screenFrame, expandedWidth: expandedSize.width).contains(mouseLoc) {
            return .expandedDropOverlay
        }

        let travel = hypot(mouseLoc.x - dragStartLoc.x, mouseLoc.y - dragStartLoc.y)
        return travel >= dragHintMinTravelDistance ? .hintPeek : .none
    }
}

/// Deterministic click action inside the Contextual Music Peek bar (`NotchPanel` local X coordinates).
/// Handling clicks directly on AppKit `.leftMouseDown` guarantees 100% reliable first-click response
/// across the center hardware notch, left artwork/title, waveform, and inline Prev/Play/Next buttons
/// even when Sumbul is not the active application.
public enum MusicPeekClickAction: Equatable, Sendable {
    case expandToMusic
    case previousTrack
    case togglePlayPause
    case nextTrack
}

public enum NotchMusicPeekHitTarget {
    public static func action(
        forLocalX localX: CGFloat,
        canvasWidth: CGFloat,
        actsAsPhysicalNotch: Bool,
        physicalNotchWidth: CGFloat
    ) -> MusicPeekClickAction {
        let controlsLeft: CGFloat
        if actsAsPhysicalNotch {
            let rightWingLeft = (canvasWidth / 2.0) + (physicalNotchWidth / 2.0)
            // Right wing (108pt) centers its 104.6pt inner HStack (5 leading + 66 controls + 4 gap + 4 wave-leading + 15.6 wave + 10 trailing),
            // placing miniTransportControls at rightWingLeft + 1.7 + 5.0 = rightWingLeft + 6.7.
            controlsLeft = rightWingLeft + 6.7
        } else {
            let contentRight = (canvasWidth + MusicNotchPillMetrics.floatingPeekWidth) / 2.0
            // 10pt trailing padding + ~15.6pt waveform + 7pt gap + 66pt controls (19 + 3.5 + 21 + 3.5 + 19)
            controlsLeft = contentRight - 10.0 - 15.6 - 7.0 - 66.0
        }

        let prevMinX = controlsLeft - 3.0
        let prevMaxX = controlsLeft + 20.75
        let playMaxX = controlsLeft + 45.25
        let nextMaxX = controlsLeft + 69.0

        if localX >= prevMinX && localX < prevMaxX {
            return .previousTrack
        }
        if localX >= prevMaxX && localX < playMaxX {
            return .togglePlayPause
        }
        if localX >= playMaxX && localX <= nextMaxX {
            return .nextTrack
        }
        return .expandToMusic
    }
}

/// Pure decision for what state entering the notch hover trigger zone should transition to,
/// based on the user's chosen `NotchActivationMode`:
/// - `.hover`: direct full dashboard expansion immediately on hover (1-stage, no click required).
/// - `.click`: horizontal left/right peek on hover (cat head or Contextual Music Peek), then click to expand full Sumbul.
public enum NotchHoverTransition: Equatable, Sendable {
    case none
    case hoverPill(NotchTab)
    case peek(selectTab: NotchTab?)
    case peekMusic
    case expand(selectTab: NotchTab?)
}

/// Pure collapsed-pill hit-tester for direct clicks on the Agent (left), Timer (right), or Music (center) pills
/// without needing an intermediate peek transition.
public enum NotchCollapsedPillHitTarget {
    public static func targetTab(
        at mouseLoc: CGPoint,
        screenFrame: CGRect,
        notchHalfWidth: CGFloat,
        pillHeight: CGFloat,
        musicPillVisible: Bool,
        musicSideExtension: CGFloat,
        musicPillWidth: CGFloat,
        agentPillVisible: Bool,
        timerPillVisible: Bool,
        agentPillWidth: CGFloat = AgentNotchPill.width,
        timerPillWidth: CGFloat = 78
    ) -> NotchTab? {
        let minY = screenFrame.maxY - (pillHeight + 12.0)
        let maxY = screenFrame.maxY + 2.0
        guard mouseLoc.y >= minY && mouseLoc.y <= maxY else { return nil }

        let musicExtra: CGFloat = musicPillVisible ? musicSideExtension : 0.0
        let padding: CGFloat = 6.0

        if agentPillVisible {
            let centerX = screenFrame.midX - (notchHalfWidth + musicExtra + 8.0 + (agentPillWidth / 2.0))
            let half = (agentPillWidth / 2.0) + padding
            if abs(mouseLoc.x - centerX) <= half {
                return .agents
            }
        }

        if timerPillVisible {
            let centerX = screenFrame.midX + (notchHalfWidth + musicExtra + 8.0 + (timerPillWidth / 2.0))
            let half = (timerPillWidth / 2.0) + padding
            if abs(mouseLoc.x - centerX) <= half {
                return .timer
            }
        }

        if musicPillVisible {
            let half = (musicPillWidth / 2.0) + padding
            if abs(mouseLoc.x - screenFrame.midX) <= half {
                return .music
            }
        }

        return nil
    }
}

public enum NotchActivationRouter {
    public static func hoverTransition(
        activationMode: NotchActivationMode,
        mouseLoc: CGPoint,
        screenFrame: CGRect,
        triggerWidth: CGFloat,
        triggerHeight: CGFloat,
        musicPillVisible: Bool,
        musicSideExtension: CGFloat,
        agentPillVisible: Bool,
        timerPillVisible: Bool,
        agentPillWidth: CGFloat = 92,
        timerPillWidth: CGFloat = 88
    ) -> NotchHoverTransition {
        let musicExtra = musicPillVisible ? musicSideExtension : 0.0
        let pillExtraLeft: CGFloat = (agentPillVisible ? agentPillWidth + 8.0 : 0.0) + musicExtra
        let pillExtraRight: CGFloat = (timerPillVisible ? timerPillWidth : 0.0) + musicExtra
        let triggerRect = CGRect(
            x: screenFrame.midX - (triggerWidth / 2.0) - pillExtraLeft,
            y: screenFrame.maxY - triggerHeight,
            width: triggerWidth + pillExtraRight + pillExtraLeft,
            height: triggerHeight + 6.0
        )
        guard triggerRect.contains(mouseLoc) else { return .none }

        let centerHalf = triggerWidth / 2.0
        let targetTab: NotchTab?
        if agentPillVisible, mouseLoc.x < screenFrame.midX - centerHalf - musicExtra {
            targetTab = .agents
        } else if timerPillVisible, mouseLoc.x > screenFrame.midX + centerHalf + musicExtra {
            targetTab = .timer
        } else {
            targetTab = nil
        }

        switch activationMode {
        case .hover:
            // Direct Hover mode: open the full dashboard immediately without an intermediate peek + click step.
            return .expand(selectTab: targetTab)

        case .click:
            // Keep collapsed side pills (Agents / Timer) rock-steady on hover instead of flickering into cat peek;
            // clicking them directly opens the target tab immediately.
            if let tab = targetTab {
                return .hoverPill(tab)
            }
            if musicPillVisible {
                return .peekMusic
            }
            return .peek(selectTab: nil)
        }
    }
}

public final class NotchPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }
}

/// Pass-through container that also acts as the persistent AppKit `NSDraggingDestination` for the Notch File Shelf.
/// Keeping `NSDraggingDestination` on this permanent wrapper avoids SwiftUI `.onDrop` glitches inside `.nonactivatingPanel`.
@MainActor
private final class NotchHitTestView: NSView {
    var activeHitRectProvider: () -> NSRect = { .zero }
    var dropTargetForPoint: (NSPoint) -> ShelfDropTarget = { _ in .shelf }
    var onPerformDrop: ([URL], ShelfDropTarget) -> Bool = { _, _ in false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard activeHitRectProvider().contains(point) else { return nil }
        return super.hitTest(point) ?? self
    }

    private func canAcceptExternalFileDrag(_ sender: NSDraggingInfo) -> Bool {
        guard DeviceNotchManager.shared.isTabEnabled(.shelf),
              !NotchViewModel.shared.isDraggingShelfItem else {
            return false
        }
        return !extractFileURLs(from: sender.draggingPasteboard).isEmpty
    }

    private func extractFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return objects.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptExternalFileDrag(sender) else { return [] }
        let vm = NotchViewModel.shared
        if vm.selectedTab != .shelf {
            vm.selectedTab = .shelf
        }
        if vm.expansionState != .expanded {
            vm.expand()
        }
        let local = convert(sender.draggingLocation, from: nil)
        let target = dropTargetForPoint(local)
        FileShelfService.shared.isReceivingExternalDrop = true
        FileShelfService.shared.activeDropTarget = target
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptExternalFileDrag(sender) else { return [] }
        let local = convert(sender.draggingLocation, from: nil)
        let target = dropTargetForPoint(local)
        if !FileShelfService.shared.isReceivingExternalDrop {
            FileShelfService.shared.isReceivingExternalDrop = true
        }
        if FileShelfService.shared.activeDropTarget != target {
            FileShelfService.shared.activeDropTarget = target
            if FileConverterSettings.shared.hapticsAndSoundEnabled {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        // Keep the 3-zone drop overlay stable while the user is still dragging inside the early-approach funnel;
        // NotchWindowController handles smooth hysteresis step-back and release cleanup.
        if (NSEvent.pressedMouseButtons & 1) == 0 {
            FileShelfService.shared.endExternalDropPreview()
        }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        canAcceptExternalFileDrag(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard canAcceptExternalFileDrag(sender) else {
            FileShelfService.shared.endExternalDropPreview()
            return false
        }
        let urls = extractFileURLs(from: sender.draggingPasteboard)
        let local = convert(sender.draggingLocation, from: nil)
        let target = FileShelfService.shared.activeDropTarget ?? dropTargetForPoint(local)
        FileShelfService.shared.endExternalDropPreview()
        return onPerformDrop(urls, target)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        if FileShelfService.shared.isReceivingExternalDrop {
            FileShelfService.shared.endExternalDropPreview()
        }
    }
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

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var hoverPollTimer: Timer?
    private var collapseWorkItem: DispatchWorkItem?
    private var ignoreMouseEventsWorkItem: DispatchWorkItem?
    private var heapReliefWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    // Trackpad 2-finger horizontal swipe state
    private var swipeAccumulatedX: CGFloat = 0
    private var swipeLockedForGesture: Bool = false
    private var lastSwipeTriggerTime: TimeInterval = 0
    private var lastHandledPeekClickUptime: TimeInterval = 0

    // Self-contained external Finder drag detection (no Accessibility permission required)
    private var lastConsumedDragChangeCount: Int = NSPasteboard(name: .drag).changeCount
    private var cachedExternalDragChangeCount: Int = -1
    private var cachedExternalDragFileCount: Int = 0
    private var externalDragStartPoint: CGPoint?
    private var dragStepBackWorkItem: DispatchWorkItem?
    private var externalDragReleaseWorkItem: DispatchWorkItem?
    private var isHiddenForFullscreen: Bool = false
    private var lastFullscreenCheckTime: TimeInterval = 0

    private let canvasWidth: CGFloat = 520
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
        notchPanel.collectionBehavior = DeviceNotchManager.shared.notchPanelCollectionBehavior
        notchPanel.sharingType = DeviceNotchManager.shared.windowSharingType
        notchPanel.isOpaque = false
        notchPanel.backgroundColor = .clear
        notchPanel.hasShadow = false
        notchPanel.titleVisibility = .hidden
        notchPanel.titlebarAppearsTransparent = true
        notchPanel.isMovable = false
        notchPanel.acceptsMouseMovedEvents = true
        notchPanel.ignoresMouseEvents = true

        let hitContainer = NotchHitTestView(frame: contentRect)
        hitContainer.autoresizingMask = [.width, .height]
        hitContainer.activeHitRectProvider = { [weak self] in
            self?.activeLocalHitRect() ?? .zero
        }
        hitContainer.dropTargetForPoint = { [weak self] localPoint in
            self?.shelfDropTarget(at: localPoint) ?? .shelf
        }
        hitContainer.onPerformDrop = { [weak self] urls, target in
            self?.handleNotchShelfDrop(urls: urls, target: target) ?? false
        }

        let hostingView = NSHostingView(rootView: NotchRootView())
        hostingView.frame = contentRect
        hostingView.autoresizingMask = [.width, .height]
        hitContainer.addSubview(hostingView)
        notchPanel.contentView = hitContainer

        self.panel = notchPanel
        repositionPanel()
        notchPanel.orderFrontRegardless()

        setupBindings()
        startMouseTracking()
    }

    private func ensureCompanionCursorPanel() -> NSPanel {
        if let existing = companionPanel {
            return existing
        }
        let rect = NSRect(x: 0, y: 0, width: 96, height: 84)
        let cPanel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        cPanel.appearance = NSAppearance(named: .darkAqua)
        cPanel.isFloatingPanel = true
        cPanel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.cursorWindow)) - 1)
        cPanel.collectionBehavior = DeviceNotchManager.shared.notchPanelCollectionBehavior
        cPanel.sharingType = DeviceNotchManager.shared.windowSharingType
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

    public func focusPanel() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
    }

    private func activeLocalHitRect() -> NSRect {
        let vm = NotchViewModel.shared
        let device = DeviceNotchManager.shared
        switch vm.expansionState {
        case .collapsed:
            if let hoveredTab = vm.hoveredCollapsedPill {
                let notchHalfWidth = (device.actsAsPhysicalNotch ? device.physicalNotchSize.width : device.collapsedSize.width) / 2.0
                let musicExtra: CGFloat = (device.isTabEnabled(.music) && MusicPlayerService.shared.isPlaying)
                    ? MusicNotchPillMetrics.sideExtension(for: device)
                    : 0
                let pillHeight: CGFloat = max(device.physicalNotchSize.height, 34) + 6
                let pillWidth: CGFloat = (hoveredTab == .agents ? AgentNotchPill.width : 78) + 12
                let centerX: CGFloat
                if hoveredTab == .agents {
                    centerX = (canvasWidth / 2.0) - (notchHalfWidth + musicExtra + 8.0 + (AgentNotchPill.width / 2.0))
                } else {
                    centerX = (canvasWidth / 2.0) + (notchHalfWidth + musicExtra + 8.0 + 39.0)
                }
                return NSRect(
                    x: centerX - (pillWidth / 2.0),
                    y: canvasHeight - pillHeight,
                    width: pillWidth,
                    height: pillHeight
                )
            }
            return .zero
        case .peek:
            let baseSize: CGSize
            if vm.externalDragHintCount > 0 {
                baseSize = device.dragHintPeekSize
            } else if vm.isMusicPeekMode {
                baseSize = device.musicPeekSize
            } else {
                baseSize = device.peekSize
            }
            let width = baseSize.width + 12
            let height = baseSize.height + 10
            return NSRect(
                x: (canvasWidth - width) / 2.0,
                y: canvasHeight - height,
                width: width,
                height: height
            )
        case .expanded:
            let width = device.expandedSize.width + 8
            let height = device.expandedHeight(for: vm.selectedTab) + 8
            return NSRect(
                x: (canvasWidth - width) / 2.0,
                y: canvasHeight - height,
                width: width,
                height: height
            )
        }
    }

    private func activeScreenHitRect(for panel: NSPanel) -> NSRect {
        let local = activeLocalHitRect()
        guard !local.isEmpty else { return .zero }
        return NSRect(
            x: panel.frame.minX + local.minX,
            y: panel.frame.minY + local.minY,
            width: local.width,
            height: local.height
        )
    }

    /// Maps a local AppKit point inside the `460×360` notch panel onto the 3 Shelf drop pads:
    /// left main zone (`.shelf`), top-right (`.convert`), bottom-right (`.airDrop`).
    private func shelfDropTarget(at localPoint: NSPoint) -> ShelfDropTarget {
        let device = DeviceNotchManager.shared
        let expandedW = device.expandedSize.width
        let expandedH = device.expandedHeight(for: .shelf)
        let notchRight = ((canvasWidth - expandedW) / 2.0) + expandedW
        // Right column is 148pt wide with 14pt right padding and 8pt inter-pad gap
        let rightColumnMinX = notchRight - 14.0 - 148.0 - 4.0
        guard localPoint.x >= rightColumnMinX else {
            return .shelf
        }

        // Split the right column vertically between top (Convert) and bottom (AirDrop).
        // AppKit local Y=0 is at the bottom of canvasHeight; larger Y is closer to the top edge.
        let contentBottom = (canvasHeight - expandedH) + 12.0
        let contentTop = canvasHeight - max(device.physicalNotchSize.height + 6.0, 36.0) - 32.0
        let midY = (contentBottom + contentTop) / 2.0
        return localPoint.y >= midY ? .convert : .airDrop
    }

    private func handleNotchShelfDrop(urls: [URL], target: ShelfDropTarget) -> Bool {
        guard !urls.isEmpty else { return false }
        externalDragReleaseWorkItem?.cancel()
        externalDragReleaseWorkItem = nil
        dragStepBackWorkItem?.cancel()
        dragStepBackWorkItem = nil
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        let dragCount = NSPasteboard(name: .drag).changeCount
        lastConsumedDragChangeCount = dragCount
        cachedExternalDragChangeCount = dragCount
        cachedExternalDragFileCount = 0
        externalDragStartPoint = nil

        let shelf = FileShelfService.shared
        switch target {
        case .shelf:
            let added = shelf.add(urls: urls)
            if added > 0 {
                if FileConverterSettings.shared.hapticsAndSoundEnabled {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    if let sound = NSSound(named: NSSound.Name("Pop")) {
                        sound.volume = 0.40
                        sound.play()
                    }
                }
                shelf.flashStatus(added == 1 ? "Parked 1 item" : "Parked \(added) items")
            }
            return added > 0

        case .convert:
            let vm = NotchViewModel.shared
            vm.selectedTab = .shelf
            vm.expand()
            if FileConverterSettings.shared.hapticsAndSoundEnabled {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            shelf.beginInlineConvert(urls: urls)
            return true

        case .airDrop:
            shelf.airDrop(urls: urls)
            return true
        }
    }

    private func setupBindings() {
        NotchViewModel.shared.$expansionState
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self = self, let panel = self.panel else { return }
                switch state {
                case .expanded:
                    self.ignoreMouseEventsWorkItem?.cancel()
                    self.ignoreMouseEventsWorkItem = nil
                    self.heapReliefWorkItem?.cancel()
                    self.heapReliefWorkItem = nil
                    panel.alphaValue = 1.0
                    panel.ignoresMouseEvents = false
                    panel.orderFrontRegardless()
                    MusicPlayerService.shared.onNotchExpansionChanged(isExpanded: true)

                case .peek:
                    self.ignoreMouseEventsWorkItem?.cancel()
                    self.ignoreMouseEventsWorkItem = nil
                    self.heapReliefWorkItem?.cancel()
                    self.heapReliefWorkItem = nil
                    panel.alphaValue = 1.0
                    panel.ignoresMouseEvents = false
                    panel.orderFrontRegardless()
                    MusicPlayerService.shared.onNotchExpansionChanged(isExpanded: false)

                case .collapsed:
                    FileShelfService.shared.endExternalDropPreview()
                    MusicPlayerService.shared.onNotchExpansionChanged(isExpanded: false)
                    self.ignoreMouseEventsWorkItem?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        MainActor.assumeIsolated {
                            self?.ignoreMouseEventsWorkItem = nil
                            if NotchViewModel.shared.expansionState == .collapsed {
                                self?.panel?.ignoresMouseEvents = true
                            }
                        }
                    }
                    self.ignoreMouseEventsWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
                    self.scheduleHeapRelief()
                }
            }
            .store(in: &cancellables)

        NotchViewModel.shared.$isCompanionAttachedToCursor
            .receive(on: RunLoop.main)
            .sink { [weak self] attached in
                guard let self = self else { return }
                if attached {
                    let cPanel = self.ensureCompanionCursorPanel()
                    self.lastCursorPoint = NSEvent.mouseLocation
                    self.updateCompanionCursorPosition(mouseLoc: self.lastCursorPoint)
                    cPanel.alphaValue = 1.0
                    cPanel.orderFrontRegardless()
                } else {
                    self.resetCompanionMotionState()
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
                self?.refreshFullscreenVisibility(force: true)
            }
            .store(in: &cancellables)

        DeviceNotchManager.shared.$hideFromScreenRecording
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyWindowPrivacyAndSpacePolicies()
            }
            .store(in: &cancellables)

        DeviceNotchManager.shared.$hideInFullscreen
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyWindowPrivacyAndSpacePolicies()
            }
            .store(in: &cancellables)

        DeviceNotchManager.shared.$displayBehavior
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.repositionPanel()
                self?.refreshFullscreenVisibility(force: true)
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshFullscreenVisibility(force: true)
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshFullscreenVisibility(force: true)
            }
            .store(in: &cancellables)
    }

    private func applyWindowPrivacyAndSpacePolicies() {
        let device = DeviceNotchManager.shared
        let sharing = device.windowSharingType
        let behavior = device.notchPanelCollectionBehavior
        panel?.sharingType = sharing
        panel?.collectionBehavior = behavior
        companionPanel?.sharingType = sharing
        companionPanel?.collectionBehavior = behavior
        refreshFullscreenVisibility(force: true)
    }

    private func refreshFullscreenVisibility(force: Bool = false) {
        let device = DeviceNotchManager.shared
        guard device.hideInFullscreen else {
            if isHiddenForFullscreen {
                isHiddenForFullscreen = false
                panel?.alphaValue = 1.0
                panel?.ignoresMouseEvents = (NotchViewModel.shared.expansionState == .collapsed)
                panel?.orderFrontRegardless()
                if NotchViewModel.shared.isCompanionAttachedToCursor {
                    companionPanel?.alphaValue = 1.0
                    companionPanel?.orderFrontRegardless()
                }
            }
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if !force && (now - lastFullscreenCheckTime) < 0.45 {
            return
        }
        lastFullscreenCheckTime = now

        let targetScreen = panel?.screen ?? device.targetScreen()
        let fullscreen = targetScreen.map { device.isFullscreenAppActive(on: $0) } ?? false
        guard fullscreen != isHiddenForFullscreen else { return }

        isHiddenForFullscreen = fullscreen
        if fullscreen {
            collapseWorkItem?.cancel()
            collapseWorkItem = nil
            if !NotchViewModel.shared.isPinned {
                NotchViewModel.shared.collapseIfUnpinned()
            }
            panel?.alphaValue = 0.0
            panel?.ignoresMouseEvents = true
            panel?.orderOut(nil)
            companionPanel?.alphaValue = 0.0
            companionPanel?.orderOut(nil)
        } else {
            panel?.alphaValue = 1.0
            panel?.ignoresMouseEvents = (NotchViewModel.shared.expansionState == .collapsed)
            panel?.orderFrontRegardless()
            if NotchViewModel.shared.isCompanionAttachedToCursor {
                companionPanel?.alphaValue = 1.0
                companionPanel?.orderFrontRegardless()
            }
        }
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

        let targetOrigin = NSPoint(x: mouseLoc.x + 2, y: mouseLoc.y - 82)
        cPanel.setFrameOrigin(targetOrigin)

        let dx = mouseLoc.x - lastCursorPoint.x
        let dy = lastCursorPoint.y - mouseLoc.y
        lastCursorPoint = mouseLoc

        let motion = CompanionMotionState.shared
        let normX = max(-1.0, min(1.0, dx / 18.0))
        let normY = max(-1.0, min(1.0, dy / 18.0))
        let blendedX = motion.cursorLookDirection.x * 0.65 + normX * 0.35
        let blendedY = motion.cursorLookDirection.y * 0.65 + normY * 0.35
        if hypot(blendedX - motion.cursorLookDirection.x, blendedY - motion.cursorLookDirection.y) > 0.03 {
            motion.cursorLookDirection = CGPoint(x: blendedX, y: blendedY)
        }

        updateCompanionWalk(dx: dx, dy: dy)
    }

    /// Advances the Companion's walk cycle by cursor distance and turns it toward the horizontal direction of travel
    private func updateCompanionWalk(dx: CGFloat, dy: CGFloat) {
        let motion = CompanionMotionState.shared
        let distance = hypot(dx, dy)
        guard distance > 0.5 else { return }

        if abs(dx) >= 1.5 {
            let facingRight = dx > 0
            if motion.facingRight != facingRight { motion.facingRight = facingRight }
        }

        // Advance one frame at a time so a fast sweep never skips or strobes through the cycle
        walkDistance += distance
        let now = ProcessInfo.processInfo.systemUptime
        if !motion.isWalking {
            motion.isWalking = true
            walkFrameIndex = 1
            lastWalkFrameTime = now
            motion.walkFrame = walkFrameIndex
            walkDistance = 0
        } else if walkDistance >= strideLength, now - lastWalkFrameTime >= minWalkFrameInterval {
            walkDistance = 0
            lastWalkFrameTime = now
            walkFrameIndex = (walkFrameIndex + 1) % CompanionMotionState.walkFrameCount
            motion.walkFrame = walkFrameIndex
        }

        walkIdleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.walkDistance = 0
                self?.walkFrameIndex = 0
                let motion = CompanionMotionState.shared
                if motion.isWalking { motion.isWalking = false }
                if motion.walkFrame != 0 { motion.walkFrame = 0 }
            }
        }
        walkIdleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
    }

    private func resetCompanionMotionState() {
        walkIdleWorkItem?.cancel()
        walkIdleWorkItem = nil
        walkDistance = 0
        walkFrameIndex = 0
        CompanionMotionState.shared.resetMotion()
    }

    private func handlePeekClick(atLocalX localX: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastHandledPeekClickUptime >= 0.08 else { return }
        lastHandledPeekClickUptime = now

        collapseWorkItem?.cancel()
        collapseWorkItem = nil

        let vm = NotchViewModel.shared
        guard vm.expansionState == .peek, vm.externalDragHintCount == 0 else { return }

        if vm.isMusicPeekMode {
            let device = DeviceNotchManager.shared
            let hitAction = NotchMusicPeekHitTarget.action(
                forLocalX: localX,
                canvasWidth: canvasWidth,
                actsAsPhysicalNotch: device.actsAsPhysicalNotch,
                physicalNotchWidth: device.physicalNotchSize.width
            )
            switch hitAction {
            case .previousTrack:
                MusicPlayerService.shared.previousTrack()
            case .togglePlayPause:
                MusicPlayerService.shared.togglePlayPause()
            case .nextTrack:
                MusicPlayerService.shared.nextTrack()
            case .expandToMusic:
                vm.selectedTab = .music
                vm.expand()
                if let panel = panel {
                    NSApp.activate(ignoringOtherApps: true)
                    panel.makeKey()
                }
            }
        } else {
            vm.expand()
            if let panel = panel {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKey()
            }
        }
    }

    @discardableResult
    private func handleCollapsedPillClick(at mouseLoc: CGPoint) -> Bool {
        guard let panel = panel else { return false }
        let vm = NotchViewModel.shared
        guard vm.expansionState == .collapsed else { return false }

        let device = DeviceNotchManager.shared
        let musicPillVisible = device.isTabEnabled(.music) && MusicPlayerService.shared.isPlaying
        let timerPillVisible = device.isTabEnabled(.timer) && TimerStopwatchService.shared.isAnyActive
        let agentPillVisible = device.isTabEnabled(.agents) && AgentMonitorService.shared.pillSession != nil
        guard musicPillVisible || timerPillVisible || agentPillVisible else { return false }

        let notchHalfWidth = (device.actsAsPhysicalNotch ? device.physicalNotchSize.width : device.collapsedSize.width) / 2.0
        let musicPillWidth: CGFloat = device.actsAsPhysicalNotch
            ? (device.physicalNotchSize.width + (MusicNotchPillMetrics.wingWidth * 2.0))
            : MusicNotchPillMetrics.floatingPillWidth
        let pillHeight: CGFloat = device.actsAsPhysicalNotch
            ? max(device.physicalNotchSize.height, 32)
            : MusicNotchPillMetrics.floatingPillHeight
        let screenFrame = (panel.screen ?? device.targetScreen())?.frame ?? panel.frame

        guard let targetTab = NotchCollapsedPillHitTarget.targetTab(
            at: mouseLoc,
            screenFrame: screenFrame,
            notchHalfWidth: notchHalfWidth,
            pillHeight: pillHeight,
            musicPillVisible: musicPillVisible,
            musicSideExtension: MusicNotchPillMetrics.sideExtension(for: device),
            musicPillWidth: musicPillWidth,
            agentPillVisible: agentPillVisible,
            timerPillVisible: timerPillVisible
        ) else {
            return false
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastHandledPeekClickUptime >= 0.08 else { return true }
        lastHandledPeekClickUptime = now

        ignoreMouseEventsWorkItem?.cancel()
        ignoreMouseEventsWorkItem = nil
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        vm.hoveredCollapsedPill = nil
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        vm.selectedTab = targetTab
        vm.expand()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        return true
    }

    private func handleGlobalLeftMouseDown() {
        guard let panel = panel else { return }
        let mouseLoc = NSEvent.mouseLocation
        let vm = NotchViewModel.shared

        if vm.expansionState == .peek, vm.externalDragHintCount == 0 {
            let hitScreenRect = activeScreenHitRect(for: panel)
            guard hitScreenRect.contains(mouseLoc) else { return }
            handlePeekClick(atLocalX: mouseLoc.x - panel.frame.minX)
            return
        }

        // Direct click on collapsed Agent, Timer, or Music pills without intermediate cat-peek flicker
        _ = handleCollapsedPillClick(at: mouseLoc)
    }

    private func startMouseTracking() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseDown {
                    self?.handleGlobalLeftMouseDown()
                } else if event.type == .leftMouseUp {
                    self?.handleExternalDragMouseUp()
                } else if event.type == .scrollWheel {
                    self?.handleScrollWheelSwipe(event)
                } else {
                    self?.evaluateMouseLocation()
                }
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .scrollWheel]) { [weak self] event in
            var swallowEvent = false
            MainActor.assumeIsolated {
                if event.type == .leftMouseUp {
                    self?.handleExternalDragMouseUp()
                    return
                }
                // Only activate and focus the notch panel when the click actually targets the notch panel,
                // never stealing focus from standalone Settings, Onboarding, Floating Notes, or system sheets.
                if event.type == .leftMouseDown,
                   let panel = self?.panel,
                   event.window === panel {
                    let vm = NotchViewModel.shared
                    if vm.expansionState == .collapsed {
                        if self?.handleCollapsedPillClick(at: NSEvent.mouseLocation) == true {
                            swallowEvent = true
                        }
                    } else if vm.expansionState == .peek {
                        self?.handlePeekClick(atLocalX: event.locationInWindow.x)
                        // Consume the click so it never double-fires SwiftUI controls or taps a newly mounted dashboard button
                        swallowEvent = true
                    } else if vm.expansionState == .expanded {
                        NSApp.activate(ignoringOtherApps: true)
                        panel.makeKey()
                    }
                }
                if !swallowEvent {
                    if event.type == .scrollWheel {
                        self?.handleScrollWheelSwipe(event)
                    } else {
                        self?.evaluateMouseLocation()
                    }
                }
            }
            return swallowEvent ? nil : event
        }

        // Low-frequency fallback timer (4 Hz with tolerance) instead of 25 Hz
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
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
        guard let screen = panel?.screen ?? NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main else {
            return
        }
        let device = DeviceNotchManager.shared
        let expandedSize = device.expandedSize
        let effectiveHeight = device.expandedHeight(for: vm.selectedTab)
        let notchRect = NSRect(
            x: screen.frame.midX - (expandedSize.width / 2.0) - 16,
            y: screen.frame.maxY - effectiveHeight - 16,
            width: expandedSize.width + 32,
            height: effectiveHeight + 24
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
        let width = device.expandedSize.width
        let height = device.expandedHeight(for: NotchViewModel.shared.selectedTab)
        return NSRect(
            x: screen.frame.midX - (width / 2.0),
            y: screen.frame.maxY - height,
            width: width,
            height: height
        )
    }

    /// Called when a note or shelf drag ends: restore full opacity and re-run the hover check cleanly
    public func notchDragEnded() {
        panel?.alphaValue = 1.0
        lastEvaluatedMouseLoc = .zero
        evaluateMouseLocation()
    }

    private func evaluateMouseLocation() {
        let vm = NotchViewModel.shared
        let shelf = FileShelfService.shared

        // Fallback safety guard (runs even when cursor is stationary via 4 Hz timer):
        // if the mouse button was released without hitting our mouseUp monitor, clean up external drag state.
        let leftButtonDown = (NSEvent.pressedMouseButtons & 1) != 0
        if !leftButtonDown && (shelf.isReceivingExternalDrop || shelf.isExternalDragHintActive || vm.externalDragHintCount > 0) {
            handleExternalDragMouseUp()
        }

        let mouseLoc = NSEvent.mouseLocation
        guard mouseLoc != lastEvaluatedMouseLoc else { return }
        lastEvaluatedMouseLoc = mouseLoc

        let motion = CompanionMotionState.shared

        // Only publish cursor coordinates to SwiftUI when the Home Companion card or Peeking Cat is visible
        let wantsCompanionLook = (vm.expansionState == .expanded && vm.selectedTab == .home && !vm.isCompanionAttachedToCursor)
            || (vm.expansionState == .peek && vm.isPeekCatVisible)
        if wantsCompanionLook {
            if hypot(mouseLoc.x - motion.mouseLocation.x, mouseLoc.y - motion.mouseLocation.y) >= 2.0 {
                motion.mouseLocation = mouseLoc
            }
        }

        if vm.isCompanionAttachedToCursor {
            updateCompanionCursorPosition(mouseLoc: mouseLoc)
        }

        let device = DeviceNotchManager.shared
        if device.hideInFullscreen {
            refreshFullscreenVisibility()
            if isHiddenForFullscreen {
                return
            }
        }

        guard let cursorScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main else {
            return
        }

        // Option 1 Hybrid External File Drag UX:
        // Stage 1 (anywhere on screen, travel >= 24 pt): subtle pitch-black "DROP HERE" chin beneath the notch.
        // Stage 2 (early approach <= 210 pt below top edge): opens full 3-zone Drop Overlay well before macOS top-edge Mission Control.
        if leftButtonDown, handleExternalFileDragIfActive(mouseLoc: mouseLoc, cursorScreen: cursorScreen) {
            return
        }

        let effectiveScreen: NSScreen
        if device.displayBehavior == .builtInNotchOnly, let pinnedScreen = device.builtInScreen() {
            if let panelScreen = panel?.screen, panelScreen != pinnedScreen {
                repositionPanel(on: pinnedScreen)
            }
            effectiveScreen = pinnedScreen
            // Pointer is on an external monitor while Sumbul is locked to the built-in display:
            // never trigger hover/peek from an external monitor; let open states fall through
            // so keepOpen/pin/drag rules handle collapse gracefully.
            if cursorScreen != pinnedScreen && vm.expansionState == .collapsed {
                return
            }
        } else {
            if vm.expansionState == .collapsed, let panelScreen = panel?.screen, panelScreen != cursorScreen {
                repositionPanel(on: cursorScreen)
            }
            effectiveScreen = vm.expansionState != .collapsed ? (panel?.screen ?? cursorScreen) : cursorScreen
        }

        let activeScreen = effectiveScreen
        let screenFrame = activeScreen.frame

        let collapsedSize = device.collapsedSize
        let musicPillVisible = device.isTabEnabled(.music) && MusicPlayerService.shared.isPlaying
        let musicExtraSide: CGFloat = musicPillVisible ? MusicNotchPillMetrics.sideExtension(for: device) : 0
        let timerPillVisible = device.isTabEnabled(.timer) && TimerStopwatchService.shared.isAnyActive
        let agentPillVisible = device.isTabEnabled(.agents) && AgentMonitorService.shared.pillSession != nil
        let triggerWidth = collapsedSize.width + 20
        let triggerHeight = collapsedSize.height + device.hoverTriggerBelowNotch

        switch vm.expansionState {
        case .collapsed:
            let transition = NotchActivationRouter.hoverTransition(
                activationMode: device.activationMode,
                mouseLoc: mouseLoc,
                screenFrame: screenFrame,
                triggerWidth: triggerWidth,
                triggerHeight: triggerHeight,
                musicPillVisible: musicPillVisible,
                musicSideExtension: musicExtraSide,
                agentPillVisible: agentPillVisible,
                timerPillVisible: timerPillVisible,
                agentPillWidth: AgentNotchPill.width
            )

            switch transition {
            case .none:
                if vm.hoveredCollapsedPill != nil {
                    vm.hoveredCollapsedPill = nil
                    panel?.ignoresMouseEvents = true
                }

            case .hoverPill(let tab):
                ignoreMouseEventsWorkItem?.cancel()
                ignoreMouseEventsWorkItem = nil
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                if vm.hoveredCollapsedPill != tab {
                    vm.hoveredCollapsedPill = tab
                }
                panel?.ignoresMouseEvents = false
                panel?.orderFrontRegardless()

            case .peek(let selectTab):
                ignoreMouseEventsWorkItem?.cancel()
                ignoreMouseEventsWorkItem = nil
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                panel?.ignoresMouseEvents = false
                panel?.orderFrontRegardless()
                motion.mouseLocation = mouseLoc
                if let tab = selectTab {
                    vm.selectedTab = tab
                }
                vm.peek()

            case .peekMusic:
                ignoreMouseEventsWorkItem?.cancel()
                ignoreMouseEventsWorkItem = nil
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                panel?.ignoresMouseEvents = false
                panel?.orderFrontRegardless()
                motion.mouseLocation = mouseLoc
                // Contextual Music Peek: keep album art & waveform in place and morph into inline mini controls
                vm.peekForMusic()

            case .expand(let selectTab):
                ignoreMouseEventsWorkItem?.cancel()
                ignoreMouseEventsWorkItem = nil
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                panel?.ignoresMouseEvents = false
                panel?.orderFrontRegardless()
                motion.mouseLocation = mouseLoc
                if let tab = selectTab {
                    vm.selectedTab = tab
                }
                // Direct Hover mode: open the full Sumbul dashboard immediately without an intermediate peek + click
                vm.expand()
            }

        case .peek:
            let peekSize: CGSize
            if vm.externalDragHintCount > 0 {
                peekSize = device.dragHintPeekSize
            } else if vm.isMusicPeekMode {
                peekSize = device.musicPeekSize
            } else {
                peekSize = device.peekSize
            }
            let keepPeekWidth = peekSize.width + 20
            let keepPeekHeight = peekSize.height + (vm.isMusicPeekMode ? 22 : 16)
            let keepPeekRect = NSRect(
                x: screenFrame.midX - (keepPeekWidth / 2.0),
                y: screenFrame.maxY - keepPeekHeight,
                width: keepPeekWidth,
                height: keepPeekHeight + 8
            )

            if keepPeekRect.contains(mouseLoc) || vm.isPinned {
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
            }

        case .expanded:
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

            // Gently fade the notch panel while dragging a parked Shelf file out to another app underneath
            if vm.isDraggingShelfItem {
                let targetAlpha: CGFloat = keepOpenRect.contains(mouseLoc) ? 1.0 : 0.22
                if let panel, abs(panel.alphaValue - targetAlpha) > 0.05 {
                    panel.animator().alphaValue = targetAlpha
                }
            } else if let panel, panel.alphaValue < 0.99 {
                panel.alphaValue = 1.0
            }

            let keepOpenForConvert = (vm.selectedTab == .shelf && shelf.isConvertPanelActive)

            if keepOpenRect.contains(mouseLoc)
                || vm.isPinned
                || vm.isTearingOffNote
                || vm.isDraggingShelfItem
                || keepOpenForConvert {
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

    /// Cached O(1) count of active external file URLs on `NSPasteboard(name: .drag)` (zero Accessibility required).
    private func activeExternalDragFileCount() -> Int {
        guard (NSEvent.pressedMouseButtons & 1) != 0 else { return 0 }
        let pb = NSPasteboard(name: .drag)
        let count = pb.changeCount
        guard count != lastConsumedDragChangeCount else { return 0 }
        if count == cachedExternalDragChangeCount {
            return cachedExternalDragFileCount
        }
        let objects = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        let validCount = objects.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }.count
        cachedExternalDragChangeCount = count
        cachedExternalDragFileCount = validCount
        return validCount
    }

    /// Runs Option 1 Hybrid Drag UX:
    /// - Stage 1 (`.hintPeek`): shows the subtle pitch-black `"DROP HERE"` chin as soon as a file drag moves >= 24 pt anywhere on screen.
    /// - Stage 2 (`.expandedDropOverlay`): opens the 3-zone Drop Overlay early at ~210 pt below the top edge so the user never overshoots into macOS Mission Control.
    private func handleExternalFileDragIfActive(mouseLoc: CGPoint, cursorScreen: NSScreen) -> Bool {
        let vm = NotchViewModel.shared
        guard !isHiddenForFullscreen else { return false }
        guard !vm.isTearingOffNote, !vm.isDraggingShelfItem else { return false }
        guard DeviceNotchManager.shared.isTabEnabled(.shelf) else { return false }

        let dragCount = activeExternalDragFileCount()
        guard dragCount > 0 else { return false }

        let shelf = FileShelfService.shared
        let device = DeviceNotchManager.shared
        if device.displayBehavior == .builtInNotchOnly,
           let pinnedScreen = device.builtInScreen(),
           cursorScreen != pinnedScreen {
            return false
        }

        externalDragReleaseWorkItem?.cancel()
        externalDragReleaseWorkItem = nil
        collapseWorkItem?.cancel()
        collapseWorkItem = nil

        if externalDragStartPoint == nil {
            externalDragStartPoint = mouseLoc
        }

        // Follow the cursor across displays while collapsed or showing the Stage-1 drag hint
        if vm.expansionState != .expanded || !shelf.isReceivingExternalDrop,
           let panelScreen = panel?.screen,
           panelScreen != cursorScreen {
            repositionPanel(on: cursorScreen)
        }

        let targetScreen = (vm.expansionState == .expanded && shelf.isReceivingExternalDrop)
            ? (panel?.screen ?? cursorScreen)
            : cursorScreen

        let stage = NotchDragApproachGeometry.evaluateStage(
            mouseLoc: mouseLoc,
            dragStartLoc: externalDragStartPoint ?? mouseLoc,
            screenFrame: targetScreen.frame,
            expandedSize: device.expandedSize,
            currentlyExpandedForDrop: (vm.expansionState == .expanded && shelf.isReceivingExternalDrop)
        )

        switch stage {
        case .none:
            return false

        case .hintPeek:
            if vm.expansionState == .expanded {
                // If already expanded for drop and user dragged far back down below the hysteresis zone,
                // wait a short grace beat before stepping smoothly back down to the Stage-1 hint chin.
                if shelf.isReceivingExternalDrop && !vm.isPinned {
                    if dragStepBackWorkItem == nil {
                        let work = DispatchWorkItem { [weak self] in
                            MainActor.assumeIsolated {
                                guard let self else { return }
                                self.dragStepBackWorkItem = nil
                                guard (NSEvent.pressedMouseButtons & 1) != 0,
                                      self.activeExternalDragFileCount() > 0 else { return }
                                FileShelfService.shared.beginExternalDragHint(itemCount: dragCount)
                                NotchViewModel.shared.peekForExternalDrag(itemCount: dragCount)
                            }
                        }
                        dragStepBackWorkItem = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
                    }
                    return true
                }
                // If already expanded (e.g. pinned dashboard), leave it open instead of shrinking to a hint
                return false
            }

            dragStepBackWorkItem?.cancel()
            dragStepBackWorkItem = nil
            shelf.beginExternalDragHint(itemCount: dragCount)
            vm.peekForExternalDrag(itemCount: dragCount)
            return true

        case .expandedDropOverlay:
            dragStepBackWorkItem?.cancel()
            dragStepBackWorkItem = nil
            if vm.selectedTab != .shelf {
                vm.selectedTab = .shelf
            }
            shelf.beginExternalDropPreview(itemCount: dragCount)
            vm.expand()

            // Live target highlight on frame 1 even before AppKit delivers `draggingUpdated`
            if let panel = panel {
                let localPoint = panel.convertPoint(fromScreen: mouseLoc)
                if activeLocalHitRect().contains(localPoint) {
                    let target = shelfDropTarget(at: localPoint)
                    if shelf.activeDropTarget != target {
                        shelf.activeDropTarget = target
                    }
                }
            }
            return true
        }
    }

    /// Cleans up external file drag state after mouse release without racing AppKit's `performDragOperation`.
    private func handleExternalDragMouseUp() {
        let dragCount = NSPasteboard(name: .drag).changeCount
        lastConsumedDragChangeCount = dragCount
        cachedExternalDragChangeCount = dragCount
        cachedExternalDragFileCount = 0
        externalDragStartPoint = nil
        dragStepBackWorkItem?.cancel()
        dragStepBackWorkItem = nil

        let vm = NotchViewModel.shared
        let shelf = FileShelfService.shared

        if vm.expansionState == .peek && (vm.externalDragHintCount > 0 || shelf.isExternalDragHintActive) {
            shelf.endExternalDropPreview()
            vm.collapseIfUnpinned()
            return
        }

        if shelf.isReceivingExternalDrop {
            // Defer release cleanup briefly so AppKit's `performDragOperation` always wins if the drop landed on the notch.
            externalDragReleaseWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.externalDragReleaseWorkItem = nil
                    let currentShelf = FileShelfService.shared
                    if currentShelf.isReceivingExternalDrop {
                        currentShelf.endExternalDropPreview()
                        if !currentShelf.isConvertPanelActive {
                            NotchViewModel.shared.collapseIfUnpinned()
                        }
                    }
                }
            }
            externalDragReleaseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }
    }
}
