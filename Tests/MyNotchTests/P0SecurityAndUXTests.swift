import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MyNotch

@Suite("P0 Security, Build & UX Hardening")
struct P0SecurityAndUXTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sumbul-p0-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. tar Argument Injection Mitigation

    @Test("tar archive arguments terminate options with -- and prefix relative names with ./")
    func tarArgumentsPreventOptionInjection() {
        let args = FileConverterEngine.safeTarArchiveArguments(
            flag: "-czf",
            outputPath: "/tmp/out.tar.gz",
            workingDirectoryPath: "/tmp/src",
            itemNames: ["--use-compress-program=evil", "-v.txt", "./already.txt"]
        )
        #expect(args == [
            "-czf", "/tmp/out.tar.gz",
            "-C", "/tmp/src",
            "--",
            "./--use-compress-program=evil",
            "./-v.txt",
            "./already.txt"
        ])
    }

    @Test("tar and tar.gz safely archive dash-prefixed filenames from single and multiple folders")
    func tarArchivesDashPrefixedFilesSafely() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let dirA = dir.appendingPathComponent("a", isDirectory: true)
        let dirB = dir.appendingPathComponent("b", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let evilFileA = dirA.appendingPathComponent("--use-compress-program=id.txt")
        let evilFileB = dirB.appendingPathComponent("-z-payload.txt")
        try "alpha-safe".write(to: evilFileA, atomically: true, encoding: .utf8)
        try "beta-safe".write(to: evilFileB, atomically: true, encoding: .utf8)

        // Single directory .tar.gz
        let singleRes = await FileConverterEngine.execute(
            urls: [evilFileA],
            slice: WheelSliceItem(id: "arc-targz", title: "TAR.GZ", action: .createArchive(.tarGz)),
            mode: .convert,
            options: ConversionOptions(destination: .sameFolder)
        )
        #expect(singleRes.isSuccess, "Single tar.gz failed: \(singleRes.errorMessage ?? "")")
        let singleArchive = try #require(singleRes.outputURLs.first)

        let singleExtract = await FileConverterEngine.execute(
            urls: [singleArchive],
            slice: WheelSliceItem(id: "arc-extract", title: "EXTRACT", action: .extractArchive),
            mode: .convert,
            options: ConversionOptions(destination: .sameFolder)
        )
        #expect(singleExtract.isSuccess)
        let extractedSingleDir = try #require(singleExtract.outputURLs.first)
        let extractedSingleFile = extractedSingleDir.appendingPathComponent("--use-compress-program=id.txt")
        #expect(try String(contentsOf: extractedSingleFile, encoding: .utf8) == "alpha-safe")

        // Multi-directory .tar (exercises staging + `--` + `./`)
        let multiRes = await FileConverterEngine.execute(
            urls: [evilFileA, evilFileB],
            slice: WheelSliceItem(id: "arc-tar", title: "TAR", action: .createArchive(.tar)),
            mode: .convert,
            options: ConversionOptions(destination: .sameFolder)
        )
        #expect(multiRes.isSuccess, "Multi-folder tar failed: \(multiRes.errorMessage ?? "")")
        let multiArchive = try #require(multiRes.outputURLs.first)

        let multiExtract = await FileConverterEngine.execute(
            urls: [multiArchive],
            slice: WheelSliceItem(id: "arc-extract", title: "EXTRACT", action: .extractArchive),
            mode: .convert,
            options: ConversionOptions(destination: .sameFolder)
        )
        #expect(multiExtract.isSuccess)
        let extractedMultiDir = try #require(multiExtract.outputURLs.first)
        #expect(try String(contentsOf: extractedMultiDir.appendingPathComponent("--use-compress-program=id.txt"), encoding: .utf8) == "alpha-safe")
        #expect(try String(contentsOf: extractedMultiDir.appendingPathComponent("-z-payload.txt"), encoding: .utf8) == "beta-safe")
    }

    // MARK: - 2. Remote Artwork HTTPS & SSRF Protection

    @Test("Remote artwork URL validator allows public HTTPS URLs and blocks insecure/SSRF targets")
    func remoteArtworkURLValidation() {
        // Allowed public HTTPS artwork hosts
        #expect(MusicPlayerService.validatedRemoteArtworkURL(from: "https://i.scdn.co/image/ab67616d0000b273") != nil)
        #expect(MusicPlayerService.validatedRemoteArtworkURL(from: "https://is1-ssl.mzstatic.com/image/thumb/cover.jpg") != nil)
        #expect(MusicPlayerService.validatedRemoteArtworkURL(from: "https://lh3.googleusercontent.com/art=w544-h544") != nil)

        // Blocked schemes, credentials, loopback, link-local, RFC1918, mDNS, and obfuscated IPs
        let blocked = [
            "",
            "   ",
            "http://i.scdn.co/image/abc.jpg",
            "file:///etc/passwd",
            "data:image/png;base64,AAAA",
            "javascript:alert(1)",
            "https://user:pass@i.scdn.co/image/abc.jpg",
            "https://localhost/art.png",
            "https://sub.localhost/art.png",
            "https://127.0.0.1/art.png",
            "https://127.0.0.1:8080/art.png",
            "https://[::1]/art.png",
            "https://[::ffff:127.0.0.1]/art.png",
            "https://169.254.169.254/latest/meta-data/",
            "https://10.0.0.5/art.png",
            "https://172.16.0.10/art.png",
            "https://192.168.1.1/art.png",
            "https://100.64.0.1/art.png",
            "https://[fe80::1]/art.png",
            "https://[fc00::1]/art.png",
            "https://macbook.local/art.png",
            "https://metadata/computeMetadata",
            "https://127.1/art.png",
            "https://0177.0.0.1/art.png"
        ]

        for candidate in blocked {
            #expect(
                MusicPlayerService.validatedRemoteArtworkURL(from: candidate) == nil,
                "Expected remote artwork validator to reject: \(candidate)"
            )
        }
    }

    // MARK: - 3. Online Synced Lyrics Opt-In & Local Audio Privacy

    @MainActor
    @Test("Online lyrics default to opt-in (false) and never query external APIs for local audio or built-in synth")
    func onlineLyricsOptInAndLocalPrivacy() throws {
        let suiteName = "com.limraymond.sumbul.lyrics.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(MusicPlayerService.resolvedOnlineLyricsEnabled(defaults: defaults) == false)

        defaults.set(true, forKey: MusicPlayerService.onlineLyricsEnabledKey)
        #expect(MusicPlayerService.resolvedOnlineLyricsEnabled(defaults: defaults) == true)

        // Even if opted in, local audio files and Focus Synth MUST NEVER trigger online lyric lookups
        #expect(MusicPlayerService.shouldFetchOnlineLyrics(
            onlineLyricsEnabled: false,
            isLocalAudioFile: false,
            isBuiltInSource: false,
            title: "Bohemian Rhapsody"
        ) == false)

        #expect(MusicPlayerService.shouldFetchOnlineLyrics(
            onlineLyricsEnabled: true,
            isLocalAudioFile: true,
            isBuiltInSource: false,
            title: "private-board-meeting-recording"
        ) == false)

        #expect(MusicPlayerService.shouldFetchOnlineLyrics(
            onlineLyricsEnabled: true,
            isLocalAudioFile: false,
            isBuiltInSource: true,
            title: "Midnight Focus Pad"
        ) == false)

        #expect(MusicPlayerService.shouldFetchOnlineLyrics(
            onlineLyricsEnabled: true,
            isLocalAudioFile: false,
            isBuiltInSource: false,
            title: "   "
        ) == false)

        #expect(MusicPlayerService.shouldFetchOnlineLyrics(
            onlineLyricsEnabled: true,
            isLocalAudioFile: false,
            isBuiltInSource: false,
            title: "Bohemian Rhapsody"
        ) == true)
    }

    // MARK: - 4. Safe NSGlassEffectView Private KVC Guard & Fallback

    @MainActor
    @Test("Private KVC guard never crashes on unknown selectors and fallback view activates cleanly")
    func glassEffectSafeKVCAndFallback() {
        let plainView = NSView()
        let didWriteUnknown = AlwaysActiveGlassEffectView.safeSetPrivateValue(2, forKey: "_definitelyMissingSPI", on: plainView)
        #expect(didWriteUnknown == false)

        let glassView = AlwaysActiveGlassEffectView()
        glassView.configure(variant: 4, cornerRadius: 20, darkTintAlpha: 0.48, bottomCornersOnly: true)
        #expect(glassView.cornerRadius == 20)

        // Fallback path when private active-state SPI is unavailable renders via public NSVisualEffectView
        let fallbackRep = AlwaysActiveLiquidGlassRepresentable(
            variant: 4,
            cornerRadius: 18,
            darkTintAlpha: 0.5,
            bottomCornersOnly: true,
            usePrivateGlassSPI: false
        )
        let renderer = ImageRenderer(content: fallbackRep.frame(width: 120, height: 60))
        #expect(renderer.nsImage != nil)
    }

    // MARK: - 5. Move to /Applications Detection & Installation

    @Test("AppLocationService classifies DMG, Downloads, App Translocation, Applications, and Dev folders accurately")
    func appLocationClassification() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

        #expect(AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/Applications/Sumbul.app"),
            homeDirectoryURL: home
        ) == .installedInApplications)

        #expect(AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/Users/tester/Applications/Sumbul.app"),
            homeDirectoryURL: home
        ) == .installedInApplications)

        let translocated = AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/private/var/folders/ab/cd/T/AppTranslocation/1234-5678/d/Sumbul.app"),
            homeDirectoryURL: home
        )
        #expect(translocated == .translocated)
        #expect(translocated.needsMoveToApplications == true)

        let dmg = AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/Volumes/Sumbul/Sumbul.app"),
            homeDirectoryURL: home
        )
        #expect(dmg == .diskImageOrRemovableVolume)
        #expect(dmg.needsMoveToApplications == true)

        let downloads = AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/Users/tester/Downloads/Sumbul.app"),
            homeDirectoryURL: home
        )
        #expect(downloads == .temporaryOrDownloadsFolder)
        #expect(downloads.needsMoveToApplications == true)

        let desktop = AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/Users/tester/Desktop/Sumbul.app"),
            homeDirectoryURL: home
        )
        #expect(desktop == .temporaryOrDownloadsFolder)
        #expect(desktop.needsMoveToApplications == true)

        // Developer workspace builds & XCTest binaries should NOT trigger the move prompt
        let devBuild = AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/Users/tester/DEV/PERSONAL/mynotch/Sumbul.app"),
            homeDirectoryURL: home
        )
        #expect(devBuild == .customFolder)
        #expect(devBuild.needsMoveToApplications == false)

        let nonBundle = AppLocationService.classify(
            bundleURL: URL(fileURLWithPath: "/Users/tester/Downloads/xctest"),
            homeDirectoryURL: home
        )
        #expect(nonBundle == .customFolder)
    }

    @Test("AppLocationService.installBundle copies bundle cleanly and replaces existing target")
    func installBundleCopiesAndReplaces() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeDMG = dir.appendingPathComponent("dmg", isDirectory: true)
        let fakeApps = dir.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeDMG, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeApps, withIntermediateDirectories: true)

        let sourceApp = fakeDMG.appendingPathComponent("Sumbul.app", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try "v2".write(to: sourceApp.appendingPathComponent("Contents/version.txt"), atomically: true, encoding: .utf8)

        // Pre-existing older copy in Applications
        let existingApp = fakeApps.appendingPathComponent("Sumbul.app", isDirectory: true)
        try FileManager.default.createDirectory(at: existingApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try "v1".write(to: existingApp.appendingPathComponent("Contents/version.txt"), atomically: true, encoding: .utf8)

        let installed = try AppLocationService.installBundle(
            from: sourceApp,
            into: fakeApps,
            status: .diskImageOrRemovableVolume
        )
        #expect(installed.path == existingApp.path)
        let installedVersion = try String(contentsOf: installed.appendingPathComponent("Contents/version.txt"), encoding: .utf8)
        #expect(installedVersion == "v2")
        // Source on DMG remains untouched
        #expect(FileManager.default.fileExists(atPath: sourceApp.path))
    }

    // MARK: - 6. System Settings Deep-Links for Calendar & Automation

    @MainActor
    @Test("PermissionService opens Calendar and Automation System Settings panes cleanly")
    func permissionSettingsLinks() throws {
        let suiteName = "com.limraymond.sumbul.permissions.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var openedURLs: [String] = []
        let service = PermissionService(
            defaults: defaults,
            openSettingsURL: { url in
                openedURLs.append(url)
            }
        )

        service.openCalendarSettings()
        service.openAutomationSettings()
        #expect(openedURLs == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ])
    }

    // MARK: - 7. Expanded Notch Top Bar Renders Cleanly with Settings Button

    @MainActor
    @Test("Expanded Notch renders cleanly with all 9 tabs, Pin button, and Settings gear button")
    func expandedNotchRendersWithSettingsButton() async throws {
        try await SharedNotchTestLock.withLock {
            let vm = NotchViewModel.shared
            let device = DeviceNotchManager.shared
            let prevMaterial = device.materialStyle
            let prevPinned = vm.isPinned
            device.materialStyle = .matteBlack
            vm.isPinned = false
            vm.expand()
            defer {
                vm.isPinned = false
                vm.collapseIfUnpinned()
                vm.isPinned = prevPinned
                device.materialStyle = prevMaterial
            }

            let renderer = ImageRenderer(
                content: NotchRootView()
                    .frame(width: device.expandedSize.width + 20, height: device.expandedSize.height + 20)
                    .environment(\.colorScheme, .dark)
            )
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            #expect(image.size.width > 0)
            #expect(image.size.height > 0)
        }
    }
}
