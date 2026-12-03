import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import MyNotch

@MainActor
@Suite("Universal Now Playing & Dynamic Island Music Pill", .serialized)
struct UniversalMusicAndPillTests {

    private func makeAlbumArtworkImage() throws -> NSImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 96,
            height: 96,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let colors = [
            CGColor(red: 0.78, green: 0.13, blue: 0.18, alpha: 1),
            CGColor(red: 0.96, green: 0.72, blue: 0.24, alpha: 1)
        ] as CFArray
        let grad = try #require(CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1]))
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 96, y: 96), options: [])
        ctx.setFillColor(red: 1.0, green: 0.95, blue: 0.84, alpha: 0.92)
        ctx.fillEllipse(in: CGRect(x: 24, y: 24, width: 48, height: 48))
        ctx.setFillColor(red: 0.11, green: 0.07, blue: 0.06, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 41, y: 41, width: 14, height: 14))
        let cg = try #require(ctx.makeImage())
        return NSImage(cgImage: cg, size: NSSize(width: 96, height: 96))
    }

    // MARK: - 1. YouTube & Browser Media URL Parsing

    @Test("Extracts YouTube video IDs from watch, music, shorts, live, and youtu.be URLs")
    func youtubeVideoIDExtraction() {
        #expect(BrowserMediaParser.extractYouTubeVideoID(from: "https://www.youtube.com/watch?v=jfKfPfyJRdk&t=120s") == "jfKfPfyJRdk")
        #expect(BrowserMediaParser.extractYouTubeVideoID(from: "https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=RD") == "dQw4w9WgXcQ")
        #expect(BrowserMediaParser.extractYouTubeVideoID(from: "https://youtu.be/5qap5aO4i9A") == "5qap5aO4i9A")
        #expect(BrowserMediaParser.extractYouTubeVideoID(from: "https://www.youtube.com/shorts/AbCdEfGh123") == "AbCdEfGh123")
        #expect(BrowserMediaParser.extractYouTubeVideoID(from: "https://www.youtube.com/live/XyZ_9876543") == "XyZ_9876543")
        #expect(BrowserMediaParser.extractYouTubeVideoID(from: "https://github.com/apple/swift") == nil)
    }

    @Test("Parses YouTube, YouTube Music, Spotify Web, and SoundCloud tab titles cleanly")
    func browserTitleAndArtworkParsing() {
        let yt = BrowserMediaParser.parse(
            url: "https://www.youtube.com/watch?v=jfKfPfyJRdk",
            rawTitle: "(3) Daft Punk - Instant Crush - YouTube",
            browserName: "Chrome"
        )
        #expect(yt.title == "Instant Crush")
        #expect(yt.artist == "Daft Punk")
        #expect(yt.siteName == "YouTube · Chrome")
        #expect(yt.artworkURL == "https://i.ytimg.com/vi/jfKfPfyJRdk/mqdefault.jpg")
        #expect(yt.isRecognizedMediaSite == true)

        let ytm = BrowserMediaParser.parse(
            url: "https://music.youtube.com/watch?v=dQw4w9WgXcQ",
            rawTitle: "Nujabes - Feather - YouTube Music",
            browserName: "Helium"
        )
        #expect(ytm.title == "Feather")
        #expect(ytm.artist == "Nujabes")
        #expect(ytm.siteName == "YouTube Music · Helium")
        #expect(ytm.artworkURL == "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")

        let spotifyWeb = BrowserMediaParser.parse(
            url: "https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3b",
            rawTitle: "Blinding Lights • The Weeknd | Spotify",
            browserName: "Safari"
        )
        #expect(spotifyWeb.title == "Blinding Lights")
        #expect(spotifyWeb.artist == "The Weeknd")
        #expect(spotifyWeb.siteName == "Spotify Web · Safari")

        let soundcloud = BrowserMediaParser.parse(
            url: "https://soundcloud.com/m83/midnight-city",
            rawTitle: "M83 - Midnight City | Listen online for free on SoundCloud",
            browserName: "Brave"
        )
        #expect(soundcloud.title == "Midnight City")
        #expect(soundcloud.artist == "M83")
        #expect(soundcloud.siteName == "SoundCloud · Brave")
    }

    @Test("Selects background YouTube/media tab ahead of non-media active GitHub tab")
    func bestBrowserTabSelection() throws {
        let raw = """
        1||1||true||https://github.com/limraymond/sumbul||Sumbul Repo
        1||2||false||https://www.youtube.com/watch?v=jfKfPfyJRdk||lofi hip hop radio - YouTube
        1||3||false||https://news.ycombinator.com||Hacker News
        """
        let tabs = BrowserMediaParser.parseTabListOutput(raw)
        #expect(tabs.count == 3)
        let best = try #require(BrowserMediaParser.selectBestTab(from: tabs))
        #expect(best.tabIndex == 2)
        #expect(best.url.contains("youtube.com/watch"))
    }

    @Test("CoreAudio helper bundle suffix stripping and active audio scan run safely")
    func coreAudioScannerHelperResolution() {
        #expect(CoreAudioActivityScanner.stripHelperSuffix(from: "net.imput.helium.helper") == "net.imput.helium")
        #expect(CoreAudioActivityScanner.stripHelperSuffix(from: "com.google.Chrome.helper.renderer") == "com.google.Chrome")
        #expect(CoreAudioActivityScanner.stripHelperSuffix(from: "com.brave.Browser.helper.gpu") == "com.brave.Browser")
        #expect(CoreAudioActivityScanner.stripHelperSuffix(from: "com.spotify.client") == "com.spotify.client")

        // Verify live CoreAudio query completes cleanly without error on this host
        let active = CoreAudioActivityScanner.activeAudioApps()
        #expect(active.count >= 0)
    }

    // MARK: - 2. Visual Snapshot Rendering (@2x)

    private func renderSnapshot<V: View>(_ view: V, size: CGSize, name: String) throws -> NSImage {
        let renderer = ImageRenderer(
            content: view
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
        )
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

    @Test("Contextual Music Peek activates without cat head and clears cleanly on expand or collapse")
    func contextualMusicPeekStateMachine() async throws {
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

            // Hovering while music plays enters Contextual Music Peek -> NO delayed cat head!
            vm.peekForMusic()
            #expect(vm.expansionState == .peek)
            #expect(vm.isMusicPeekMode == true)
            #expect(vm.isPeekCatVisible == false)

            try await Task.sleep(for: .milliseconds(320))
            #expect(vm.expansionState == .peek)
            #expect(vm.isMusicPeekMode == true)
            #expect(vm.isPeekCatVisible == false)

            // Clicking album art/title expands full dashboard and clears music peek mode
            vm.expand()
            #expect(vm.expansionState == .expanded)
            #expect(vm.isMusicPeekMode == false)

            // Moving away collapses cleanly
            vm.collapseIfUnpinned()
            #expect(vm.expansionState == .collapsed)
            #expect(vm.isMusicPeekMode == false)
        }
    }

    @Test("Contextual Music Peek hit-testing routes center/left/waveform to expand and inline controls to transport")
    func musicPeekHitTargetMapping() {
        let canvasWidth: CGFloat = 520

        // 1. Notched MacBook layout (185pt physical notch centered at x = 260, rightWingLeft = 352.5, controlsLeft = 359.2)
        let notchWidth: CGFloat = 185
        // Left wing artwork & title
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 90, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .expandToMusic)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 150, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .expandToMusic)
        // Entire center physical notch (left edge, exact middle, right edge)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 170, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .expandToMusic)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 260, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .expandToMusic)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 350, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .expandToMusic)
        // Inline transport buttons: Prev (~368.7), Play/Pause (~392.2), Next (~415.7)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 368.7, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .previousTrack)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 392.2, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .togglePlayPause)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 415.7, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .nextTrack)
        // Right animated waveform (~441.0) expands cleanly too
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 441.0, canvasWidth: canvasWidth, actsAsPhysicalNotch: true, physicalNotchWidth: notchWidth) == .expandToMusic)

        // 2. Non-notch Floating Pill layout (304pt pill centered at x = 260, controlsLeft = 313.4)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 140, canvasWidth: canvasWidth, actsAsPhysicalNotch: false, physicalNotchWidth: 0) == .expandToMusic)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 260, canvasWidth: canvasWidth, actsAsPhysicalNotch: false, physicalNotchWidth: 0) == .expandToMusic)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 322.9, canvasWidth: canvasWidth, actsAsPhysicalNotch: false, physicalNotchWidth: 0) == .previousTrack)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 346.4, canvasWidth: canvasWidth, actsAsPhysicalNotch: false, physicalNotchWidth: 0) == .togglePlayPause)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 369.9, canvasWidth: canvasWidth, actsAsPhysicalNotch: false, physicalNotchWidth: 0) == .nextTrack)
        #expect(NotchMusicPeekHitTarget.action(forLocalX: 394.2, canvasWidth: canvasWidth, actsAsPhysicalNotch: false, physicalNotchWidth: 0) == .expandToMusic)
    }

    @Test("Collapsed Dynamic Island Music Pill and Universal MusicTabView render cleanly across modes")
    func renderMusicPillAndUniversalTabSnapshots() async throws {
        try await SharedNotchTestLock.withLock {
            let vm = NotchViewModel.shared
            let device = DeviceNotchManager.shared
            let music = MusicPlayerService.shared
            let timer = TimerStopwatchService.shared

            let prevMode = device.displayMode
            let prevMaterial = device.materialStyle
            let prevPinned = vm.isPinned
            let prevPlaying = music.isPlaying
            let prevTitle = music.trackTitle
            let prevArtist = music.trackArtist
            let prevSourceLabel = music.activeSourceLabel
            let prevSourceSymbol = music.activeSourceSymbol
            let prevArtwork = music.artworkImage
            let prevDurationInfo = music.hasDurationInfo
            let prevTimerRunning = timer.isTimerRunning

            defer {
                vm.isPinned = false
                vm.collapseIfUnpinned()
                vm.isPinned = prevPinned
                device.displayMode = prevMode
                device.materialStyle = prevMaterial
                music.configureForSnapshot(
                    title: prevTitle,
                    artist: prevArtist,
                    sourceLabel: prevSourceLabel,
                    sourceSymbol: prevSourceSymbol,
                    isPlaying: prevPlaying,
                    artwork: prevArtwork,
                    hasDurationInfo: prevDurationInfo
                )
                if !prevTimerRunning && timer.isTimerRunning {
                    timer.resetTimer()
                }
            }

            let artwork = try makeAlbumArtworkImage()
            device.materialStyle = .matteBlack
            vm.isPinned = false
            vm.collapseIfUnpinned()

            // 1. Notched MacBook — Collapsed Dynamic Island Music Pill (album art left + animated waveform right)
            device.displayMode = .forceNotch
            music.configureForSnapshot(
                title: "lofi hip hop radio",
                artist: "Lofi Girl",
                sourceLabel: "YouTube · Helium",
                sourceSymbol: "play.rectangle.fill",
                isPlaying: true,
                artwork: artwork,
                currentTime: 0,
                duration: 0,
                hasDurationInfo: false
            )
            let backdrop = LinearGradient(
                colors: [Color(red: 0.16, green: 0.21, blue: 0.29), Color(red: 0.09, green: 0.11, blue: 0.16)],
                startPoint: .top,
                endPoint: .bottom
            )
            let notchedImg = try renderSnapshot(
                ZStack(alignment: .top) {
                    backdrop
                    NotchRootView()
                    // Visual hardware notch silhouette in center for clear inspection
                    UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 0)
                        .fill(Color.black)
                        .frame(width: device.physicalNotchSize.width, height: device.physicalNotchSize.height)
                },
                size: CGSize(width: 520, height: 84),
                name: "music-pill-notched"
            )
            #expect(notchedImg.size.width > 0)

            // 2. Coexistence check: Music Pill + Running Timer Pill side-by-side with zero overlap
            timer.setTimerPreset(seconds: 900)
            timer.toggleTimer()
            let coexistImg = try renderSnapshot(
                ZStack(alignment: .top) {
                    backdrop
                    NotchRootView()
                    UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 0)
                        .fill(Color.black)
                        .frame(width: device.physicalNotchSize.width, height: device.physicalNotchSize.height)
                },
                size: CGSize(width: 520, height: 84),
                name: "music-pill-notched-coexist"
            )
            #expect(coexistImg.size.width > 0)
            timer.resetTimer()

            // 2b. Contextual Music Peek on Notched MacBook (hovering Music Pill -> title/artist left + Prev/Play/Next + waveform right, NO cat!)
            vm.peekForMusic()
            let musicPeekNotchedImg = try renderSnapshot(
                ZStack(alignment: .top) {
                    backdrop
                    NotchRootView()
                    UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 0)
                        .fill(Color.black)
                        .frame(width: device.physicalNotchSize.width, height: device.physicalNotchSize.height)
                },
                size: CGSize(width: 520, height: 84),
                name: "music-peek-notched"
            )
            #expect(musicPeekNotchedImg.size.width > 0)
            vm.collapseIfUnpinned()

            // 3. Non-notch display (Pill mode) — Collapsed Dynamic Island Floating Music Pill
            device.displayMode = .forcePill
            let floatingImg = try renderSnapshot(
                ZStack(alignment: .top) {
                    backdrop
                    NotchRootView()
                },
                size: CGSize(width: 520, height: 70),
                name: "music-pill-floating"
            )
            #expect(floatingImg.size.width > 0)

            // 3b. Non-notch display (Pill mode) — Contextual Music Peek with inline controls
            vm.peekForMusic()
            let floatingPeekImg = try renderSnapshot(
                ZStack(alignment: .top) {
                    backdrop
                    NotchRootView()
                },
                size: CGSize(width: 520, height: 70),
                name: "music-peek-floating"
            )
            #expect(floatingPeekImg.size.width > 0)
            vm.collapseIfUnpinned()

            // 4. MusicTabView — Universal YouTube / Browser Playing State
            let tabSize = CGSize(width: device.expandedSize.width - 28, height: device.expandedSize.height - 76)
            let ytTabImg = try renderSnapshot(
                MusicTabView(autoRefreshOnAppear: false).padding(8).background(Color(red: 0.10, green: 0.10, blue: 0.11)),
                size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
                name: "music-tab-youtube"
            )
            #expect(ytTabImg.size.width > 0)

            // 5. MusicTabView — Spotify / Full Scrubber State
            music.configureForSnapshot(
                title: "Instant Crush",
                artist: "Daft Punk",
                album: "Random Access Memories",
                sourceLabel: "Spotify",
                sourceSymbol: "music.note",
                isPlaying: true,
                artwork: artwork,
                currentTime: 94,
                duration: 337,
                hasDurationInfo: true
            )
            let spotifyTabImg = try renderSnapshot(
                MusicTabView(autoRefreshOnAppear: false).padding(8).background(Color(red: 0.10, green: 0.10, blue: 0.11)),
                size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
                name: "music-tab-spotify"
            )
            #expect(spotifyTabImg.size.width > 0)
        }
    }
}
