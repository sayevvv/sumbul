import AppKit
import Combine
import SwiftUI

/// Shared navigation model so AppKit keyboard shortcuts (`Return` for Next/Finish, `⌘1`–`⌘3`) stay in sync with SwiftUI.
@MainActor
public final class OnboardingNavigationModel: ObservableObject {
    @Published public var step: OnboardingStep

    public init(step: OnboardingStep = .welcome) {
        self.step = step
    }

    public func advanceOrFinish(onFinish: () -> Void) {
        if let next = OnboardingStep(rawValue: step.rawValue + 1) {
            step = next
        } else {
            onFinish()
        }
    }

    public func stepBack() {
        if let prev = OnboardingStep(rawValue: step.rawValue - 1) {
            step = prev
        }
    }

    /// Maps `⌘1`..`⌘3` digit keys to Onboarding steps.
    public static func step(forShortcutKey key: String) -> OnboardingStep? {
        switch key {
        case "1": return .welcome
        case "2": return .permissions
        case "3": return .ready
        default: return nil
        }
    }
}

/// Standalone floating modal panel for first-launch Onboarding.
public final class OnboardingIslandPanel: NSPanel {
    public var onDismissRequest: (() -> Void)?
    public var onAdvanceRequest: (() -> Void)?
    public var onSelectStep: ((OnboardingStep) -> Void)?

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func cancelOperation(_ sender: Any?) {
        onDismissRequest?()
    }

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 { // Escape
            onDismissRequest?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76), flags.isEmpty { // Return / Numpad Enter
            onAdvanceRequest?()
            return
        }
        super.keyDown(with: event)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            if key == "w" {
                onDismissRequest?()
                return true
            }
            if let targetStep = OnboardingNavigationModel.step(forShortcutKey: key) {
                onSelectStep?(targetStep)
                return true
            }
        }
        if (event.keyCode == 36 || event.keyCode == 76), flags.isEmpty {
            onAdvanceRequest?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Manages the first-launch Onboarding Island window.
@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    public static let shared = OnboardingWindowController()

    private var panel: OnboardingIslandPanel?
    private let navigationModel = OnboardingNavigationModel()
    private var sharingCancellable: AnyCancellable?
    private var completionHandler: (() -> Void)?
    private let windowSize = CGSize(width: 512, height: 432)

    private override init() {
        super.init()
        sharingCancellable = DeviceNotchManager.shared.$hideFromScreenRecording
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.panel?.sharingType = DeviceNotchManager.shared.windowSharingType
            }
    }

    public var isVisible: Bool {
        panel?.isVisible == true
    }

    public func show(isReplay: Bool = false, onComplete: (() -> Void)? = nil) {
        if let existing = panel {
            if isReplay {
                navigationModel.step = .welcome
            }
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        self.completionHandler = onComplete
        navigationModel.step = .welcome

        let rect = NSRect(origin: .zero, size: windowSize)
        let newPanel = OnboardingIslandPanel(
            contentRect: rect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.appearance = NSAppearance(named: .darkAqua)
        newPanel.isFloatingPanel = false
        newPanel.level = .normal
        newPanel.collectionBehavior = [.moveToActiveSpace]
        newPanel.sharingType = DeviceNotchManager.shared.windowSharingType
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isReleasedWhenClosed = false
        newPanel.hidesOnDeactivate = false
        newPanel.delegate = self
        newPanel.onDismissRequest = { [weak self] in
            self?.finishOnboarding()
        }
        newPanel.onAdvanceRequest = { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                self.navigationModel.advanceOrFinish {
                    self.finishOnboarding()
                }
            }
        }
        newPanel.onSelectStep = { [weak self] targetStep in
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                self?.navigationModel.step = targetStep
            }
        }

        let rootView = OnboardingIslandView(
            initialStep: .welcome,
            navigationModel: navigationModel
        ) { [weak self] in
            self?.finishOnboarding()
        }
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.frame = rect
        host.autoresizingMask = [.width, .height]
        newPanel.contentView = host

        centerOnActiveScreen(newPanel)
        self.panel = newPanel

        PermissionService.shared.beginLiveMonitoring()

        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
    }

    public func finishOnboarding() {
        PermissionService.shared.markOnboardingCompleted()
        let callback = completionHandler
        completionHandler = nil
        closePanelOnly()
        callback?()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closedPanel = notification.object as? OnboardingIslandPanel, closedPanel === panel else { return }
        PermissionService.shared.markOnboardingCompleted()
        let callback = completionHandler
        completionHandler = nil
        self.panel = nil
        closedPanel.delegate = nil
        closedPanel.onDismissRequest = nil
        closedPanel.onAdvanceRequest = nil
        closedPanel.onSelectStep = nil
        closedPanel.contentView = nil
        PermissionService.shared.endLiveMonitoring()
        callback?()
    }

    private func closePanelOnly() {
        guard let existing = panel else { return }
        self.panel = nil
        existing.delegate = nil
        existing.onDismissRequest = nil
        existing.onAdvanceRequest = nil
        existing.onSelectStep = nil
        existing.orderOut(nil)
        existing.contentView = nil
        existing.close()
        PermissionService.shared.endLiveMonitoring()
    }

    private func centerOnActiveScreen(_ targetPanel: NSPanel) {
        let screen = DeviceNotchManager.shared.targetScreen() ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = NSPoint(
            x: round(visible.midX - windowSize.width / 2.0),
            y: round(visible.midY - windowSize.height / 2.0 + 18)
        )
        targetPanel.setFrame(NSRect(origin: origin, size: windowSize), display: true)
    }
}
