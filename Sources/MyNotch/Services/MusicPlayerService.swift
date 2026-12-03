import AppKit
import AVFoundation
import Combine
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MusicSource: String, CaseIterable, Identifiable {
    case auto = "Auto (Universal)"
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
    case browser = "Browser / YouTube"
    case vlc = "VLC / Video"
    case builtIn = "Focus Synth / Local"

    public var id: String { rawValue }
}

public struct AmbientPreset: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let artist: String
    public let baseFreq: Float
    public let chordFreqs: [Float]
}

public struct LyricLine: Identifiable, Equatable {
    public let id: Int
    public let time: TimeInterval
    public let text: String
}

private struct LRCLibResponse: Decodable {
    let plainLyrics: String?
    let syncedLyrics: String?
    let instrumental: Bool?
}

private struct NetEaseSearchResponse: Decodable {
    struct Result: Decodable {
        let songs: [Song]?
    }
    struct Song: Decodable {
        let id: Int
        let name: String
        let ar: [Artist]?
        let al: Album?
    }
    struct Artist: Decodable {
        let name: String
    }
    struct Album: Decodable {
        let name: String?
    }
    let result: Result?
}

private struct NetEaseLyricResponse: Decodable {
    struct LrcItem: Decodable {
        let lyric: String?
    }
    let lrc: LrcItem?
    let nolyric: Bool?
}

@MainActor
public final class MusicPlayerService: ObservableObject {
    public static let shared = MusicPlayerService()

    @Published public var selectedSource: MusicSource = .auto {
        didSet {
            refreshState()
        }
    }

    @Published public private(set) var activeSourceLabel: String = "Focus Synth"
    @Published public private(set) var activeSourceSymbol: String = "waveform"
    @Published public private(set) var trackTitle: String = "Midnight Focus Pad"
    @Published public private(set) var trackArtist: String = "Sumbul Ambient"
    @Published public private(set) var albumName: String = "Soundscapes"
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 180
    @Published public private(set) var hasDurationInfo: Bool = true
    @Published public private(set) var artworkImage: NSImage? = nil
    /// Bundle ID of the currently tracked external player/browser (used to focus the app on tap).
    @Published public private(set) var activeSourceBundleID: String? = nil

    // Lyrics State
    @Published public private(set) var lyrics: [LyricLine] = []
    @Published public private(set) var isLoadingLyrics: Bool = false
    @Published public private(set) var currentLyricIndex: Int = 0

    public static let onlineLyricsEnabledKey = "MyNotch.onlineLyricsEnabled"

    /// Opt-in by default (`false`) so track titles are never sent to third-party lyric services without explicit consent.
    public static func resolvedOnlineLyricsEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: onlineLyricsEnabledKey) as? Bool ?? false
    }

    /// Returns true only when the user explicitly opted into online lyrics AND the active track is not a local audio file or built-in synth.
    public static func shouldFetchOnlineLyrics(
        onlineLyricsEnabled: Bool,
        isLocalAudioFile: Bool,
        isBuiltInSource: Bool,
        title: String
    ) -> Bool {
        guard onlineLyricsEnabled, !isLocalAudioFile, !isBuiltInSource else { return false }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Online lyrics send the song title and artist to third-party providers, so they are strictly opt-in.
    @Published public var onlineLyricsEnabled: Bool = MusicPlayerService.resolvedOnlineLyricsEnabled() {
        didSet {
            UserDefaults.standard.set(onlineLyricsEnabled, forKey: Self.onlineLyricsEnabledKey)
            if onlineLyricsEnabled {
                reloadLyrics()
            } else {
                lyricsTask?.cancel()
                lyricsTask = nil
                lastLyricsKey = ""
                lyricsCache.removeAll(keepingCapacity: false)
                lyrics = []
                isLoadingLyrics = false
                refreshState()
            }
        }
    }

    @Published public var volume: Float = 0.7 {
        didSet {
            applyVolume()
        }
    }

    public let presets: [AmbientPreset] = [
        AmbientPreset(
            id: "midnight",
            title: "Midnight Focus Pad",
            artist: "Sumbul Ambient",
            baseFreq: 130.81,
            chordFreqs: [130.81, 196.00, 246.94, 293.66]
        ),
        AmbientPreset(
            id: "aurora",
            title: "Aurora Borealis Drift",
            artist: "Sumbul Ambient",
            baseFreq: 146.83,
            chordFreqs: [146.83, 220.00, 261.63, 329.63]
        ),
        AmbientPreset(
            id: "nebula",
            title: "Deep Space Binaural",
            artist: "Sumbul Ambient",
            baseFreq: 110.00,
            chordFreqs: [110.00, 164.81, 220.00, 246.94]
        )
    ]

    @Published public private(set) var currentPresetIndex: Int = 0
    private var audioPlayer: AVAudioPlayer?
    private var localFileURL: URL?

    private var lastArtworkKey: String = ""
    private var artworkCache: [String: NSImage] = [:]

    private var lastLyricsKey: String = ""
    private var lyricsCache: [String: [LyricLine]] = [:]
    private var lyricsTask: Task<Void, Never>?
    private let scriptRunner = AppleScriptRunner()
    private var isPlayerQueryInFlight = false

    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var lastSynthTickUptime: TimeInterval?

    private var pollTimer: Timer?
    private var backgroundAudioTimer: Timer?
    private var isNotchExpanded: Bool = false
    private var isModuleEnabled: Bool = true
    private var isMusicTabActive: Bool = false
    private var isHomeActive: Bool = true

    // Universal Now Playing state
    private var lastActiveExternalApp: ActiveAudioProcess?
    private var activeBrowserTab: (kind: MediaAppKind, windowIndex: Int, tabIndex: Int)?
    private var browserJSSupported: [String: Bool] = [:]
    private var youtubeOEmbedCache: [String: (title: String, author: String)] = [:]
    private var inFlightYouTubeOEmbed = Set<String>()
    private var lastUniversalArtworkAppBundleID: String?

    /// True whenever the Collapsed Dynamic Island Music Pill should appear around the physical notch.
    public var shouldShowCollapsedPill: Bool {
        isModuleEnabled && isPlaying
    }

    private init() {
        applyPresetMetadata()
    }

    public func activateSourceApp() {
        guard let bundleID = activeSourceBundleID,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            return
        }
        app.activate()
    }

    /// Snapshot/testing helper to configure player presentation cleanly without mutating live external media apps.
    public func configureForSnapshot(
        title: String,
        artist: String,
        album: String = "",
        sourceLabel: String,
        sourceSymbol: String = "music.note",
        isPlaying: Bool,
        artwork: NSImage? = nil,
        currentTime: Double = 42,
        duration: Double = 180,
        hasDurationInfo: Bool = true
    ) {
        self.trackTitle = title
        self.trackArtist = artist
        self.albumName = album
        self.activeSourceLabel = sourceLabel
        self.activeSourceSymbol = sourceSymbol
        self.isPlaying = isPlaying
        self.artworkImage = artwork
        self.currentTime = currentTime
        self.duration = duration
        self.hasDurationInfo = hasDurationInfo
    }

    public func onNotchExpansionChanged(isExpanded: Bool) {
        self.isNotchExpanded = isExpanded
        if isExpanded && isModuleEnabled && (isMusicTabActive || isHomeActive) {
            refreshState()
        }
        updatePollTimerState()
    }

    public func applyLifecycleState(
        isModuleEnabled: Bool,
        isMusicTabActive: Bool,
        isHomeActive: Bool,
        isNotchExpanded: Bool
    ) {
        self.isModuleEnabled = isModuleEnabled
        self.isMusicTabActive = isMusicTabActive
        self.isHomeActive = isHomeActive
        self.isNotchExpanded = isNotchExpanded

        if !isModuleEnabled {
            pollTimer?.invalidate()
            pollTimer = nil
            backgroundAudioTimer?.invalidate()
            backgroundAudioTimer = nil
            lyricsTask?.cancel()
            lyricsTask = nil
            isLoadingLyrics = false
            stopSynthEngine()
            audioPlayer?.stop()
            audioPlayer = nil
            isPlaying = false
            artworkImage = nil
            lastArtworkKey = ""
            artworkCache.removeAll(keepingCapacity: false)
            lyrics.removeAll(keepingCapacity: false)
            lyricsCache.removeAll(keepingCapacity: false)
            lastLyricsKey = ""
            scriptRunner.purgeCache()
            return
        }

        // Release lyrics from RAM whenever the user is not on the Music tab
        if !isMusicTabActive {
            lyricsTask?.cancel()
            lyricsTask = nil
            if isLoadingLyrics {
                isLoadingLyrics = false
            }
            if !lyrics.isEmpty {
                lyrics.removeAll(keepingCapacity: false)
            }
            lastLyricsKey = ""
        }

        // Keep artwork alive while music is playing so the Collapsed Dynamic Island Music Pill stays sharp;
        // release it when idle and neither Music nor Home is visible.
        if !isMusicTabActive && !isHomeActive && !isPlaying {
            artworkImage = nil
            lastArtworkKey = ""
            artworkCache.removeAll(keepingCapacity: false)
        } else if isNotchExpanded {
            refreshState()
        }

        updatePollTimerState()
    }

    private func updatePollTimerState() {
        guard isModuleEnabled else {
            pollTimer?.invalidate()
            pollTimer = nil
            backgroundAudioTimer?.invalidate()
            backgroundAudioTimer = nil
            return
        }

        let needsForegroundPoll = (isNotchExpanded && (isMusicTabActive || isHomeActive))
            || audioEngine != nil
            || (audioPlayer?.isPlaying == true)

        if needsForegroundPoll {
            backgroundAudioTimer?.invalidate()
            backgroundAudioTimer = nil
            if pollTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.refreshState()
                    }
                }
                timer.tolerance = 0.09
                pollTimer = timer
            }
        } else {
            pollTimer?.invalidate()
            pollTimer = nil
            // Ultra-lightweight CoreAudio-only watcher while notch is collapsed so the
            // Dynamic Island Music Pill appears immediately when Spotify, Apple Music, YouTube, or VLC plays,
            // while executing ZERO AppleScript whenever the Mac is silent.
            if backgroundAudioTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.pollBackgroundAudioIfNeeded()
                    }
                }
                timer.tolerance = 0.35
                backgroundAudioTimer = timer
            }
        }
    }

    /// Runs while the notch is collapsed: inspects public CoreAudio process output in ~0.1 ms.
    /// Executes ZERO AppleScript if no external media app is outputting audio and nothing is playing.
    private func pollBackgroundAudioIfNeeded() {
        guard isModuleEnabled, !isNotchExpanded else { return }
        let activeAudio = CoreAudioActivityScanner.activeAudioApps()
        if !activeAudio.isEmpty || isPlaying {
            refreshState(prefetchedAudioApps: activeAudio)
        }
    }

    private enum ResolvedMediaTarget: Equatable {
        case spotify
        case appleMusic
        case vlc
        case quickTime
        case browser(ActiveAudioProcess, isAudioOutputActive: Bool)
        case genericApp(ActiveAudioProcess, isAudioOutputActive: Bool)
        case builtIn
    }

    public func togglePlayPause() {
        let target = resolveTarget(activeAudioApps: CoreAudioActivityScanner.activeAudioApps())
        switch target {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to playpause
            end if
            """)
            scheduleDelayedRefresh(0.18)
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to playpause
            end if
            """)
            scheduleDelayedRefresh(0.18)
        case .vlc:
            runAppleScript(UniversalMediaScripts.vlcPlayPauseScript)
            scheduleDelayedRefresh(0.20)
        case .quickTime:
            runAppleScript(UniversalMediaScripts.quickTimePlayPauseScript)
            scheduleDelayedRefresh(0.20)
        case .browser(let app, _):
            performBrowserControl(app: app, action: .playPause, fallbackKey: .playPause)
        case .genericApp:
            SystemMediaKeyController.send(.playPause)
            scheduleDelayedRefresh(0.25)
        case .builtIn:
            toggleBuiltInPlayback()
        }
    }

    public func nextTrack() {
        let target = resolveTarget(activeAudioApps: CoreAudioActivityScanner.activeAudioApps())
        switch target {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to next track
            end if
            """)
            scheduleDelayedRefresh(0.25)
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to next track
            end if
            """)
            scheduleDelayedRefresh(0.25)
        case .vlc:
            runAppleScript(UniversalMediaScripts.vlcNextScript)
            scheduleDelayedRefresh(0.25)
        case .quickTime:
            let nextSec = min(duration, currentTime + 10)
            runAppleScript(UniversalMediaScripts.quickTimeSeekScript(seconds: Int(nextSec)))
            currentTime = nextSec
            scheduleDelayedRefresh(0.25)
        case .browser(let app, _):
            performBrowserControl(app: app, action: .next, fallbackKey: .next)
        case .genericApp:
            SystemMediaKeyController.send(.next)
            scheduleDelayedRefresh(0.25)
        case .builtIn:
            localFileURL = nil
            audioPlayer?.stop()
            audioPlayer = nil
            currentPresetIndex = (currentPresetIndex + 1) % presets.count
            applyPresetMetadata()
            if isPlaying {
                startSynthEngine()
            }
        }
    }

    public func previousTrack() {
        let target = resolveTarget(activeAudioApps: CoreAudioActivityScanner.activeAudioApps())
        switch target {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to previous track
            end if
            """)
            scheduleDelayedRefresh(0.25)
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to previous track
            end if
            """)
            scheduleDelayedRefresh(0.25)
        case .vlc:
            runAppleScript(UniversalMediaScripts.vlcPreviousScript)
            scheduleDelayedRefresh(0.25)
        case .quickTime:
            let prevSec = max(0, currentTime - 10)
            runAppleScript(UniversalMediaScripts.quickTimeSeekScript(seconds: Int(prevSec)))
            currentTime = prevSec
            scheduleDelayedRefresh(0.25)
        case .browser(let app, _):
            performBrowserControl(app: app, action: .previous, fallbackKey: .previous)
        case .genericApp:
            SystemMediaKeyController.send(.previous)
            scheduleDelayedRefresh(0.25)
        case .builtIn:
            localFileURL = nil
            audioPlayer?.stop()
            audioPlayer = nil
            currentPresetIndex = (currentPresetIndex - 1 + presets.count) % presets.count
            applyPresetMetadata()
            if isPlaying {
                startSynthEngine()
            }
        }
    }

    public func seek(to seconds: Double) {
        let clamped = max(0, min(duration, seconds))
        let target = resolveTarget(activeAudioApps: CoreAudioActivityScanner.activeAudioApps())
        switch target {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to set player position to \(Int(clamped))
            end if
            """)
            currentTime = clamped
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to set player position to \(Int(clamped))
            end if
            """)
            currentTime = clamped
        case .vlc:
            runAppleScript(UniversalMediaScripts.vlcSeekScript(seconds: Int(clamped)))
            currentTime = clamped
        case .quickTime:
            runAppleScript(UniversalMediaScripts.quickTimeSeekScript(seconds: Int(clamped)))
            currentTime = clamped
        case .browser(let app, _):
            guard hasDurationInfo,
                  let tab = activeBrowserTab,
                  tab.kind.bundleID == app.bundleID,
                  browserJSSupported[app.bundleID] != false,
                  let script = UniversalMediaScripts.browserDOMControlScript(
                    kind: tab.kind,
                    windowIndex: tab.windowIndex,
                    tabIndex: tab.tabIndex,
                    action: .seek(clamped)
                  ) else {
                return
            }
            runAppleScript(script)
            currentTime = clamped
        case .genericApp:
            return
        case .builtIn:
            if let player = audioPlayer {
                player.currentTime = clamped
            }
            currentTime = clamped
        }
        updateCurrentLyricIndex()
    }

    private func scheduleDelayedRefresh(_ delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshState()
            }
        }
    }

    private func performBrowserControl(
        app: ActiveAudioProcess,
        action: UniversalMediaScripts.BrowserControlAction,
        fallbackKey: SystemMediaKey
    ) {
        if let tab = activeBrowserTab,
           tab.kind.bundleID == app.bundleID,
           browserJSSupported[app.bundleID] != false,
           let script = UniversalMediaScripts.browserDOMControlScript(
            kind: tab.kind,
            windowIndex: tab.windowIndex,
            tabIndex: tab.tabIndex,
            action: action
           ) {
            Task { [weak self] in
                guard let self else { return }
                let output = await self.scriptRunner.run(script)
                if let str = output?.string, str == "ok" {
                    self.browserJSSupported[app.bundleID] = true
                } else {
                    if output == nil {
                        self.browserJSSupported[app.bundleID] = false
                    }
                    SystemMediaKeyController.send(fallbackKey)
                }
                self.scheduleDelayedRefresh(0.25)
            }
            return
        }

        SystemMediaKeyController.send(fallbackKey)
        scheduleDelayedRefresh(0.25)
    }

    public func openLocalAudioFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose Audio File"
        panel.allowedContentTypes = [.audio, .mp3, .mpeg4Audio, .wav]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            loadAudioFile(url: url)
        }
    }

    public func loadAudioFile(url: URL) {
        stopSynthEngine()
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = volume
            player.prepareToPlay()
            player.play()
            self.audioPlayer = player
            self.localFileURL = url
            self.activeSourceLabel = "Local Audio"
            self.trackTitle = url.deletingPathExtension().lastPathComponent
            self.trackArtist = "Local Audio"
            self.albumName = url.lastPathComponent
            self.duration = max(player.duration, 1)
            self.currentTime = 0
            self.isPlaying = true
            self.selectedSource = .builtIn
            updatePollTimerState()
            extractLocalFileArtwork(url: url)
            // Never send private local audio filenames to external lyrics services
            lyricsTask?.cancel()
            lyricsTask = nil
            lastLyricsKey = ""
            lyrics = []
            isLoadingLyrics = false
        } catch {
            print("Failed to load audio file: \(error)")
        }
    }

    private func extractLocalFileArtwork(url: URL) {
        let asset = AVURLAsset(url: url)
        Task {
            do {
                let metadata = try await asset.load(.commonMetadata)
                for item in metadata where item.commonKey == .commonKeyArtwork {
                    if let data = try await item.load(.dataValue),
                       let image = Self.downsampledArtwork(from: data) {
                        await MainActor.run {
                            self.artworkImage = image
                        }
                        return
                    }
                }
                await MainActor.run {
                    self.artworkImage = nil
                }
            } catch {
                await MainActor.run {
                    self.artworkImage = nil
                }
            }
        }
    }

    private func target(for app: ActiveAudioProcess, isAudioOutputActive: Bool) -> ResolvedMediaTarget {
        switch app.kind {
        case .spotify: return .spotify
        case .appleMusic: return .appleMusic
        case .vlc: return .vlc
        case .quickTime: return .quickTime
        case .safari, .chromium: return .browser(app, isAudioOutputActive: isAudioOutputActive)
        case .generic: return .genericApp(app, isAudioOutputActive: isAudioOutputActive)
        }
    }

    private func resolveTarget(activeAudioApps: [ActiveAudioProcess]) -> ResolvedMediaTarget {
        switch selectedSource {
        case .builtIn:
            return .builtIn

        case .appleMusic:
            return isAppRunning(bundleID: "com.apple.Music") ? .appleMusic : .builtIn

        case .spotify:
            return isAppRunning(bundleID: "com.spotify.client") ? .spotify : .builtIn

        case .vlc:
            if let activeVideo = activeAudioApps.first(where: { $0.kind.isVideoPlayer }) {
                lastActiveExternalApp = activeVideo
                return target(for: activeVideo, isAudioOutputActive: true)
            }
            if let runningVideo = CoreAudioActivityScanner.runningVideoPlayers().first {
                lastActiveExternalApp = runningVideo
                return target(for: runningVideo, isAudioOutputActive: false)
            }
            return .builtIn

        case .browser:
            if let activeBrowser = activeAudioApps.first(where: { $0.kind.isBrowser }) {
                lastActiveExternalApp = activeBrowser
                return .browser(activeBrowser, isAudioOutputActive: true)
            }
            if let prev = lastActiveExternalApp, prev.kind.isBrowser, isAppRunning(bundleID: prev.bundleID) {
                return .browser(prev, isAudioOutputActive: false)
            }
            if let runningBrowser = CoreAudioActivityScanner.runningBrowsers().first {
                lastActiveExternalApp = runningBrowser
                return .browser(runningBrowser, isAudioOutputActive: false)
            }
            return .builtIn

        case .auto:
            // 1. Built-in synth or local file wins when actively playing
            if audioEngine != nil || (audioPlayer?.isPlaying == true) {
                return .builtIn
            }
            // 2. Any app actively outputting audio through CoreAudio wins immediately
            if let primaryActive = activeAudioApps.first {
                lastActiveExternalApp = primaryActive
                return target(for: primaryActive, isAudioOutputActive: true)
            }
            // 3. Keep showing the last active external player/browser while paused so user can resume cleanly
            if let prev = lastActiveExternalApp, isAppRunning(bundleID: prev.bundleID) {
                return target(for: prev, isAudioOutputActive: false)
            }
            // 4. Fallback to running Spotify, Apple Music, or VLC/QuickTime
            if isAppRunning(bundleID: "com.spotify.client") {
                return .spotify
            }
            if isAppRunning(bundleID: "com.apple.Music") {
                return .appleMusic
            }
            if let videoPlayer = CoreAudioActivityScanner.runningVideoPlayers().first {
                return target(for: videoPlayer, isAudioOutputActive: false)
            }
            return .builtIn
        }
    }

    /// Asks for one bundle id instead of copying the whole process list, since this runs several times per poll tick
    private func isAppRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    public func refreshState(prefetchedAudioApps: [ActiveAudioProcess]? = nil) {
        let activeAudio = prefetchedAudioApps ?? CoreAudioActivityScanner.activeAudioApps()
        let resolved = resolveTarget(activeAudioApps: activeAudio)
        switch resolved {
        case .spotify:
            queryDedicatedPlayer(.spotify)
        case .appleMusic:
            queryDedicatedPlayer(.appleMusic)
        case .vlc:
            queryVideoPlayer(.vlc)
        case .quickTime:
            queryVideoPlayer(.quickTime)
        case .browser(let app, let isAudioActive):
            queryBrowser(app, isAudioOutputActive: isAudioActive)
        case .genericApp(let app, let isAudioActive):
            applyGenericAppState(app, isAudioOutputActive: isAudioActive)
        case .builtIn:
            fallbackToBuiltInTick()
            updateCurrentLyricIndex()
        }
    }

    /// Asks Spotify or Apple Music off the main thread; while one answer is pending, further poll ticks are skipped.
    private func queryDedicatedPlayer(_ source: MusicSource) {
        guard !isPlayerQueryInFlight else { return }
        isPlayerQueryInFlight = true
        let script = source == .spotify ? Self.spotifyStateScript : Self.appleMusicStateScript
        Task {
            let output = await scriptRunner.run(script)
            isPlayerQueryInFlight = false
            let applied: Bool
            if let text = output?.string, text != "STOPPED" {
                applied = source == .spotify ? applySpotifyState(text) : applyAppleMusicState(text)
            } else {
                applied = false
            }
            if !applied {
                fallbackToBuiltInTick()
            }
            updateCurrentLyricIndex()
        }
    }

    private func queryVideoPlayer(_ kind: MediaAppKind) {
        guard !isPlayerQueryInFlight else { return }
        isPlayerQueryInFlight = true
        let script = (kind == .vlc) ? UniversalMediaScripts.vlcStateScript : UniversalMediaScripts.quickTimeStateScript
        Task {
            let output = await scriptRunner.run(script)
            isPlayerQueryInFlight = false
            if let text = output?.string, text != "STOPPED" {
                applyVideoPlayerState(text, kind: kind)
            } else {
                fallbackToBuiltInTick()
            }
            updateCurrentLyricIndex()
        }
    }

    private func applyVideoPlayerState(_ output: String, kind: MediaAppKind) {
        let parts = output.components(separatedBy: "||")
        guard parts.count >= 4 else { return }
        stopSynthEngine()
        let label = kind.displayName
        if activeSourceLabel != label { activeSourceLabel = label }
        if activeSourceSymbol != kind.symbolName { activeSourceSymbol = kind.symbolName }
        if activeSourceBundleID != kind.bundleID { activeSourceBundleID = kind.bundleID }
        if !hasDurationInfo { hasDurationInfo = true }
        let newPlaying = parts[0].lowercased().contains("true")
        if isPlaying != newPlaying { isPlaying = newPlaying }
        let cleanTitle = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        if trackTitle != cleanTitle { trackTitle = cleanTitle.isEmpty ? label : cleanTitle }
        if trackArtist != label { trackArtist = label }
        if albumName != label { albumName = label }
        let newDur = max(Self.parseAppleScriptDouble(parts[2]) ?? 1, 1)
        if abs(duration - newDur) > 0.5 { duration = newDur }
        let newPos = max(0, Self.parseAppleScriptDouble(parts[3]) ?? 0)
        if abs(currentTime - newPos) > 0.1 { currentTime = newPos }
        applyFallbackAppIconArtwork(bundleID: kind.bundleID)
    }

    private func queryBrowser(_ app: ActiveAudioProcess, isAudioOutputActive: Bool) {
        guard !isPlayerQueryInFlight else { return }
        isPlayerQueryInFlight = true
        let tabScript: String
        switch app.kind {
        case .safari(let name, _):
            tabScript = UniversalMediaScripts.safariTabsScript(appName: name)
        case .chromium(let name, _):
            tabScript = UniversalMediaScripts.chromiumTabsScript(appName: name)
        default:
            isPlayerQueryInFlight = false
            applyGenericAppState(app, isAudioOutputActive: isAudioOutputActive)
            return
        }

        Task {
            let tabOutput = await scriptRunner.run(tabScript)
            let tabs = tabOutput?.string.map { BrowserMediaParser.parseTabListOutput($0) } ?? []
            guard let bestTab = BrowserMediaParser.selectBestTab(from: tabs) else {
                isPlayerQueryInFlight = false
                applyGenericAppState(app, isAudioOutputActive: isAudioOutputActive)
                return
            }

            activeBrowserTab = (app.kind, bestTab.windowIndex, bestTab.tabIndex)
            let parsed = BrowserMediaParser.parse(url: bestTab.url, rawTitle: bestTab.title, browserName: app.appName)

            // Optionally enrich with DOM MediaSession + live video currentTime/duration if browser allows JS from Apple Events
            var domOutput: String? = nil
            if browserJSSupported[app.bundleID] != false,
               let domScript = UniversalMediaScripts.browserDOMQueryScript(
                kind: app.kind,
                windowIndex: bestTab.windowIndex,
                tabIndex: bestTab.tabIndex
               ) {
                if let res = await scriptRunner.run(domScript), let str = res.string, !str.isEmpty {
                    browserJSSupported[app.bundleID] = true
                    domOutput = str
                } else {
                    browserJSSupported[app.bundleID] = false
                }
            }

            isPlayerQueryInFlight = false
            applyBrowserMediaState(
                app: app,
                parsed: parsed,
                domOutput: domOutput,
                isAudioOutputActive: isAudioOutputActive
            )
            updateCurrentLyricIndex()
        }
    }

    private func applyBrowserMediaState(
        app: ActiveAudioProcess,
        parsed: ParsedBrowserMedia,
        domOutput: String?,
        isAudioOutputActive: Bool
    ) {
        stopSynthEngine()
        var resolvedPlaying = isAudioOutputActive
        var resolvedTitle = parsed.title
        var resolvedArtist = parsed.artist
        var resolvedAlbum = parsed.album
        var resolvedArtworkURL = parsed.artworkURL
        var resolvedDuration: Double = 0
        var resolvedPosition: Double = 0
        var hasTime = false

        if let domOutput {
            let parts = domOutput.components(separatedBy: "||")
            if parts.count >= 7 {
                let domPlaying = parts[0].lowercased() == "playing"
                resolvedPlaying = domPlaying || isAudioOutputActive
                let domTitle = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if !domTitle.isEmpty { resolvedTitle = BrowserMediaParser.cleanTabTitle(domTitle) }
                let domArtist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
                if !domArtist.isEmpty { resolvedArtist = domArtist }
                let domAlbum = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
                if !domAlbum.isEmpty { resolvedAlbum = domAlbum }
                if let dur = Self.parseAppleScriptDouble(parts[4]), dur > 0 {
                    resolvedDuration = dur
                    resolvedPosition = max(0, Self.parseAppleScriptDouble(parts[5]) ?? 0)
                    hasTime = true
                }
                let domArt = parts[6].trimmingCharacters(in: .whitespacesAndNewlines)
                if !domArt.isEmpty { resolvedArtworkURL = domArt }
            }
        } else if let videoID = parsed.youtubeVideoID {
            // Enrich YouTube artist with real channel name via cached oEmbed when DOM JS is off
            if let cached = youtubeOEmbedCache[videoID] {
                if parsed.artist == "YouTube" || parsed.artist == "YouTube Music" || parsed.artist == app.appName {
                    resolvedArtist = cached.author
                }
            } else {
                fetchYouTubeOEmbedIfNeeded(videoID: videoID)
            }
        }

        if activeSourceLabel != parsed.siteName { activeSourceLabel = parsed.siteName }
        let symbol = parsed.youtubeVideoID != nil ? "play.rectangle.fill" : "globe"
        if activeSourceSymbol != symbol { activeSourceSymbol = symbol }
        if activeSourceBundleID != app.bundleID { activeSourceBundleID = app.bundleID }
        if isPlaying != resolvedPlaying { isPlaying = resolvedPlaying }
        if trackTitle != resolvedTitle { trackTitle = resolvedTitle }
        if trackArtist != resolvedArtist { trackArtist = resolvedArtist }
        if albumName != resolvedAlbum { albumName = resolvedAlbum }
        if hasDurationInfo != hasTime { hasDurationInfo = hasTime }

        if hasTime {
            if abs(duration - resolvedDuration) > 0.5 { duration = resolvedDuration }
            if abs(currentTime - resolvedPosition) > 0.1 { currentTime = resolvedPosition }
        } else {
            if duration != 0 { duration = 0 }
            if currentTime != 0 { currentTime = 0 }
        }

        if let artURL = resolvedArtworkURL, !artURL.isEmpty {
            updateRemoteArtwork(urlString: artURL)
        } else {
            applyFallbackAppIconArtwork(bundleID: app.bundleID)
        }

        if parsed.isRecognizedMediaSite {
            fetchLyricsIfNeeded(
                title: resolvedTitle,
                artist: resolvedArtist,
                album: resolvedAlbum,
                duration: max(resolvedDuration, 180)
            )
        }
    }

    private func applyGenericAppState(_ app: ActiveAudioProcess, isAudioOutputActive: Bool) {
        stopSynthEngine()
        if activeSourceLabel != app.appName { activeSourceLabel = app.appName }
        if activeSourceSymbol != app.kind.symbolName { activeSourceSymbol = app.kind.symbolName }
        if activeSourceBundleID != app.bundleID { activeSourceBundleID = app.bundleID }
        if isPlaying != isAudioOutputActive { isPlaying = isAudioOutputActive }
        let title = isAudioOutputActive ? "Playing in \(app.appName)" : "Paused in \(app.appName)"
        if trackTitle != title { trackTitle = title }
        if trackArtist != app.appName { trackArtist = app.appName }
        if albumName != app.appName { albumName = app.appName }
        if hasDurationInfo { hasDurationInfo = false }
        if duration != 0 { duration = 0 }
        if currentTime != 0 { currentTime = 0 }
        applyFallbackAppIconArtwork(bundleID: app.bundleID)
    }

    private func applyFallbackAppIconArtwork(bundleID: String) {
        let key = "appicon:\(bundleID)"
        guard key != lastArtworkKey else { return }
        lastArtworkKey = key
        lastUniversalArtworkAppBundleID = bundleID
        if let cached = artworkCache[key] {
            artworkImage = cached
            return
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 96, height: 96)
            cacheArtwork(icon, forKey: key)
            artworkImage = icon
        } else {
            artworkImage = nil
        }
    }

    private func fetchYouTubeOEmbedIfNeeded(videoID: String) {
        guard !inFlightYouTubeOEmbed.contains(videoID),
              youtubeOEmbedCache[videoID] == nil,
              let url = URL(string: "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=\(videoID)&format=json") else {
            return
        }
        inFlightYouTubeOEmbed.insert(videoID)
        Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.inFlightYouTubeOEmbed.remove(videoID)
                }
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 3.5
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let author = json["author_name"] as? String,
                  !author.isEmpty else {
                return
            }
            let title = (json["title"] as? String) ?? ""
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.youtubeOEmbedCache.count >= 20 {
                    self.youtubeOEmbedCache.removeAll(keepingCapacity: true)
                }
                self.youtubeOEmbedCache[videoID] = (title: title, author: author)
                if self.trackArtist == "YouTube" || self.trackArtist == "YouTube Music" {
                    self.trackArtist = author
                }
            }
        }
    }

    /// Runs every poll tick, so each value is written only when it changed: a @Published write
    /// refreshes every view that observes this service even when the value is the same
    private func fallbackToBuiltInTick() {
        if let player = audioPlayer {
            if activeSourceLabel != "Local Audio" { activeSourceLabel = "Local Audio" }
            if activeSourceSymbol != "music.note" { activeSourceSymbol = "music.note" }
            if activeSourceBundleID != nil { activeSourceBundleID = nil }
            if !hasDurationInfo { hasDurationInfo = true }
            if isPlaying != player.isPlaying { isPlaying = player.isPlaying }
            if currentTime != player.currentTime { currentTime = player.currentTime }
            let playerDuration = max(player.duration, 1)
            if duration != playerDuration { duration = playerDuration }
        } else {
            if activeSourceLabel != "Focus Synth" { activeSourceLabel = "Focus Synth" }
            if activeSourceSymbol != "waveform" { activeSourceSymbol = "waveform" }
            if activeSourceBundleID != nil { activeSourceBundleID = nil }
            if !hasDurationInfo { hasDurationInfo = true }
            applyPresetMetadata()
            if artworkImage != nil { artworkImage = nil }
            lastArtworkKey = ""
            if isPlaying {
                let now = ProcessInfo.processInfo.systemUptime
                if let last = lastSynthTickUptime {
                    let delta = max(0, min(5.0, now - last))
                    currentTime = (currentTime + delta).truncatingRemainder(dividingBy: duration)
                }
                lastSynthTickUptime = now
            } else {
                lastSynthTickUptime = nil
            }
        }
    }

    private func applyPresetMetadata() {
        guard localFileURL == nil else { return }
        let preset = presets[currentPresetIndex]
        if trackTitle != preset.title { trackTitle = preset.title }
        if trackArtist != preset.artist { trackArtist = preset.artist }
        if albumName != "Sumbul Soundscapes" { albumName = "Sumbul Soundscapes" }
        if duration != 180 { duration = 180 }
        let key = "ambient:\(preset.id)"
        if lastLyricsKey != key {
            lastLyricsKey = key
            lyrics = [
                LyricLine(id: 0, time: 0, text: "♪ Instrumental Ambient Soundscape"),
                LyricLine(id: 1, time: 15, text: "Breathe in, focus on the present moment"),
                LyricLine(id: 2, time: 45, text: "Harmonic sine waves drifting in space"),
                LyricLine(id: 3, time: 90, text: "Deep concentration & calm clarity"),
                LyricLine(id: 4, time: 135, text: "Flow state active…")
            ]
        }
    }

    private func toggleBuiltInPlayback() {
        if let player = audioPlayer {
            if player.isPlaying {
                player.pause()
                isPlaying = false
            } else {
                player.play()
                isPlaying = true
            }
            updatePollTimerState()
            return
        }

        if isPlaying {
            stopSynthEngine()
            isPlaying = false
        } else {
            startSynthEngine()
            isPlaying = true
        }
    }

    private func applyVolume() {
        audioPlayer?.volume = volume
        audioEngine?.mainMixerNode.outputVolume = volume
    }

    private func startSynthEngine() {
        stopSynthEngine()
        let engine = AVAudioEngine()
        let mainMixer = engine.mainMixerNode
        let outputFormat = mainMixer.outputFormat(forBus: 0)
        let sampleRate = Float(outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44100)
        let preset = presets[currentPresetIndex]
        let freqs = preset.chordFreqs
        // Dedicated non-isolated oscillator state owned exclusively by the real-time audio render callback
        let osc = SynthOscillatorState()

        let srcNode = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let twoPi = 2.0 * Float.pi

            for frame in 0..<Int(frameCount) {
                osc.lfoPhase += twoPi * 0.18 / sampleRate
                if osc.lfoPhase > twoPi { osc.lfoPhase -= twoPi }
                let lfo = 0.65 + 0.35 * sin(osc.lfoPhase)

                osc.phase0 += twoPi * freqs[0] / sampleRate
                osc.phase1 += twoPi * freqs[1] / sampleRate
                osc.phase2 += twoPi * freqs[2] / sampleRate
                osc.phase3 += twoPi * freqs[3] / sampleRate

                if osc.phase0 > twoPi { osc.phase0 -= twoPi }
                if osc.phase1 > twoPi { osc.phase1 -= twoPi }
                if osc.phase2 > twoPi { osc.phase2 -= twoPi }
                if osc.phase3 > twoPi { osc.phase3 -= twoPi }

                let sample = (
                    sin(osc.phase0) * 0.35 +
                    sin(osc.phase1) * 0.25 +
                    sin(osc.phase2) * 0.20 +
                    sin(osc.phase3) * 0.15
                ) * 0.18 * lfo

                for buffer in ablPointer {
                    let buf: UnsafeMutableBufferPointer<Float> = UnsafeMutableBufferPointer(buffer)
                    buf[frame] = sample
                }
            }
            return noErr
        }

        engine.attach(srcNode)
        engine.connect(srcNode, to: mainMixer, format: outputFormat)
        mainMixer.outputVolume = volume

        do {
            try engine.start()
            self.audioEngine = engine
            self.sourceNode = srcNode
            self.lastSynthTickUptime = ProcessInfo.processInfo.systemUptime
            updatePollTimerState()
        } catch {
            print("Failed to start synth engine: \(error)")
        }
    }

    private func stopSynthEngine() {
        lastSynthTickUptime = nil
        guard audioEngine != nil else { return }
        audioEngine?.stop()
        audioEngine = nil
        sourceNode = nil
        updatePollTimerState()
    }

    private static func parseAppleScriptDouble(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        return Double(cleaned)
    }

    private static let spotifyStateScript = """
        tell application "Spotify"
            if player state is stopped then
                return "STOPPED"
            end if
            set pState to (player state as string)
            set tName to name of current track
            set tArtist to artist of current track
            set tAlbum to album of current track
            set tDur to (duration of current track) / 1000
            set tPos to player position
            set tArt to artwork url of current track
            return pState & "||" & tName & "||" & tArtist & "||" & tAlbum & "||" & tDur & "||" & tPos & "||" & tArt
        end tell
        """

    private func applySpotifyState(_ output: String) -> Bool {
        let parts = output.components(separatedBy: "||")
        guard parts.count >= 6 else { return false }
        stopSynthEngine()
        if activeSourceLabel != "Spotify" { activeSourceLabel = "Spotify" }
        if activeSourceSymbol != "music.note" { activeSourceSymbol = "music.note" }
        if activeSourceBundleID != "com.spotify.client" { activeSourceBundleID = "com.spotify.client" }
        if !hasDurationInfo { hasDurationInfo = true }
        let newPlaying = parts[0].lowercased().contains("playing")
        if isPlaying != newPlaying { isPlaying = newPlaying }
        if trackTitle != parts[1] { trackTitle = parts[1] }
        if trackArtist != parts[2] { trackArtist = parts[2] }
        if albumName != parts[3] { albumName = parts[3] }
        let newDur = max(Self.parseAppleScriptDouble(parts[4]) ?? 180, 1)
        if abs(duration - newDur) > 0.5 { duration = newDur }
        let newPos = Self.parseAppleScriptDouble(parts[5]) ?? 0
        if abs(currentTime - newPos) > 0.05 { currentTime = newPos }

        if parts.count >= 7 {
            let artURLString = parts[6].trimmingCharacters(in: .whitespacesAndNewlines)
            updateRemoteArtwork(urlString: artURLString)
        }
        fetchLyricsIfNeeded(title: trackTitle, artist: trackArtist, album: albumName, duration: duration)
        return true
    }

    /// Decodes cover art straight to a thumbnail, so the full-size bitmap (tens of MB for a 3000px cover) is never built
    private static func downsampledArtwork(from data: Data, maxPixel: CGFloat = 120) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
    }

    private func cacheArtwork(_ image: NSImage, forKey key: String) {
        if artworkCache.count >= 10 {
            artworkCache.removeAll(keepingCapacity: true)
        }
        artworkCache[key] = image
    }

    private static let safeArtworkSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config, delegate: SafeArtworkRedirectDelegate(), delegateQueue: nil)
    }()

    /// Validates that a remote artwork URL uses HTTPS and points to a public, non-loopback, non-private host.
    public nonisolated static func validatedRemoteArtworkURL(from urlString: String) -> URL? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              let rawHost = components.host,
              !rawHost.isEmpty,
              let url = components.url else {
            return nil
        }
        guard isSafePublicArtworkHost(rawHost) else {
            return nil
        }
        return url
    }

    private nonisolated static func isSafePublicArtworkHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else { return false }

        // Block localhost & internal/mDNS suffixes
        if host == "localhost"
            || host == "ip6-localhost"
            || host == "ip6-loopback"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa")
            || host.hasSuffix(".localdomain") {
            return false
        }

        // Reject alternate / obfuscated IPv4 notations (octal leading zeros like 0177.0.0.1,
        // hex like 0x7f.0.0.1, or shortened forms like 127.1) BEFORE inet_pton, since macOS
        // resolvers can interpret leading-zero octets as octal while inet_pton parses decimal.
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let allNumericOrHex = !labels.isEmpty && labels.allSatisfy { label in
            guard !label.isEmpty else { return false }
            if label.hasPrefix("0x") {
                let digits = label.dropFirst(2)
                return !digits.isEmpty && digits.allSatisfy(\.isHexDigit)
            }
            return label.allSatisfy(\.isNumber)
        }
        if allNumericOrHex {
            guard labels.count == 4 else { return false }
            var octets: [UInt32] = []
            for label in labels {
                // Reject octal/hex prefixes or leading zeros like "0177"
                if label.hasPrefix("0x") || (label.count > 1 && label.hasPrefix("0")) {
                    return false
                }
                guard let value = UInt32(label), value <= 255 else {
                    return false
                }
                octets.append(value)
            }
            let ip = (octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3]
            return isPublicIPv4(ip)
        }

        // Check IPv4 literal (fallback)
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            return isPublicIPv4(UInt32(bigEndian: ipv4.s_addr))
        }

        // Check IPv6 literal
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, host, &ipv6) == 1 {
            return isPublicIPv6(ipv6)
        }

        // Reject bare single-label hostnames (e.g. "intranet", "metadata", integer IPs)
        guard host.contains(".") else { return false }

        return true
    }

    private nonisolated static func isPublicIPv4(_ ip: UInt32) -> Bool {
        let a = (ip >> 24) & 0xFF
        let b = (ip >> 16) & 0xFF
        let c = (ip >> 8) & 0xFF

        if a == 0 { return false }                              // 0.0.0.0/8 (this network)
        if a == 10 { return false }                             // 10.0.0.0/8 (RFC 1918)
        if a == 100 && (b & 0xC0) == 64 { return false }        // 100.64.0.0/10 (CGNAT)
        if a == 127 { return false }                            // 127.0.0.0/8 (loopback)
        if a == 169 && b == 254 { return false }                // 169.254.0.0/16 (link-local / cloud metadata)
        if a == 172 && (16...31).contains(b) { return false }   // 172.16.0.0/12 (RFC 1918)
        if a == 192 && b == 0 && (c == 0 || c == 2) { return false }
        if a == 192 && b == 168 { return false }                // 192.168.0.0/16 (RFC 1918)
        if a == 198 && (b == 18 || b == 19) { return false }    // 198.18.0.0/15 (benchmark)
        if a >= 224 { return false }                            // Multicast & reserved
        return true
    }

    private nonisolated static func isPublicIPv6(_ addr: in6_addr) -> Bool {
        let bytes = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return false }

        // :: (unspecified) and ::1 (loopback)
        let first15Zero = bytes[0..<15].allSatisfy { $0 == 0 }
        if first15Zero && (bytes[15] == 0 || bytes[15] == 1) { return false }

        // fc00::/7 (Unique Local Address)
        if (bytes[0] & 0xFE) == 0xFC { return false }

        // fe80::/10 (Link-Local)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false }

        // ff00::/8 (Multicast)
        if bytes[0] == 0xFF { return false }

        // ::ffff:0:0/96 (IPv4-mapped IPv6)
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let mappedIPv4 = (UInt32(bytes[12]) << 24)
                | (UInt32(bytes[13]) << 16)
                | (UInt32(bytes[14]) << 8)
                | UInt32(bytes[15])
            return isPublicIPv4(mappedIPv4)
        }

        return true
    }

    private func updateRemoteArtwork(urlString: String) {
        guard !urlString.isEmpty else {
            if artworkImage != nil { artworkImage = nil }
            lastArtworkKey = ""
            return
        }
        guard let url = Self.validatedRemoteArtworkURL(from: urlString) else {
            if artworkImage != nil { artworkImage = nil }
            lastArtworkKey = ""
            return
        }
        let key = url.absoluteString
        guard key != lastArtworkKey else { return }
        lastArtworkKey = key

        if let cached = artworkCache[key] {
            self.artworkImage = cached
            return
        }

        Task {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 8
                let (data, response) = try await Self.safeArtworkSession.data(for: request)
                // Enforce HTTP 2xx and sane maximum payload (10 MB) for album art
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return
                }
                guard data.count <= 10 * 1024 * 1024 else { return }
                if let compactImg = Self.downsampledArtwork(from: data) {
                    await MainActor.run {
                        self.cacheArtwork(compactImg, forKey: key)
                        if self.lastArtworkKey == key {
                            self.artworkImage = compactImg
                        }
                    }
                }
            } catch {
                // Keep existing or nil
            }
        }
    }

    private static let appleMusicStateScript = """
        tell application "Music"
            if player state is stopped then
                return "STOPPED"
            end if
            set pState to (player state as string)
            set tName to name of current track
            set tArtist to artist of current track
            set tAlbum to album of current track
            set tDur to duration of current track
            set tPos to player position
            return pState & "||" & tName & "||" & tArtist & "||" & tAlbum & "||" & tDur & "||" & tPos
        end tell
        """

    private func applyAppleMusicState(_ output: String) -> Bool {
        let parts = output.components(separatedBy: "||")
        guard parts.count >= 6 else { return false }
        stopSynthEngine()
        if activeSourceLabel != "Apple Music" { activeSourceLabel = "Apple Music" }
        if activeSourceSymbol != "music.note" { activeSourceSymbol = "music.note" }
        if activeSourceBundleID != "com.apple.Music" { activeSourceBundleID = "com.apple.Music" }
        if !hasDurationInfo { hasDurationInfo = true }
        let newPlaying = parts[0].lowercased().contains("playing")
        if isPlaying != newPlaying { isPlaying = newPlaying }
        if trackTitle != parts[1] { trackTitle = parts[1] }
        if trackArtist != parts[2] { trackArtist = parts[2] }
        if albumName != parts[3] { albumName = parts[3] }
        let newDur = max(Self.parseAppleScriptDouble(parts[4]) ?? 180, 1)
        if abs(duration - newDur) > 0.5 { duration = newDur }
        let newPos = Self.parseAppleScriptDouble(parts[5]) ?? 0
        if abs(currentTime - newPos) > 0.05 { currentTime = newPos }

        let trackKey = "applemusic:\(trackTitle)-\(trackArtist)-\(albumName)"
        if trackKey != lastArtworkKey {
            lastArtworkKey = trackKey
            if let cached = artworkCache[trackKey] {
                artworkImage = cached
            } else {
                fetchAppleMusicArtwork(forKey: trackKey)
            }
        }
        fetchLyricsIfNeeded(title: trackTitle, artist: trackArtist, album: albumName, duration: duration)
        return true
    }

    private func fetchAppleMusicArtwork(forKey key: String) {
        let artScript = """
        tell application "Music"
            if (count of artworks of current track) > 0 then
                return raw data of artwork 1 of current track
            end if
        end tell
        """
        Task {
            let data = await scriptRunner.run(artScript)?.data ?? Data()
            let compactImg = data.isEmpty ? nil : Self.downsampledArtwork(from: data)
            if let compactImg {
                cacheArtwork(compactImg, forKey: key)
            }
            // A newer track may have started while the artwork was loading
            guard lastArtworkKey == key else { return }
            artworkImage = compactImg
        }
    }

    // MARK: - Live Synced Lyrics (Multi-Provider: NetEase Cloud + LRCLIB + LRC.cx)

    public func reloadLyrics() {
        lastLyricsKey = ""
        lyricsCache.removeAll()
        fetchLyricsIfNeeded(title: trackTitle, artist: trackArtist, album: albumName, duration: duration)
    }

    private func fetchLyricsIfNeeded(title: String, artist: String, album: String, duration: Double) {
        // Only fetch or hold synced lyrics in RAM when the Music tab is actively selected
        guard isModuleEnabled && isMusicTabActive else { return }
        let isLocalAudio = activeSourceLabel == "Local Audio" || (selectedSource == .builtIn && localFileURL != nil)
        let isBuiltIn = selectedSource == .builtIn || activeSourceLabel == "Focus Synth"
        guard Self.shouldFetchOnlineLyrics(
            onlineLyricsEnabled: onlineLyricsEnabled,
            isLocalAudioFile: isLocalAudio,
            isBuiltInSource: isBuiltIn,
            title: title
        ) else {
            lyricsTask?.cancel()
            lyricsTask = nil
            if !lyrics.isEmpty { lyrics = [] }
            if isLoadingLyrics { isLoadingLyrics = false }
            return
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)

        let key = "\(cleanTitle.lowercased())|\(cleanArtist.lowercased())"
        guard key != lastLyricsKey else { return }
        lastLyricsKey = key

        if let cached = lyricsCache[key], !cached.isEmpty {
            self.lyrics = cached
            self.isLoadingLyrics = false
            updateCurrentLyricIndex()
            return
        }

        // Check if Spotify ad or non-song placeholder
        if cleanTitle.lowercased().contains("musik bebas iklan") || cleanTitle.lowercased() == "advertisement" {
            self.lyrics = [LyricLine(id: 0, time: 0, text: "♪ Advertisement / Break")]
            self.isLoadingLyrics = false
            return
        }

        lyricsTask?.cancel()
        self.isLoadingLyrics = true
        self.lyrics = []

        lyricsTask = Task {
            let fetched = await Self.fetchSyncedLyrics(title: cleanTitle, artist: cleanArtist, album: album, duration: duration)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                let isRealLyrics = fetched.count > 1 || (fetched.first?.text.contains("No synced lyrics") == false)
                if isRealLyrics {
                    if self.lyricsCache.count >= 15 {
                        self.lyricsCache.removeAll(keepingCapacity: true)
                    }
                    self.lyricsCache[key] = fetched
                } else if self.lastLyricsKey == key {
                    // Allow retry on next poll if transient failure occurred
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
                        if self.lastLyricsKey == key && self.lyrics.count <= 1 {
                            self.lastLyricsKey = ""
                        }
                    }
                }
                if self.lastLyricsKey == key {
                    self.lyrics = fetched
                    self.isLoadingLyrics = false
                    self.updateCurrentLyricIndex()
                }
            }
        }
    }

    private func updateCurrentLyricIndex() {
        guard !lyrics.isEmpty else {
            if currentLyricIndex != 0 { currentLyricIndex = 0 }
            return
        }
        var activeIdx = 0
        for (idx, line) in lyrics.enumerated() {
            if currentTime + 0.3 >= line.time {
                activeIdx = idx
            } else {
                break
            }
        }
        if currentLyricIndex != activeIdx {
            currentLyricIndex = activeIdx
        }
    }

    private static func stripSongSuffixes(_ raw: String) -> String {
        var s = raw
        if let dashRange = s.range(of: " - ") {
            s = String(s[..<dashRange.lowerBound])
        }
        if let parenRange = s.range(of: " (feat.", options: .caseInsensitive) ?? s.range(of: " (ft.", options: .caseInsensitive) {
            s = String(s[..<parenRange.lowerBound])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fetchSyncedLyrics(title: String, artist: String, album: String, duration: Double) async -> [LyricLine] {
        let strippedTitle = stripSongSuffixes(title)

        // 1. Primary fast & reliable provider: NetEase CloudSearch LRC
        if let netEaseLines = await queryNetEaseLyrics(title: title, artist: artist), !netEaseLines.isEmpty {
            return netEaseLines
        }
        if strippedTitle != title,
           let netEaseStripped = await queryNetEaseLyrics(title: strippedTitle, artist: artist), !netEaseStripped.isEmpty {
            return netEaseStripped
        }

        // 2. Secondary provider: LRCLIB (/api/get and /api/search)
        if let lrcLibLines = await queryLRCLib(title: strippedTitle, artist: artist, duration: duration), !lrcLibLines.isEmpty {
            return lrcLibLines
        }

        // 3. Tertiary provider: LRC.cx
        if let lrcCxLines = await queryLrcCx(title: strippedTitle, artist: artist), !lrcCxLines.isEmpty {
            return lrcCxLines
        }

        return [LyricLine(id: 0, time: 0, text: "No synced lyrics found for this track")]
    }

    private static func queryNetEaseLyrics(title: String, artist: String) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://music.163.com/api/cloudsearch/pc")
        let query = artist.isEmpty ? title : "\(artist) \(title)"
        comps?.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "limit", value: "8")
        ]
        guard let searchURL = comps?.url else { return nil }

        do {
            var req = URLRequest(url: searchURL)
            req.timeoutInterval = 5
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

            let (data, _) = try await URLSession.shared.data(for: req)
            let searchRes = try JSONDecoder().decode(NetEaseSearchResponse.self, from: data)
            guard let songs = searchRes.result?.songs, !songs.isEmpty else { return nil }

            let normTitle = title.lowercased()
            let normArtist = artist.lowercased()

            // Pick best matching song by artist + title similarity
            let bestSong = songs.first(where: { song in
                let sTitle = song.name.lowercased()
                let sArtists = (song.ar ?? []).map { $0.name.lowercased() }.joined(separator: " ")
                let titleMatch = sTitle == normTitle || sTitle.contains(normTitle) || normTitle.contains(sTitle)
                let artistMatch = normArtist.isEmpty || sArtists.contains(normArtist) || normArtist.contains(sArtists)
                return titleMatch && artistMatch
            }) ?? songs.first(where: { song in
                let sArtists = (song.ar ?? []).map { $0.name.lowercased() }.joined(separator: " ")
                return !normArtist.isEmpty && sArtists.contains(normArtist)
            }) ?? songs.first

            guard let chosen = bestSong,
                  let lyricURL = URL(string: "https://music.163.com/api/song/lyric?os=pc&id=\(chosen.id)&lv=-1&kv=-1&tv=-1") else {
                return nil
            }

            var lrcReq = URLRequest(url: lyricURL)
            lrcReq.timeoutInterval = 5
            lrcReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            lrcReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

            let (lrcData, _) = try await URLSession.shared.data(for: lrcReq)
            let lrcRes = try JSONDecoder().decode(NetEaseLyricResponse.self, from: lrcData)

            if let rawLRC = lrcRes.lrc?.lyric, !rawLRC.isEmpty {
                let parsed = parseLRC(rawLRC)
                if parsed.count >= 2 {
                    return parsed
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    private static func queryLRCLib(title: String, artist: String, duration: Double) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        let query = artist.isEmpty ? title : "\(title) \(artist)"
        comps?.queryItems = [URLQueryItem(name: "q", value: query)]

        guard let url = comps?.url else { return nil }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 4.5
            request.setValue("MyNotch/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: request)
            let results = try JSONDecoder().decode([LRCLibResponse].self, from: data)

            if let syncedMatch = results.first(where: { ($0.syncedLyrics ?? "").isEmpty == false }),
               let rawSynced = syncedMatch.syncedLyrics {
                let parsed = parseLRC(rawSynced)
                if !parsed.isEmpty { return parsed }
            }

            if let plainMatch = results.first(where: { ($0.plainLyrics ?? "").isEmpty == false }),
               let rawPlain = plainMatch.plainLyrics {
                let lines = rawPlain
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !lines.isEmpty else { return nil }
                let step = max(2.5, duration / Double(max(lines.count, 1)))
                return lines.enumerated().map { idx, text in
                    LyricLine(id: idx, time: Double(idx) * step, text: text)
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    private static func queryLrcCx(title: String, artist: String) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://api.lrc.cx/lyrics")
        var items = [URLQueryItem(name: "title", value: title)]
        if !artist.isEmpty {
            items.append(URLQueryItem(name: "artist", value: artist))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 4.5
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: req)
            if let raw = String(data: data, encoding: .utf8), !raw.isEmpty {
                let parsed = parseLRC(raw)
                if parsed.count >= 2 {
                    return parsed
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    private static func parseLRC(_ lrcString: String) -> [LyricLine] {
        var result: [LyricLine] = []
        let lines = lrcString.components(separatedBy: .newlines)
        let metadataPrefixes = ["作词", "作曲", "编曲", "制作人", "混音", "母带", "录音", "吉他", "贝斯", "鼓", "词：", "曲："]

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("["),
                  let closeBracket = trimmed.firstIndex(of: "]") else {
                continue
            }
            let timeToken = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
            let lyricText = String(trimmed[trimmed.index(after: closeBracket)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // Skip empty credit metadata lines at the beginning
            if metadataPrefixes.contains(where: { lyricText.hasPrefix($0) }) {
                continue
            }

            // Parse mm:ss.xx or mm:ss:xx
            let normalizedToken = timeToken.replacingOccurrences(of: "-", with: "")
            let parts = normalizedToken.components(separatedBy: ":")
            guard parts.count >= 2,
                  let mins = Double(parts[0]),
                  let secs = Double(parts[1]) else {
                continue
            }
            let timestamp = mins * 60.0 + secs
            let display = lyricText.isEmpty ? "♪" : lyricText
            result.append(LyricLine(id: result.count, time: timestamp, text: display))
        }

        return result
    }

    /// Player commands are fire-and-forget; the state refresh that follows runs after them on the same queue
    private func runAppleScript(_ source: String) {
        Task {
            _ = await scriptRunner.run(source)
        }
    }
}

/// Runs AppleScript on one background queue: Music or Spotify can take seconds to answer (or hang), and that
/// must never stall the notch UI. NSAppleScript is not thread-safe, so every use stays on this queue.
private final class AppleScriptRunner: @unchecked Sendable {
    struct Output: Sendable {
        let string: String?
        let data: Data
    }

    /// Caps how long one Apple Event waits for a reply (the system default is two minutes)
    private let replyTimeoutSeconds = 5
    private let queue = DispatchQueue(label: "Sumbul.AppleScript", qos: .userInitiated)
    private var compiledScripts: [String: NSAppleScript] = [:]

    func run(_ source: String) async -> Output? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.execute(source))
            }
        }
    }

    func purgeCache() {
        queue.async {
            self.compiledScripts.removeAll(keepingCapacity: false)
        }
    }

    private func execute(_ source: String) -> Output? {
        let script: NSAppleScript
        if let cached = compiledScripts[source] {
            script = cached
        } else {
            let bounded = "with timeout of \(replyTimeoutSeconds) seconds\n\(source)\nend timeout"
            guard let created = NSAppleScript(source: bounded) else { return nil }
            var compileErr: NSDictionary?
            created.compileAndReturnError(&compileErr)
            if compiledScripts.count >= 16 {
                compiledScripts.removeAll(keepingCapacity: true)
            }
            compiledScripts[source] = created
            script = created
        }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if error != nil { return nil }
        return Output(string: descriptor.stringValue, data: descriptor.data)
    }
}

/// Real-time audio thread oscillator phases for the built-in Focus Synth (kept strictly off `@MainActor`).
private final class SynthOscillatorState: @unchecked Sendable {
    var phase0: Float = 0
    var phase1: Float = 0
    var phase2: Float = 0
    var phase3: Float = 0
    var lfoPhase: Float = 0
}

/// Prevents SSRF via HTTP 3xx redirects to non-HTTPS, loopback, or private-network hosts.
private final class SafeArtworkRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url,
              MusicPlayerService.validatedRemoteArtworkURL(from: nextURL.absoluteString) != nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
