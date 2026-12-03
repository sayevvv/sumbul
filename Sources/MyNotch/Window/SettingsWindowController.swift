import AppKit
import Combine
import SwiftUI

/// Shared navigation model so AppKit keyboard shortcuts (`⌘1`–`⌘4`) stay in sync with SwiftUI tabs.
@MainActor
public final class SettingsNavigationModel: ObservableObject {
    @Published public var selectedSection: SettingsSection

    public init(selectedSection: SettingsSection = .general) {
        self.selectedSection = selectedSection
    }

    /// Maps `⌘1`..`⌘4` digit keys to the corresponding `SettingsSection`.
    public static func section(forShortcutKey key: String) -> SettingsSection? {
        switch key {
        case "1": return .general
        case "2": return .appearance
        case "3": return .privacy
        case "4": return .permissions
        default: return nil
        }
    }
}

/// Standalone floating modal panel for the Settings Island (separate from the notch dock).
public final class SettingsIslandPanel: NSPanel {
    public var onDismissRequest: (() -> Void)?
    public var onSelectSection: ((SettingsSection) -> Void)?

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func cancelOperation(_ sender: Any?) {
        onDismissRequest?()
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onDismissRequest?()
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
            if let section = SettingsNavigationModel.section(forShortcutKey: key) {
                onSelectSection?(section)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Manages the standalone Settings Island window opened from the top-right macOS menu bar icon.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    public static let shared = SettingsWindowController()

    private var panel: SettingsIslandPanel?
    private let navigationModel = SettingsNavigationModel()
    private var sharingCancellable: AnyCancellable?
    private let windowSize = CGSize(width: 560, height: 648)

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

    public func show(section: SettingsSection = .general) {
        navigationModel.selectedSection = section
        if let existing = panel {
            if !existing.isVisible {
                centerOnActiveScreen(existing)
            }
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let rect = NSRect(origin: .zero, size: windowSize)
        let newPanel = SettingsIslandPanel(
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
            self?.close()
        }
        newPanel.onSelectSection = { [weak self] target in
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                self?.navigationModel.selectedSection = target
            }
        }

        installContent(on: newPanel, section: section)
        centerOnActiveScreen(newPanel)

        self.panel = newPanel
        PermissionService.shared.beginLiveMonitoring()

        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
    }

    public func toggle() {
        if isVisible {
            close()
        } else {
            show()
        }
    }

    public func close() {
        guard let existing = panel else { return }
        self.panel = nil
        existing.delegate = nil
        existing.onDismissRequest = nil
        existing.onSelectSection = nil
        existing.orderOut(nil)
        existing.contentView = nil
        existing.close()
        PermissionService.shared.endLiveMonitoring()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closedPanel = notification.object as? SettingsIslandPanel, closedPanel === panel else { return }
        self.panel = nil
        closedPanel.delegate = nil
        closedPanel.onDismissRequest = nil
        closedPanel.onSelectSection = nil
        closedPanel.contentView = nil
        PermissionService.shared.endLiveMonitoring()
    }

    private func installContent(on targetPanel: SettingsIslandPanel, section: SettingsSection) {
        navigationModel.selectedSection = section
        let rootView = SettingsIslandView(
            initialSection: section,
            navigationModel: navigationModel,
            onClose: { [weak self] in
                self?.close()
            },
            onOpenOnboarding: { [weak self] in
                self?.close()
                OnboardingWindowController.shared.show(isReplay: true)
            }
        )
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: windowSize)
        host.autoresizingMask = [.width, .height]
        targetPanel.contentView = host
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
