import AppKit
import AVFoundation
import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MusicSource: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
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
    @Published public private(set) var trackTitle: String = "Midnight Focus Pad"
    @Published public private(set) var trackArtist: String = "Sumbul Ambient"
    @Published public private(set) var albumName: String = "Soundscapes"
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 180
    @Published public private(set) var artworkImage: NSImage? = nil

    // Lyrics State
    @Published public private(set) var lyrics: [LyricLine] = []
    @Published public private(set) var isLoadingLyrics: Bool = false
    @Published public private(set) var currentLyricIndex: Int = 0

    /// Online lyrics send the song title and artist to third-party providers, so the user can turn them off
    @Published public var onlineLyricsEnabled: Bool = UserDefaults.standard.object(forKey: "MyNotch.onlineLyricsEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(onlineLyricsEnabled, forKey: "MyNotch.onlineLyricsEnabled")
            if onlineLyricsEnabled {
                reloadLyrics()
            } else {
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
    private let scriptRunner = AppleScriptRunner()
    private var isPlayerQueryInFlight = false

    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var phase0: Float = 0
    private var phase1: Float = 0
    private var phase2: Float = 0
    private var phase3: Float = 0
    private var lfoPhase: Float = 0

    private var pollTimer: Timer?
    private var isNotchExpanded: Bool = false
    private var isModuleEnabled: Bool = true
    private var isMusicTabActive: Bool = false
    private var isHomeActive: Bool = true

    private init() {
        applyPresetMetadata()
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
            stopSynthEngine()
            audioPlayer?.stop()
            audioPlayer = nil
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
            if !lyrics.isEmpty {
                lyrics.removeAll(keepingCapacity: false)
            }
            lastLyricsKey = ""
        }

        // Release artwork & compiled scripts if neither Music nor Home is active
        if !isMusicTabActive && !isHomeActive {
            artworkImage = nil
            lastArtworkKey = ""
            artworkCache.removeAll(keepingCapacity: false)
        } else if isNotchExpanded {
            refreshState()
        }

        updatePollTimerState()
    }

    private func updatePollTimerState() {
        let needsUIUpdates = isNotchExpanded && isModuleEnabled && (isMusicTabActive || isHomeActive)
        let shouldPoll = needsUIUpdates || audioEngine != nil || (audioPlayer?.isPlaying == true)
        guard shouldPoll else {
            pollTimer?.invalidate()
            pollTimer = nil
            return
        }
        guard pollTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshState()
            }
        }
        timer.tolerance = 0.08
        pollTimer = timer
    }

    public func togglePlayPause() {
        let resolved = resolveTargetSource()
        switch resolved {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to playpause
            end if
            """)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.refreshState()
            }
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to playpause
            end if
            """)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.refreshState()
            }
        case .builtIn, .auto:
            toggleBuiltInPlayback()
        }
    }

    public func nextTrack() {
        let resolved = resolveTargetSource()
        switch resolved {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to next track
            end if
            """)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.refreshState()
            }
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to next track
            end if
            """)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.refreshState()
            }
        case .builtIn, .auto:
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
        let resolved = resolveTargetSource()
        switch resolved {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to previous track
            end if
            """)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.refreshState()
            }
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to previous track
            end if
            """)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.refreshState()
            }
        case .builtIn, .auto:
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
        let resolved = resolveTargetSource()
        switch resolved {
        case .appleMusic:
            runAppleScript("""
            if application "Music" is running then
                tell application "Music" to set player position to \(Int(seconds))
            end if
            """)
            currentTime = seconds
        case .spotify:
            runAppleScript("""
            if application "Spotify" is running then
                tell application "Spotify" to set player position to \(Int(seconds))
            end if
            """)
            currentTime = seconds
        case .builtIn, .auto:
            if let player = audioPlayer {
                player.currentTime = seconds
            }
            currentTime = seconds
        }
        updateCurrentLyricIndex()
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
            self.selectedSource = .builtIn
            self.activeSourceLabel = "Local File"
            self.trackTitle = url.deletingPathExtension().lastPathComponent
            self.trackArtist = "Local Audio"
            self.albumName = url.lastPathComponent
            self.duration = max(player.duration, 1)
            self.currentTime = 0
            self.isPlaying = true
            extractLocalFileArtwork(url: url)
            fetchLyricsIfNeeded(title: trackTitle, artist: "", album: "", duration: duration)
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

    private func resolveTargetSource() -> MusicSource {
        switch selectedSource {
        case .appleMusic:
            return isAppRunning(bundleID: "com.apple.Music") ? .appleMusic : .builtIn
        case .spotify:
            return isAppRunning(bundleID: "com.spotify.client") ? .spotify : .builtIn
        case .builtIn:
            return .builtIn
        case .auto:
            if isAppRunning(bundleID: "com.spotify.client") {
                return .spotify
            } else if isAppRunning(bundleID: "com.apple.Music") {
                return .appleMusic
            } else {
                return .builtIn
            }
        }
    }

    /// Asks for one bundle id instead of copying the whole process list, since this runs several times per poll tick
    private func isAppRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    public func refreshState() {
        let resolved = resolveTargetSource()
        switch resolved {
        case .spotify, .appleMusic:
            queryPlayer(resolved)
        case .builtIn, .auto:
            fallbackToBuiltInTick()
            updateCurrentLyricIndex()
        }
    }

    /// Asks the player off the main thread; while one answer is pending, further poll ticks are skipped
    /// so a slow or hung player cannot pile up requests
    private func queryPlayer(_ source: MusicSource) {
        guard !isPlayerQueryInFlight else { return }
        isPlayerQueryInFlight = true
        let script = source == .spotify ? Self.spotifyStateScript : Self.appleMusicStateScript
        Task {
            let output = await scriptRunner.run(script)
            isPlayerQueryInFlight = false
            // The source may have changed while the player was answering
            guard resolveTargetSource() == source else { return }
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

    /// Runs every poll tick, so each value is written only when it changed: a @Published write
    /// refreshes every view that observes this service even when the value is the same
    private func fallbackToBuiltInTick() {
        if let player = audioPlayer {
            if activeSourceLabel != "Local Audio" { activeSourceLabel = "Local Audio" }
            if isPlaying != player.isPlaying { isPlaying = player.isPlaying }
            if currentTime != player.currentTime { currentTime = player.currentTime }
            let playerDuration = max(player.duration, 1)
            if duration != playerDuration { duration = playerDuration }
        } else {
            if activeSourceLabel != "Focus Synth" { activeSourceLabel = "Focus Synth" }
            applyPresetMetadata()
            if artworkImage != nil { artworkImage = nil }
            lastArtworkKey = ""
            if isPlaying {
                currentTime = (currentTime + 0.6).truncatingRemainder(dividingBy: duration)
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

        let srcNode = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self = self else { return noErr }
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let twoPi = 2.0 * Float.pi

            for frame in 0..<Int(frameCount) {
                self.lfoPhase += twoPi * 0.18 / sampleRate
                if self.lfoPhase > twoPi { self.lfoPhase -= twoPi }
                let lfo = 0.65 + 0.35 * sin(self.lfoPhase)

                self.phase0 += twoPi * freqs[0] / sampleRate
                self.phase1 += twoPi * freqs[1] / sampleRate
                self.phase2 += twoPi * freqs[2] / sampleRate
                self.phase3 += twoPi * freqs[3] / sampleRate

                if self.phase0 > twoPi { self.phase0 -= twoPi }
                if self.phase1 > twoPi { self.phase1 -= twoPi }
                if self.phase2 > twoPi { self.phase2 -= twoPi }
                if self.phase3 > twoPi { self.phase3 -= twoPi }

                let sample = (
                    sin(self.phase0) * 0.35 +
                    sin(self.phase1) * 0.25 +
                    sin(self.phase2) * 0.20 +
                    sin(self.phase3) * 0.15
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
            updatePollTimerState()
        } catch {
            print("Failed to start synth engine: \(error)")
        }
    }

    private func stopSynthEngine() {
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
            updateSpotifyArtwork(urlString: artURLString)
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

    private func updateSpotifyArtwork(urlString: String) {
        guard !urlString.isEmpty else {
            if artworkImage != nil { artworkImage = nil }
            lastArtworkKey = ""
            return
        }
        guard urlString != lastArtworkKey else { return }
        lastArtworkKey = urlString

        if let cached = artworkCache[urlString] {
            self.artworkImage = cached
            return
        }

        guard let url = URL(string: urlString) else { return }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                if let compactImg = Self.downsampledArtwork(from: data) {
                    await MainActor.run {
                        self.cacheArtwork(compactImg, forKey: urlString)
                        if self.lastArtworkKey == urlString {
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
        guard onlineLyricsEnabled else {
            if !lyrics.isEmpty { lyrics = [] }
            if isLoadingLyrics { isLoadingLyrics = false }
            return
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }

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

        self.isLoadingLyrics = true
        self.lyrics = []

        Task {
            let fetched = await Self.fetchSyncedLyrics(title: cleanTitle, artist: cleanArtist, album: album, duration: duration)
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
