import AppKit
import Combine
import Foundation
import SwiftUI
import Testing
@testable import MyNotch

/// Serializes cross-suite tests that mutate `NotchViewModel.shared` or `DeviceNotchManager.shared` across `Task.sleep`.
@MainActor
enum SharedNotchTestLock {
    private static var locked = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    static func withLock<T>(_ body: () async throws -> T) async rethrows -> T {
        while locked {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        locked = true
        defer {
            locked = false
            if !waiters.isEmpty {
                let next = waiters.removeFirst()
                next.resume()
            }
        }
        return try await body()
    }
}

@MainActor
@Suite("Onboarding, Settings & Flaw Fixes", .serialized)
struct OnboardingAndSettingsTests {
    @Test("Onboarding shows once on first launch and stays dismissed after completion")
    func onboardingPersistence() throws {
        let suiteName = "com.limraymond.sumbul.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = PermissionService(defaults: defaults)
        #expect(service.shouldShowOnboardingOnLaunch == true)
        #expect(service.hasCompletedOnboarding == false)

        service.markOnboardingCompleted()
        #expect(service.shouldShowOnboardingOnLaunch == false)
        #expect(service.hasCompletedOnboarding == true)

        // New instance reading the same defaults remembers completion
        let reloaded = PermissionService(defaults: defaults)
        #expect(reloaded.shouldShowOnboardingOnLaunch == false)

        reloaded.resetOnboarding()
        #expect(reloaded.shouldShowOnboardingOnLaunch == true)
    }

    @Test("Settings is no longer an embedded tab inside the notch dock")
    func settingsDecoupledFromNotchTabs() {
        let rawNames = NotchTab.allCases.map(\.rawValue)
        #expect(!rawNames.contains("Settings"))
        #expect(NotchTab.primaryTabs == NotchTab.allCases)
        #expect(NotchTab.allCases.count == 9)
        #expect(rawNames.contains("Shelf"))
    }

    @Test("Calendar weekday headers rotate to match Calendar.firstWeekday")
    func calendarWeekdayRotation() {
        var sundayFirst = Calendar(identifier: .gregorian)
        sundayFirst.locale = Locale(identifier: "en_US")
        sundayFirst.firstWeekday = 1
        #expect(CalendarService.orderedWeekdaySymbols(for: sundayFirst) == ["S", "M", "T", "W", "T", "F", "S"])

        var mondayFirst = Calendar(identifier: .gregorian)
        mondayFirst.locale = Locale(identifier: "en_US")
        mondayFirst.firstWeekday = 2
        #expect(CalendarService.orderedWeekdaySymbols(for: mondayFirst) == ["M", "T", "W", "T", "F", "S", "S"])
    }

    @Test("Countdown uses ceil rounding while stopwatch badge uses floor rounding")
    func timerAndStopwatchRounding() {
        #expect(TimerStopwatchService.formatShortTime(59.1) == "01:00")
        #expect(TimerStopwatchService.formatShortTime(0.1) == "00:01")
        #expect(TimerStopwatchService.formatShortTime(0.0) == "00:00")

        #expect(TimerStopwatchService.formatElapsedShortTime(0.05) == "00:00")
        #expect(TimerStopwatchService.formatElapsedShortTime(0.99) == "00:00")
        #expect(TimerStopwatchService.formatElapsedShortTime(1.05) == "00:01")
        #expect(TimerStopwatchService.formatElapsedShortTime(65.9) == "01:05")
    }

    private func render<V: View>(_ view: V, size: CGSize, name: String) throws -> NSImage {
        let framed = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: framed)
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        if let dir = ProcessInfo.processInfo.environment["SUMBUL_RENDER_DIR"],
           let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        return image
    }

    @Test("LaunchAtLoginService registers, unregisters, handles requiresApproval, and opens Login Items cleanly")
    func launchAtLoginStateTransitions() {
        final class FakeLoginController: LaunchAtLoginControlling, @unchecked Sendable {
            var status: LaunchAtLoginStatus = .disabled
            var shouldRequireApproval = false
            var shouldThrowOnRegister = false
            var registerCalls = 0
            var unregisterCalls = 0
            var openSettingsCalls = 0

            func currentStatus() -> LaunchAtLoginStatus { status }

            func register() throws {
                registerCalls += 1
                if shouldRequireApproval {
                    status = .requiresApproval
                    throw NSError(domain: "SMAppService", code: 1, userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"])
                }
                if shouldThrowOnRegister {
                    throw NSError(domain: "SMAppService", code: 2, userInfo: [NSLocalizedDescriptionKey: "Bundle invalid"])
                }
                status = .enabled
            }

            func unregister() throws {
                unregisterCalls += 1
                status = .disabled
            }

            func openSystemSettingsLoginItems() {
                openSettingsCalls += 1
            }
        }

        let fake = FakeLoginController()
        let service = LaunchAtLoginService(controller: fake, observeAppActivation: false)
        #expect(!service.isEnabled)
        #expect(service.status == .disabled)

        // Enable -> registers cleanly
        service.toggle()
        #expect(fake.registerCalls == 1)
        #expect(service.isEnabled)
        #expect(service.lastErrorMessage == nil)

        // Disable -> unregisters cleanly
        service.toggle()
        #expect(fake.unregisterCalls == 1)
        #expect(!service.isEnabled)

        // Approval required -> surfaces requiresApproval without error text, opens Login Items on tap, then refreshes to enabled
        fake.shouldRequireApproval = true
        service.setEnabled(true)
        #expect(service.requiresApproval)
        #expect(service.lastErrorMessage == nil)
        service.openSystemSettingsLoginItems()
        #expect(fake.openSettingsCalls == 1)

        fake.status = .enabled
        service.refresh()
        #expect(service.isEnabled)
        #expect(!service.requiresApproval)
    }

    @Test("NotchActivationRouter opens directly in Hover mode and peeks left/right first in Click mode")
    func notchActivationRouterModes() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let triggerWidth: CGFloat = 195
        let triggerHeight: CGFloat = 40

        // 1. Direct Hover mode -> immediately expands full dashboard (no intermediate peek+click!)
        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .hover,
            mouseLoc: CGPoint(x: screen.midX, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: false,
            musicSideExtension: 0,
            agentPillVisible: false,
            timerPillVisible: false
        ) == .expand(selectTab: nil))

        // Direct Hover with music playing -> still expands full dashboard immediately
        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .hover,
            mouseLoc: CGPoint(x: screen.midX, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: true,
            musicSideExtension: MusicNotchPillMetrics.wingWidth,
            agentPillVisible: false,
            timerPillVisible: false
        ) == .expand(selectTab: nil))

        // Direct Hover over Agent Pill (left) and Timer Pill (right) -> opens straight into that tab
        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .hover,
            mouseLoc: CGPoint(x: screen.midX - 180, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: true,
            musicSideExtension: MusicNotchPillMetrics.wingWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == .expand(selectTab: .agents))

        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .hover,
            mouseLoc: CGPoint(x: screen.midX + 180, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: true,
            musicSideExtension: MusicNotchPillMetrics.wingWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == .expand(selectTab: .timer))

        // 2. Peek & Click mode -> expands slightly left/right on hover first, requiring click to expand full Sumbul
        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .click,
            mouseLoc: CGPoint(x: screen.midX, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: false,
            musicSideExtension: 0,
            agentPillVisible: false,
            timerPillVisible: false
        ) == .peek(selectTab: nil))

        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .click,
            mouseLoc: CGPoint(x: screen.midX, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: true,
            musicSideExtension: MusicNotchPillMetrics.wingWidth,
            agentPillVisible: false,
            timerPillVisible: false
        ) == .peekMusic)

        // Hovering side pills (Agents / Timer) in Click mode keeps them rock-steady (`.hoverPill`)
        // instead of flickering into cat peek, so direct clicks open that tab immediately.
        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .click,
            mouseLoc: CGPoint(x: screen.midX - 180, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: true,
            musicSideExtension: MusicNotchPillMetrics.wingWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == .hoverPill(.agents))

        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .click,
            mouseLoc: CGPoint(x: screen.midX + 180, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: true,
            musicSideExtension: MusicNotchPillMetrics.wingWidth,
            agentPillVisible: true,
            timerPillVisible: true
        ) == .hoverPill(.timer))

        // 3. Outside hover zone -> `.none` in both modes
        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .hover,
            mouseLoc: CGPoint(x: screen.midX, y: screen.maxY - 120),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: false,
            musicSideExtension: 0,
            agentPillVisible: false,
            timerPillVisible: false
        ) == .none)

        #expect(NotchActivationRouter.hoverTransition(
            activationMode: .click,
            mouseLoc: CGPoint(x: 200, y: screen.maxY - 20),
            screenFrame: screen,
            triggerWidth: triggerWidth,
            triggerHeight: triggerHeight,
            musicPillVisible: false,
            musicSideExtension: 0,
            agentPillVisible: false,
            timerPillVisible: false
        ) == .none)
    }

    @Test("Settings Island renders cleanly across all sections")
    func renderSettingsIsland() async throws {
        try await SharedNotchTestLock.withLock {
            let device = DeviceNotchManager.shared
            let previousMaterial = device.materialStyle
            let previousActivation = device.activationMode
            device.materialStyle = .matteBlack
            device.activationMode = .hover
            defer {
                device.materialStyle = previousMaterial
                device.activationMode = previousActivation
            }

            let size = CGSize(width: 560, height: 648)
            for section in SettingsSection.allCases {
                let img = try render(
                    SettingsIslandView(initialSection: section, useScrollContainer: false),
                    size: size,
                    name: "settings-\(section.rawValue.lowercased())"
                )
                #expect(img.size.width > 0)
                #expect(img.size.height > 0)
            }

            device.activationMode = .click
            let clickGeneral = try render(
                SettingsIslandView(initialSection: .general),
                size: size,
                name: "settings-general-click"
            )
            #expect(clickGeneral.size.width > 0)

            let clickAppearance = try render(
                SettingsIslandView(initialSection: .appearance),
                size: size,
                name: "settings-appearance-click"
            )
            #expect(clickAppearance.size.width > 0)
        }
    }

    @Test("Onboarding Island renders cleanly across all steps")
    func renderOnboardingIsland() throws {
        let device = DeviceNotchManager.shared
        let previousMaterial = device.materialStyle
        device.materialStyle = .matteBlack
        defer { device.materialStyle = previousMaterial }

        let size = CGSize(width: 512, height: 432)
        for step in OnboardingStep.allCases {
            let img = try render(
                OnboardingIslandView(initialStep: step, useScrollContainer: false),
                size: size,
                name: "onboarding-\(step.title.lowercased())"
            )
            #expect(img.size.width > 0)
            #expect(img.size.height > 0)
        }
    }

    @Test("Companion motion updates never invalidate NotchViewModel observers")
    func companionMotionIsolatedFromNotchRoot() {
        var notchInvalidations = 0
        let cancellable = NotchViewModel.shared.objectWillChange.sink { _ in
            notchInvalidations += 1
        }
        defer { cancellable.cancel() }

        let motion = CompanionMotionState.shared
        motion.mouseLocation = CGPoint(x: 420, y: 310)
        motion.isWalking = true
        motion.walkFrame = 2
        motion.resetMotion()

        #expect(notchInvalidations == 0)
    }

    @Test("Home and Monitor tabs render cleanly after performance refactoring")
    func renderHomeAndMonitorTabs() throws {
        let device = DeviceNotchManager.shared
        let homeSize = CGSize(width: device.expandedSize.width - 28, height: device.expandedSize.height - 76)
        let homeImg = try render(
            HomeTabView().background(Color(red: 0.10, green: 0.10, blue: 0.11)),
            size: homeSize,
            name: "home-tab"
        )
        #expect(homeImg.size.width > 0)

        SystemMonitorService.shared.applyLifecycleState(isModuleEnabled: true, isTabActive: true)
        defer { SystemMonitorService.shared.applyLifecycleState(isModuleEnabled: true, isTabActive: false) }
        let monitorSize = CGSize(width: device.expandedSize.width - 28, height: device.expandedHeight(for: .monitor) - 76)
        let monitorImg = try render(
            MonitorTabView().background(Color(red: 0.10, green: 0.10, blue: 0.11)),
            size: monitorSize,
            name: "monitor-tab"
        )
        #expect(monitorImg.size.width > 0)
    }

    @Test("Notch expands horizontally on hover (peek), delays ~80% cat head peek, then expands downward on click")
    func notchThreeStagePeekAndDelayedHead() async throws {
        try await SharedNotchTestLock.withLock {
            let vm = NotchViewModel.shared
            let prevPinned = vm.isPinned
            vm.isPinned = false
            vm.collapseIfUnpinned()
            defer {
                vm.isPinned = false
                vm.collapseIfUnpinned()
                vm.isPinned = prevPinned
            }

            #expect(vm.expansionState == .collapsed)
            #expect(vm.isExpanded == false)
            #expect(vm.isPeekCatVisible == false)

            // 1. Hover -> horizontal peek immediately, cat head MUST NOT appear yet (delayed!)
            vm.peek()
            #expect(vm.expansionState == .peek)
            #expect(vm.isExpanded == false)
            #expect(vm.isPeekCatVisible == false)

            // 2. Wait past peekCatDelay -> cat head peeks out ~80% from the physical notch
            try await Task.sleep(for: .milliseconds(360))
            #expect(vm.expansionState == .peek)
            #expect(vm.isPeekCatVisible == true)

            // 3. Click -> expands downward and tucks the peeking head away
            vm.expand()
            #expect(vm.expansionState == .expanded)
            #expect(vm.isExpanded == true)
            #expect(vm.isPeekCatVisible == false)

            // 4. Collapse cleanly cancels any pending peek timer if collapsed early
            vm.collapseIfUnpinned()
            #expect(vm.expansionState == .collapsed)
            vm.peek()
            vm.collapseIfUnpinned()
            try await Task.sleep(for: .milliseconds(340))
            #expect(vm.expansionState == .collapsed)
            #expect(vm.isPeekCatVisible == false)
        }
    }

    @Test("Notch horizontal peek with delayed ~80% cat head renders cleanly")
    func renderNotchPeekWithCatHead() async throws {
        try await SharedNotchTestLock.withLock {
            let vm = NotchViewModel.shared
            let device = DeviceNotchManager.shared
            let prevMaterial = device.materialStyle
            let prevMode = device.displayMode
            let prevPinned = vm.isPinned
            device.materialStyle = .matteBlack
            device.displayMode = .forceNotch
            vm.isPinned = false
            defer {
                vm.isPinned = false
                vm.collapseIfUnpinned()
                vm.isPinned = prevPinned
                device.materialStyle = prevMaterial
                device.displayMode = prevMode
            }

            // Snapshot 1: Just expanded horizontally (before cat head delay)
            vm.peek()
            let beforeCatImg = try render(
                ZStack(alignment: .top) {
                    LinearGradient(
                        colors: [Color(red: 0.18, green: 0.24, blue: 0.34), Color(red: 0.10, green: 0.12, blue: 0.18)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    NotchRootView()
                    // Visual outline of physical MacBook camera notch in center
                    UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 0)
                        .fill(Color.black)
                        .frame(width: device.physicalNotchSize.width, height: device.physicalNotchSize.height)
                },
                size: CGSize(width: 460, height: 110),
                name: "notch-peek-before-cat"
            )
            #expect(beforeCatImg.size.width > 0)

            // Snapshot 2: After delay — cat head peeking ~80% out from the right side of the physical notch
            vm.isPeekCatVisible = true
            let withCatImg = try render(
                ZStack(alignment: .top) {
                    LinearGradient(
                        colors: [Color(red: 0.18, green: 0.24, blue: 0.34), Color(red: 0.10, green: 0.12, blue: 0.18)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    NotchRootView()
                    // Visual outline of physical MacBook camera notch in center
                    UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 0)
                        .fill(Color.black)
                        .frame(width: device.physicalNotchSize.width, height: device.physicalNotchSize.height)
                },
                size: CGSize(width: 460, height: 110),
                name: "notch-peek-cat-80pct"
            )
            #expect(withCatImg.size.width > 0)
        }
    }
}
