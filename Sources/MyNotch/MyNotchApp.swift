import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        LegacyDataMigration.runIfNeeded()

        setupMenuBarExtra()
        NotchWindowController.shared.setupAndShow()
        NotchViewModel.shared.notifyLifecycleStateChanged()

        if DeviceNotchManager.shared.isTabEnabled(.notes) {
            FloatingNotesController.shared.restoreAll()
        }

        // Brief initial reveal so user sees the smooth morphing animation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotchViewModel.shared.expand()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                NotchViewModel.shared.collapseIfUnpinned()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        FloatingNotesController.shared.syncFramesNow()
        NotesStore.shared.flush()
    }

    private func setupMenuBarExtra() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Sumbul")
        }

        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Toggle Notch", action: #selector(toggleNotch), keyEquivalent: "n")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let pinItem = NSMenuItem(title: "Pin / Unpin", action: #selector(togglePin), keyEquivalent: "p")
        pinItem.target = self
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Sumbul", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    @objc private func toggleNotch() {
        let vm = NotchViewModel.shared
        if vm.isExpanded {
            vm.isPinned = false
            vm.collapseIfUnpinned()
        } else {
            vm.isPinned = true
            vm.expand()
        }
    }

    @objc private func togglePin() {
        let vm = NotchViewModel.shared
        vm.isPinned.toggle()
        if vm.isPinned {
            vm.expand()
        }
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
