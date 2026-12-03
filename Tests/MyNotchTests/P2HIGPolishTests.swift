import AppKit
import EventKit
import Foundation
import SwiftUI
import Testing
@testable import MyNotch

@MainActor
@Suite("P2 HIG Polish, Keyboard Shortcuts & Pill Smoothness", .serialized)
struct P2HIGPolishTests {

    // MARK: - 1. Keyboard Shortcuts (⌘1–4 in Settings, ⌘1–3 & Return in Onboarding)

    @Test("SettingsNavigationModel maps Cmd+1 through Cmd+4 cleanly")
    func settingsShortcutMapping() {
        #expect(SettingsNavigationModel.section(forShortcutKey: "1") == .general)
        #expect(SettingsNavigationModel.section(forShortcutKey: "2") == .appearance)
        #expect(SettingsNavigationModel.section(forShortcutKey: "3") == .privacy)
        #expect(SettingsNavigationModel.section(forShortcutKey: "4") == .permissions)
        #expect(SettingsNavigationModel.section(forShortcutKey: "0") == nil)
        #expect(SettingsNavigationModel.section(forShortcutKey: "5") == nil)
        #expect(SettingsNavigationModel.section(forShortcutKey: "a") == nil)
    }

    @Test("OnboardingNavigationModel advances on Return, steps back, and maps Cmd+1..3")
    func onboardingKeyboardNavigation() {
        #expect(OnboardingNavigationModel.step(forShortcutKey: "1") == .welcome)
        #expect(OnboardingNavigationModel.step(forShortcutKey: "2") == .permissions)
        #expect(OnboardingNavigationModel.step(forShortcutKey: "3") == .ready)
        #expect(OnboardingNavigationModel.step(forShortcutKey: "4") == nil)

        let nav = OnboardingNavigationModel(step: .welcome)
        var finishedCount = 0

        nav.advanceOrFinish { finishedCount += 1 }
        #expect(nav.step == .permissions)
        #expect(finishedCount == 0)

        nav.advanceOrFinish { finishedCount += 1 }
        #expect(nav.step == .ready)
        #expect(finishedCount == 0)

        nav.stepBack()
        #expect(nav.step == .permissions)

        nav.advanceOrFinish { finishedCount += 1 }
        #expect(nav.step == .ready)

        nav.advanceOrFinish { finishedCount += 1 }
        #expect(finishedCount == 1)
    }

    // MARK: - 2. Collapsed Timer, Agent & Music Pill Direct Hit-Testing & Non-Flicker Hover

    @Test("NotchCollapsedPillHitTarget resolves direct clicks on Agent, Timer, and Music pills accurately")
    func collapsedPillDirectHitTesting() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notchHalf: CGFloat = 185.0 / 2.0
        let musicExt: CGFloat = MusicNotchPillMetrics.wingWidth
        let musicWidth: CGFloat = 185.0 + (musicExt * 2.0)

        // Agent pill center X = midX - (notchHalf + musicExt + 8 + agentWidth/2)
        let agentCenterX = screen.midX - (notchHalf + musicExt + 8.0 + (AgentNotchPill.width / 2.0))
        // Timer pill center X = midX + (notchHalf + musicExt + 8 + 78/2)
        let timerCenterX = screen.midX + (notchHalf + musicExt + 8.0 + 39.0)

        #expect(NotchCollapsedPillHitTarget.targetTab(
            at: CGPoint(x: agentCenterX, y: screen.maxY - 16),
            screenFrame: screen,
            notchHalfWidth: notchHalf,
            pillHeight: 32,
            musicPillVisible: true,
            musicSideExtension: musicExt,
            musicPillWidth: musicWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == .agents)

        #expect(NotchCollapsedPillHitTarget.targetTab(
            at: CGPoint(x: timerCenterX, y: screen.maxY - 16),
            screenFrame: screen,
            notchHalfWidth: notchHalf,
            pillHeight: 32,
            musicPillVisible: true,
            musicSideExtension: musicExt,
            musicPillWidth: musicWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == .timer)

        #expect(NotchCollapsedPillHitTarget.targetTab(
            at: CGPoint(x: screen.midX, y: screen.maxY - 16),
            screenFrame: screen,
            notchHalfWidth: notchHalf,
            pillHeight: 32,
            musicPillVisible: true,
            musicSideExtension: musicExt,
            musicPillWidth: musicWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == .music)

        // Below the pill strip -> nil
        #expect(NotchCollapsedPillHitTarget.targetTab(
            at: CGPoint(x: timerCenterX, y: screen.maxY - 90),
            screenFrame: screen,
            notchHalfWidth: notchHalf,
            pillHeight: 32,
            musicPillVisible: true,
            musicSideExtension: musicExt,
            musicPillWidth: musicWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == nil)
    }

    @Test("hoveredCollapsedPill clears cleanly on expand, peek, and collapse")
    func hoveredCollapsedPillLifecycle() async {
        await SharedNotchTestLock.withLock {
            let vm = NotchViewModel.shared
            let prevPinned = vm.isPinned
            vm.isPinned = false
            vm.collapseIfUnpinned()
            defer {
                vm.isPinned = false
                vm.collapseIfUnpinned()
                vm.isPinned = prevPinned
            }

            vm.hoveredCollapsedPill = .timer
            #expect(vm.hoveredCollapsedPill == .timer)

            vm.expand()
            #expect(vm.hoveredCollapsedPill == nil)

            vm.collapseIfUnpinned()
            vm.hoveredCollapsedPill = .agents
            vm.peek()
            #expect(vm.hoveredCollapsedPill == nil)
        }
    }

    // MARK: - 3. Calendar Never Auto-Prompts & Renders Explicit Sync Control

    @Test("CalendarService never auto-prompts on passive tab activation and CalendarTabView renders cleanly")
    func calendarExplicitPermissionPolicyAndRender() throws {
        #expect(CalendarService.shouldAutoPromptOnTabActivation(status: .notDetermined) == false)
        #expect(CalendarService.shouldAutoPromptOnTabActivation(status: .denied) == false)
        #expect(CalendarService.shouldAutoPromptOnTabActivation(status: .restricted) == false)

        let device = DeviceNotchManager.shared
        let tabSize = CGSize(width: device.expandedSize.width - 28, height: device.expandedSize.height - 76)
        let renderer = ImageRenderer(
            content: CalendarTabView()
                .frame(width: tabSize.width, height: tabSize.height)
                .background(Color(red: 0.10, green: 0.10, blue: 0.11))
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        #expect(image.size.width > 0)
        #expect(image.size.height > 0)
        if let dir = ProcessInfo.processInfo.environment["SUMBUL_RENDER_DIR"],
           let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("calendar-tab.png"))
        }
    }

    // MARK: - 4. Pixelated Cat Menu Bar Template Icon

    @Test("MenuBarPixelCatIcon generates crisp Retina 11x10 template icon with symmetric pixel art")
    func menuBarPixelCatTemplateIcon() throws {
        // Every row in the 11x10 pixel cat grid is symmetric and uniform width
        let widths = Set(MenuBarPixelCatIcon.grid.map(\.count))
        #expect(widths == [11])
        #expect(MenuBarPixelCatIcon.grid.count == 10)
        for row in MenuBarPixelCatIcon.grid {
            #expect(row == String(row.reversed()))
        }

        let icon = MenuBarPixelCatIcon.makeTemplateImage()
        #expect(icon.size == NSSize(width: 18.5, height: 18))
        #expect(icon.isTemplate == true)
        #expect(icon.accessibilityDescription == "Sumbul")

        let bitmaps = icon.representations.compactMap { $0 as? NSBitmapImageRep }
        let rep = try #require(bitmaps.first { $0.pixelsWide == 37 && $0.pixelsHigh == 36 })
        #expect(rep.size == NSSize(width: 18.5, height: 18))

        // Verify exact pixel placement (not double-scaled or clipped):
        // offsetX = (37 - 33) / 2 = 2, offsetY = (36 - 30) / 2 = 3, cell = 3px (NSBitmapImageRep y=0 is top)
        func alphaAt(col: Int, row: Int) -> CGFloat {
            let x = 2 + col * 3 + 1
            let y = 3 + row * 3 + 1
            return rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
        }
        // Both ears opaque
        #expect(alphaAt(col: 1, row: 0) > 0.95)
        #expect(alphaAt(col: 9, row: 0) > 0.95)
        // Forehead dip transparent
        #expect(alphaAt(col: 5, row: 0) < 0.05)
        // Both vertical 1x2 eyes transparent
        #expect(alphaAt(col: 3, row: 6) < 0.05)
        #expect(alphaAt(col: 3, row: 7) < 0.05)
        #expect(alphaAt(col: 7, row: 6) < 0.05)
        #expect(alphaAt(col: 7, row: 7) < 0.05)
        // Centered tiny nose transparent
        #expect(alphaAt(col: 5, row: 8) < 0.05)
        // Chin opaque
        #expect(alphaAt(col: 5, row: 9) > 0.95)
        // Outer padding transparent
        #expect((rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) < 0.05)
        #expect((rep.colorAt(x: 36, y: 35)?.alphaComponent ?? 1) < 0.05)
    }

    // MARK: - 5. External Monitor Floating Pill Strip Alignment

    @Test("External monitor non-notch mode mimics physical notch shape and vertically centers side pills")
    func externalDisplayFloatingPillAlignment() async throws {
        try await SharedNotchTestLock.withLock {
            let device = DeviceNotchManager.shared
            let vm = NotchViewModel.shared
            let prevMode = device.displayMode
            let prevMaterial = device.materialStyle
            let prevPinned = vm.isPinned
            device.displayMode = .forcePill
            device.materialStyle = .matteBlack
            vm.isPinned = false
            vm.collapseIfUnpinned()
            defer {
                device.displayMode = prevMode
                device.materialStyle = prevMaterial
                vm.isPinned = prevPinned
            }

            #expect(!device.actsAsPhysicalNotch)
            #expect(device.collapsedSize.height == 28)
            #expect(MusicNotchPillMetrics.floatingPillHeight == 28)
            // Side pills (24pt) sit vertically centered inside the 28pt virtual notch -> topPadding = 2pt
            #expect(device.collapsedPillTopPadding == 2)

            let agent = AgentSession(
                id: "antigrav-test",
                kind: .antigravity,
                name: "Antigrav",
                title: nil,
                workspace: "mynotch",
                host: nil,
                hostBundlePath: nil,
                pid: nil,
                activity: .working,
                source: .process,
                since: Date()
            )
            AgentMonitorService.shared.injectForTesting([agent])
            TimerStopwatchService.shared.setTimerPreset(seconds: 272)
            TimerStopwatchService.shared.toggleTimer()
            defer {
                AgentMonitorService.shared.injectForTesting([])
                TimerStopwatchService.shared.resetTimer()
            }

            let renderer = ImageRenderer(
                content: ZStack(alignment: .top) {
                    Color(white: 0.94)
                    NotchRootView()
                }
                .frame(width: 480, height: 60)
                .environment(\.colorScheme, .dark)
            )
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            #expect(image.size.width > 0)
            if let dir = ProcessInfo.processInfo.environment["SUMBUL_RENDER_DIR"],
               let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("external-pill-strip.png"))
            }
        }
    }
}
