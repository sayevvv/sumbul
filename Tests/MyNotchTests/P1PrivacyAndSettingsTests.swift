import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import MyNotch

@MainActor
@Suite("P1 Privacy, Converter Settings & Display Behavior", .serialized)
struct P1PrivacyAndSettingsTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sumbul-p1-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSamplePNGData() throws -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 32,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0.96, green: 0.72, blue: 0.24, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let img = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }

    // MARK: - 1. Clipboard Privacy & Storage

    @Test("Clipboard app exclusion blocks password managers and terminal apps according to settings")
    func clipboardSourceAppExclusions() {
        let passwordManagers = [
            "com.1password.1password",
            "com.agilebits.onepassword7",
            "com.1password.browser-helper",
            "com.bitwarden.desktop",
            "org.keepassxc.keepassxc",
            "com.apple.Passwords",
            "com.apple.keychainaccess"
        ]
        for bid in passwordManagers {
            #expect(ClipboardService.shouldIgnoreSourceApp(bundleIdentifier: bid, excludePasswordApps: true, excludeTerminalApps: false) == true)
            #expect(ClipboardService.shouldIgnoreSourceApp(bundleIdentifier: bid, excludePasswordApps: false, excludeTerminalApps: false) == false)
        }

        let terminals = [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "dev.warp.warp-stable",
            "com.mitchellh.ghostty",
            "net.kovidgoyal.kitty",
            "com.github.wez.wezterm"
        ]
        for bid in terminals {
            #expect(ClipboardService.shouldIgnoreSourceApp(bundleIdentifier: bid, excludePasswordApps: true, excludeTerminalApps: false) == false)
            #expect(ClipboardService.shouldIgnoreSourceApp(bundleIdentifier: bid, excludePasswordApps: true, excludeTerminalApps: true) == true)
        }

        // Ordinary apps are never ignored
        for safe in ["com.apple.Safari", "com.apple.Notes", "com.microsoft.VSCode", nil] {
            #expect(ClipboardService.shouldIgnoreSourceApp(bundleIdentifier: safe, excludePasswordApps: true, excludeTerminalApps: true) == false)
        }
    }

    @Test("Clipboard pause, exclusion toggles, storage metrics, and Clear All History work cleanly")
    func clipboardPrivacyPersistenceAndClearAll() throws {
        let suiteName = "com.limraymond.sumbul.p1.clips.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = ClipboardService(defaults: defaults, storageKey: "clips.test", imagesDirectory: dir, startMonitor: false)
        #expect(service.isMonitoringPaused == false)
        #expect(service.excludePasswordApps == true)
        #expect(service.excludeTerminalApps == false)

        service.isMonitoringPaused = true
        service.excludePasswordApps = false
        service.excludeTerminalApps = true

        let reloaded = ClipboardService(defaults: defaults, storageKey: "clips.test", imagesDirectory: dir, startMonitor: false)
        #expect(reloaded.isMonitoringPaused == true)
        #expect(reloaded.excludePasswordApps == false)
        #expect(reloaded.excludeTerminalApps == true)

        // Add pinned text + image and verify Clear All wipes both pinned clips and on-disk PNGs
        let textEntry = try #require(service.recordText("API_KEY=demo-123"))
        service.loadHistory()
        service.togglePin(textEntry)
        let imgEntry = try #require(service.recordImageData(try makeSamplePNGData(), suggestedName: "secret-shot.png"))
        service.refreshStorageMetrics()

        #expect(service.storedEntryCount == 2)
        #expect(service.storedImageCount == 1)
        #expect(service.storedImageBytes > 0)
        #expect(service.imageURL(for: imgEntry) != nil)

        service.clearAllHistory()
        #expect(service.items.isEmpty)
        #expect(service.storedEntryCount == 0)
        #expect(service.storedImageCount == 0)
        #expect(service.storedImageBytes == 0)
        #expect(defaults.data(forKey: "clips.test") == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    // MARK: - 2. Agent Scanning Toggle & ~/.sumbul Removal

    @Test("AgentMonitorService persists scanning toggle and removes ~/.sumbul cleanly without recreating it")
    func agentScanningToggleAndCleanup() throws {
        let suiteName = "com.limraymond.sumbul.p1.agents.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fakeSumbulDir = dir.appendingPathComponent(".sumbul", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeSumbulDir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeSumbulDir.appendingPathComponent("agents"), withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: fakeSumbulDir.appendingPathComponent("bin/sumbul-agent"), atomically: true, encoding: .utf8)

        let service = AgentMonitorService(defaults: defaults, sumbulDirectoryURL: fakeSumbulDir)
        #expect(service.isScanningEnabled == true)
        #expect(service.sumbulDirectoryExists == true)

        // Removing ~/.sumbul deletes the directory AND pauses scanning so it isn't silently recreated
        let didRemove = try service.removeSumbulDirectory()
        #expect(didRemove == true)
        #expect(service.sumbulDirectoryExists == false)
        #expect(service.isScanningEnabled == false)
        #expect(!FileManager.default.fileExists(atPath: fakeSumbulDir.path))

        // Reloaded instance remembers scanning is disabled and refuses to recreate ~/.sumbul
        let reloaded = AgentMonitorService(defaults: defaults, sumbulDirectoryURL: fakeSumbulDir)
        #expect(reloaded.isScanningEnabled == false)
        reloaded.installHookScriptIfNeeded()
        #expect(!FileManager.default.fileExists(atPath: fakeSumbulDir.path))
    }

    // MARK: - 3. Timer Completion Sound Preference

    @Test("TimerStopwatchService respects FileConverterSettings.hapticsAndSoundEnabled")
    func timerRespectsSoundToggle() {
        #expect(TimerStopwatchService.shouldPlayCompletionSound(hapticsAndSoundEnabled: true) == true)
        #expect(TimerStopwatchService.shouldPlayCompletionSound(hapticsAndSoundEnabled: false) == false)
    }

    // MARK: - 4. Hide in Fullscreen, Hide from Screen Recording & Display Behavior

    @Test("DeviceNotchManager maps sharingType, fullscreen collectionBehavior, and fullscreen window bounds accurately")
    func displayBehaviorFullscreenAndScreenRecording() async {
        await SharedNotchTestLock.withLock {
            let device = DeviceNotchManager.shared
            let prevHideFullscreen = device.hideInFullscreen
            let prevHideRecording = device.hideFromScreenRecording
            let prevDisplayBehavior = device.displayBehavior
            defer {
                device.hideInFullscreen = prevHideFullscreen
                device.hideFromScreenRecording = prevHideRecording
                device.displayBehavior = prevDisplayBehavior
            }

            device.hideFromScreenRecording = false
            #expect(device.windowSharingType == .readOnly)
            device.hideFromScreenRecording = true
            #expect(device.windowSharingType == .none)

            device.hideInFullscreen = false
            #expect(device.notchPanelCollectionBehavior.contains(.fullScreenAuxiliary))
            device.hideInFullscreen = true
            #expect(!device.notchPanelCollectionBehavior.contains(.fullScreenAuxiliary))

            device.displayBehavior = .builtInNotchOnly
            #expect(device.displayBehavior == .builtInNotchOnly)
            device.displayBehavior = .followCursor
            #expect(device.displayBehavior == .followCursor)

            // Coordinate conversion & fullscreen bounds classifier
            let primaryAppKit = CGRect(x: 0, y: 0, width: 1512, height: 982)
            let primaryCG = DeviceNotchManager.cgRect(forAppKitScreenFrame: primaryAppKit, primaryScreenHeight: 982)
            #expect(primaryCG == CGRect(x: 0, y: 0, width: 1512, height: 982))

            // Secondary monitor stacked above primary (AppKit y = 982..2062 -> CG y = -1080..0)
            let upperAppKit = CGRect(x: 0, y: 982, width: 1920, height: 1080)
            let upperCG = DeviceNotchManager.cgRect(forAppKitScreenFrame: upperAppKit, primaryScreenHeight: 982)
            #expect(upperCG == CGRect(x: 0, y: -1080, width: 1920, height: 1080))

            // Fullscreen app window on primary screen -> true
            #expect(DeviceNotchManager.isWindowBoundsFullscreen(
                CGRect(x: 0, y: 0, width: 1512, height: 982),
                onScreenCGRect: primaryCG,
                layer: 0,
                ownerPID: 999,
                selfPID: 100
            ) == true)

            // Maximized normal window sitting below menu bar -> false
            #expect(DeviceNotchManager.isWindowBoundsFullscreen(
                CGRect(x: 0, y: 38, width: 1512, height: 944),
                onScreenCGRect: primaryCG,
                layer: 0,
                ownerPID: 999,
                selfPID: 100
            ) == false)

            // Sumbul's own window -> never triggers self-hide
            #expect(DeviceNotchManager.isWindowBoundsFullscreen(
                CGRect(x: 0, y: 0, width: 1512, height: 982),
                onScreenCGRect: primaryCG,
                layer: 0,
                ownerPID: 100,
                selfPID: 100
            ) == false)

            // Non-zero layer overlay (e.g. screensaver / system UI) -> false
            #expect(DeviceNotchManager.isWindowBoundsFullscreen(
                CGRect(x: 0, y: 0, width: 1512, height: 982),
                onScreenCGRect: primaryCG,
                layer: 25,
                ownerPID: 999,
                selfPID: 100
            ) == false)
        }
    }

    // MARK: - 5. Settings Island Includes Privacy Section & Renders Cleanly

    @Test("Settings Island includes Privacy & Storage section and renders all 4 sections cleanly")
    func settingsIslandAllFourSectionsRender() async throws {
        try await SharedNotchTestLock.withLock {
            #expect(SettingsSection.allCases == [.general, .appearance, .privacy, .permissions])

            let device = DeviceNotchManager.shared
            let prevMaterial = device.materialStyle
            device.materialStyle = .matteBlack
            defer { device.materialStyle = prevMaterial }

            for section in SettingsSection.allCases {
                let renderer = ImageRenderer(
                    content: SettingsIslandView(initialSection: section)
                        .frame(width: 560, height: 648)
                        .environment(\.colorScheme, .dark)
                )
                renderer.scale = 2
                let image = try #require(renderer.nsImage)
                #expect(image.size.width > 0)
                #expect(image.size.height > 0)
            }
        }
    }
}
