import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var pinMenuItem: NSMenuItem?
    private var companionMenuItem: NSMenuItem?
    private var localShortcutMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--dump-agents") {
            AgentMonitorService.dumpToStandardOutput()
            exit(0)
        }
        NSApp.setActivationPolicy(.accessory)
        LegacyDataMigration.runIfNeeded()

        setupMenuBarExtra()
        installAppShortcuts()
        NotchWindowController.shared.setupAndShow()
        NotchViewModel.shared.notifyLifecycleStateChanged()
        FloatingNotesController.shared.start()

        if PermissionService.shared.shouldShowOnboardingOnLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                OnboardingWindowController.shared.show(isReplay: false) {
                    self?.playInitialNotchReveal()
                }
            }
        } else {
            playInitialNotchReveal()
            if AppLocationService.shared.needsMoveToApplications {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    AppLocationService.shared.promptIfNeededAfterOnboarding()
                }
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !OnboardingWindowController.shared.isVisible {
            NotchViewModel.shared.expand()
        }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let monitor = localShortcutMonitor {
            NSEvent.removeMonitor(monitor)
            localShortcutMonitor = nil
        }
        FloatingNotesController.shared.syncFramesNow()
        NotesStore.shared.flush()
        FileShelfService.shared.flush()
    }

    private func playInitialNotchReveal() {
        // Brief initial horizontal peek + delayed peeking cat paw greeting on launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            NotchViewModel.shared.peek()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                if NotchViewModel.shared.expansionState == .peek {
                    NotchViewModel.shared.collapseIfUnpinned()
                }
            }
        }
    }

    private func installAppShortcuts() {
        localShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, event.charactersIgnoringModifiers == "," {
                MainActor.assumeIsolated {
                    SettingsWindowController.shared.show()
                }
                return nil
            }

            // Keyboard selection, Convert dismiss, batch actions & Esc close when focused inside the Notch panel
            if event.window is NotchPanel {
                var handled = false
                MainActor.assumeIsolated {
                    let vm = NotchViewModel.shared
                    guard vm.expansionState == .expanded else { return }
                    let shelf = FileShelfService.shared

                    if event.keyCode == 53 { // Escape
                        if vm.selectedTab == .shelf, shelf.isConvertPanelActive && !shelf.isConverting {
                            shelf.dismissInlineConvert()
                            handled = true
                        } else if vm.selectedTab == .shelf, shelf.isSelectionMode {
                            shelf.exitSelectionMode()
                            handled = true
                        } else if !(vm.selectedTab == .shelf && shelf.isConverting) {
                            vm.collapseIfUnpinned()
                            handled = true
                        }
                        return
                    }

                    guard vm.selectedTab == .shelf, !shelf.isConvertPanelActive else { return }
                    let key = event.charactersIgnoringModifiers?.lowercased()
                    if flags == .command, key == "a", !shelf.items.isEmpty {
                        shelf.selectAll()
                        handled = true
                    } else if flags == .command, key == "c", shelf.hasSelection {
                        shelf.copyFiles(urls: shelf.selectedURLs)
                        handled = true
                    } else if (event.keyCode == 51 || event.keyCode == 117), flags.isEmpty, shelf.hasSelection { // Delete / Forward Delete
                        shelf.removeSelected()
                        handled = true
                    }
                }
                if handled { return nil }
            }

            return event
        }
    }

    private func setupMenuBarExtra() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = MenuBarPixelCatIcon.makeTemplateImage()
            button.toolTip = "Sumbul"
        }

        let menu = NSMenu()
        menu.delegate = self

        let toggleItem = NSMenuItem(title: "Toggle Notch", action: #selector(toggleNotch), keyEquivalent: "n")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let pinItem = NSMenuItem(title: "Pin / Unpin", action: #selector(togglePin), keyEquivalent: "p")
        pinItem.target = self
        menu.addItem(pinItem)
        self.pinMenuItem = pinItem

        let companionItem = NSMenuItem(title: "Attach Companion to Cursor", action: #selector(toggleCompanion), keyEquivalent: "")
        companionItem.target = self
        menu.addItem(companionItem)
        self.companionMenuItem = companionItem

        menu.addItem(.separator())

        let convertFileItem = NSMenuItem(title: "Convert File…", action: #selector(openFileConverterPicker), keyEquivalent: "k")
        convertFileItem.target = self
        menu.addItem(convertFileItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let onboardingItem = NSMenuItem(title: "Welcome & Setup…", action: #selector(openOnboarding), keyEquivalent: "")
        onboardingItem.target = self
        menu.addItem(onboardingItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Sumbul", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        let vm = NotchViewModel.shared
        pinMenuItem?.title = vm.isPinned ? "Unpin Notch" : "Pin Notch Open"
        pinMenuItem?.state = vm.isPinned ? .on : .off
        companionMenuItem?.title = vm.isCompanionAttachedToCursor ? "Recall Companion to Notch" : "Attach Companion to Cursor"
        companionMenuItem?.state = vm.isCompanionAttachedToCursor ? .on : .off
    }

    @objc private func toggleNotch() {
        let vm = NotchViewModel.shared
        if vm.isExpanded {
            vm.isPinned = false
            vm.collapseIfUnpinned()
        } else {
            vm.isPinned = true
            vm.expand()
            NotchWindowController.shared.focusPanel()
        }
    }

    @objc private func togglePin() {
        let vm = NotchViewModel.shared
        vm.isPinned.toggle()
        if vm.isPinned {
            vm.expand()
        }
    }

    @objc private func toggleCompanion() {
        NotchViewModel.shared.isCompanionAttachedToCursor.toggle()
    }

    @objc private func openFileConverterPicker() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Convert File with Sumbul"
        panel.prompt = "Choose Format"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let vm = NotchViewModel.shared
        vm.selectedTab = .shelf
        FileShelfService.shared.beginInlineConvert(urls: panel.urls)
        vm.expand()
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    @objc private func openOnboarding() {
        OnboardingWindowController.shared.show(isReplay: true)
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

@main
public struct MyNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    public init() {}

    public var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
