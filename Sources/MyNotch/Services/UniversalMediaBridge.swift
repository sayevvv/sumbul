import AppKit
import CoreAudio
import Darwin
import Foundation

// MARK: - Universal Media App Classification

public enum MediaAppKind: Equatable, Hashable, Sendable {
    case spotify
    case appleMusic
    case vlc
    case quickTime
    case safari(appName: String, bundleID: String)
    case chromium(appName: String, bundleID: String)
    case generic(appName: String, bundleID: String)

    public var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        case .vlc: return "org.videolan.vlc"
        case .quickTime: return "com.apple.QuickTimePlayerX"
        case .safari(_, let id), .chromium(_, let id), .generic(_, let id): return id
        }
    }

    public var displayName: String {
        switch self {
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .vlc: return "VLC"
        case .quickTime: return "QuickTime"
        case .safari(let name, _), .chromium(let name, _), .generic(let name, _): return name
        }
    }

    public var isBrowser: Bool {
        switch self {
        case .safari, .chromium: return true
        default: return false
        }
    }

    public var isVideoPlayer: Bool {
        switch self {
        case .vlc, .quickTime: return true
        default: return false
        }
    }

    public var symbolName: String {
        switch self {
        case .spotify, .appleMusic: return "music.note"
        case .vlc, .quickTime: return "film"
        case .safari, .chromium: return "play.rectangle.fill"
        case .generic: return "speaker.wave.2.fill"
        }
    }
}

public struct ActiveAudioProcess: Equatable, Sendable {
    public let pid: pid_t
    public let bundleID: String
    public let appName: String
    public let kind: MediaAppKind

    public init(pid: pid_t, bundleID: String, appName: String, kind: MediaAppKind) {
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.kind = kind
    }
}

// MARK: - Public CoreAudio Output Process Scanner (Zero Permissions Required)

/// Detects which macOS apps are actively outputting audio via public `CoreAudio` process APIs
/// (`kAudioHardwarePropertyProcessObjectList` + `kAudioProcessPropertyIsRunningOutput`).
/// Resolves browser renderer/GPU helper processes cleanly back to their parent app.
public enum CoreAudioActivityScanner {

    private static let ignoredBundlePrefixes: [String] = [
        "com.apple.audiomxd",
        "com.apple.coreaudiod",
        "com.apple.controlcenter",
        "com.apple.PowerChime",
        "com.apple.universalaccessd",
        "com.apple.accessibility.",
        "com.apple.CoreSpeech",
        "com.apple.assistantd",
        "com.apple.loginwindow",
        "com.apple.cmio.",
        "com.apple.mediaremoted",
        "com.apple.TelephonyUtilities",
        "com.apple.avconferenced",
        "com.apple.quicklook.",
        "com.apple.notificationcenterui",
        "com.apple.systemuiserver",
        "com.limraymond.sumbul"
    ]

    private static let knownSafariBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.kagi.kagimacOS"
    ]

    private static let knownChromiumBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.brave.Browser.nightly",
        "company.thebrowser.Browser",   // Arc
        "company.thebrowser.dia",       // Dia
        "net.imput.helium",             // Helium
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "com.operasoftware.OperaGX",
        "org.chromium.Chromium",
        "ai.perplexity.comet"
    ]

    /// Returns deduplicated user-facing apps currently outputting audio through CoreAudio.
    /// Runs in ~0.1–0.2 ms with zero entitlements or Automation prompts.
    public static func activeAudioApps() -> [ActiveAudioProcess] {
        var listAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &listAddr,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var processObjects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &listAddr,
            0,
            nil,
            &dataSize,
            &processObjects
        ) == noErr else {
            return []
        }

        var results: [ActiveAudioProcess] = []
        var seenBundleIDs = Set<String>()

        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var bidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        for obj in processObjects {
            var isRunning: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(obj, &runAddr, 0, nil, &runSize, &isRunning) == noErr,
                  isRunning != 0 else {
                continue
            }

            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            AudioObjectGetPropertyData(obj, &pidAddr, 0, nil, &pidSize, &pid)

            var bidRef: Unmanaged<CFString>?
            var bidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let rawBundleID: String
            if AudioObjectGetPropertyData(obj, &bidAddr, 0, nil, &bidSize, &bidRef) == noErr,
               let cfStr = bidRef?.takeRetainedValue() {
                rawBundleID = cfStr as String
            } else {
                rawBundleID = ""
            }

            guard let resolved = resolveParentMediaApp(pid: pid, rawBundleID: rawBundleID) else {
                continue
            }
            if seenBundleIDs.insert(resolved.bundleID).inserted {
                results.append(resolved)
            }
        }

        return results.sorted { priorityRank($0.kind) < priorityRank($1.kind) }
    }

    /// Returns currently running scriptable browsers (Safari & any Chromium browser).
    public static func runningBrowsers() -> [ActiveAudioProcess] {
        var found: [ActiveAudioProcess] = []
        var seen = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier,
                  let kind = classifyRunningApp(app),
                  kind.isBrowser,
                  seen.insert(bundleID).inserted else {
                continue
            }
            found.append(ActiveAudioProcess(
                pid: app.processIdentifier,
                bundleID: bundleID,
                appName: kind.displayName,
                kind: kind
            ))
        }
        return found
    }

    /// Returns currently running dedicated video players (VLC, QuickTime Player).
    public static func runningVideoPlayers() -> [ActiveAudioProcess] {
        var found: [ActiveAudioProcess] = []
        for bundleID in ["org.videolan.vlc", "com.apple.QuickTimePlayerX"] {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
               let kind = classifyRunningApp(app) {
                found.append(ActiveAudioProcess(
                    pid: app.processIdentifier,
                    bundleID: bundleID,
                    appName: kind.displayName,
                    kind: kind
                ))
            }
        }
        return found
    }

    private static let knownGenericMediaBundleIDs: Set<String> = [
        // Non-Chromium / non-Safari browsers
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "io.gitlab.librewolf-community.librewolf",
        "net.waterfox.waterfox",
        "org.torproject.torbrowser",
        "com.floorp.Floorp",
        // Dedicated video & audio players
        "com.colliderli.iina",
        "io.mpv",
        "com.apple.TV",
        "com.apple.podcasts",
        "com.tidal.desktop",
        "com.qobuz.QobuzDesktop",
        "com.deezer.deezer-desktop",
        "com.github.th-ch.youtube-music",
        "sh.cider.Cider",
        "app.cider.Cider",
        "tv.plex.plexamp",
        "com.firecore.infuse",
        "com.coppertino.Vox",
        "com.swinsian.Swinsian",
        "com.brushedtype.doppler-macos",
        "com.netease.163music",
        "com.tencent.QQMusicMac",
        "com.roon.Roon",
        "com.audirvana.Audirvana-Studio"
    ]

    public static func classifyRunningApp(_ app: NSRunningApplication) -> MediaAppKind? {
        guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { return nil }
        if isIgnoredBundleID(bundleID) { return nil }

        if bundleID == "com.spotify.client" { return .spotify }
        if bundleID == "com.apple.Music" { return .appleMusic }
        if bundleID == "org.videolan.vlc" { return .vlc }
        if bundleID == "com.apple.QuickTimePlayerX" { return .quickTime }

        let name = app.localizedName ?? bundleID
        if knownSafariBundleIDs.contains(bundleID) || hasBundleResource(app, relativePath: "Contents/Resources/Safari.sdef") {
            return .safari(appName: name, bundleID: bundleID)
        }
        if knownChromiumBundleIDs.contains(bundleID) || hasBundleResource(app, relativePath: "Contents/Resources/scripting.sdef") {
            return .chromium(appName: name, bundleID: bundleID)
        }
        if knownGenericMediaBundleIDs.contains(bundleID) {
            return .generic(appName: name, bundleID: bundleID)
        }
        return nil
    }

    private static func resolveParentMediaApp(pid: pid_t, rawBundleID: String) -> ActiveAudioProcess? {
        if isIgnoredBundleID(rawBundleID) { return nil }

        // 1. Direct lookup on PID if it is already a regular GUI app
        if pid > 0,
           let direct = NSRunningApplication(processIdentifier: pid),
           direct.activationPolicy == .regular,
           let kind = classifyRunningApp(direct) {
            return ActiveAudioProcess(
                pid: direct.processIdentifier,
                bundleID: kind.bundleID,
                appName: kind.displayName,
                kind: kind
            )
        }

        // 2. WebKit GPU / WebContent helpers map directly to running Safari / Safari Tech Preview
        if rawBundleID.hasPrefix("com.apple.WebKit.") {
            for safariID in ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS"] {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: safariID).first,
                   let kind = classifyRunningApp(app) {
                    return ActiveAudioProcess(
                        pid: app.processIdentifier,
                        bundleID: kind.bundleID,
                        appName: kind.displayName,
                        kind: kind
                    )
                }
            }
        }

        // 3. Walk parent PIDs (up to 4 hops) via Darwin proc_pidinfo to map helper processes to their host app
        var currentPID = pid
        for _ in 0..<4 where currentPID > 1 {
            guard let parentPID = parentProcessID(of: currentPID), parentPID > 1, parentPID != currentPID else {
                break
            }
            if let parentApp = NSRunningApplication(processIdentifier: parentPID),
               parentApp.activationPolicy == .regular,
               let kind = classifyRunningApp(parentApp) {
                return ActiveAudioProcess(
                    pid: parentApp.processIdentifier,
                    bundleID: kind.bundleID,
                    appName: kind.displayName,
                    kind: kind
                )
            }
            currentPID = parentPID
        }

        // 4. Fallback: strip `.helper` / `.Helper` suffixes from helper bundle ID (e.g. `net.imput.helium.helper` -> `net.imput.helium`)
        if !rawBundleID.isEmpty {
            let trimmed = stripHelperSuffix(from: rawBundleID)
            if let hostApp = NSRunningApplication.runningApplications(withBundleIdentifier: trimmed).first,
               let kind = classifyRunningApp(hostApp) {
                return ActiveAudioProcess(
                    pid: hostApp.processIdentifier,
                    bundleID: kind.bundleID,
                    appName: kind.displayName,
                    kind: kind
                )
            }
            if let app = NSRunningApplication(processIdentifier: pid),
               let kind = classifyRunningApp(app) {
                return ActiveAudioProcess(
                    pid: app.processIdentifier,
                    bundleID: kind.bundleID,
                    appName: kind.displayName,
                    kind: kind
                )
            }
        }

        return nil
    }

    public static func stripHelperSuffix(from bundleID: String) -> String {
        let suffixes = [
            ".helper.renderer",
            ".helper.gpu",
            ".helper.plugin",
            ".helper.alerts",
            ".helper",
            ".Helper.Renderer",
            ".Helper.GPU",
            ".Helper"
        ]
        for suffix in suffixes where bundleID.hasSuffix(suffix) {
            return String(bundleID.dropLast(suffix.count))
        }
        return bundleID
    }

    private static func parentProcessID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.stride
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(size))
        guard result == Int32(size) else { return nil }
        return pid_t(info.pbi_ppid)
    }

    private static func hasBundleResource(_ app: NSRunningApplication, relativePath: String) -> Bool {
        guard let url = app.bundleURL else { return false }
        return FileManager.default.fileExists(atPath: url.appendingPathComponent(relativePath).path)
    }

    private static func isIgnoredBundleID(_ bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        return ignoredBundlePrefixes.contains { bundleID.hasPrefix($0) }
    }

    private static func priorityRank(_ kind: MediaAppKind) -> Int {
        switch kind {
        case .spotify, .appleMusic: return 0
        case .vlc, .quickTime: return 1
        case .safari, .chromium: return 2
        case .generic: return 3
        }
    }
}

// MARK: - Pure Browser Media Tab Selection & Metadata Parsing

public struct BrowserTabCandidate: Equatable, Sendable {
    public let windowIndex: Int
    public let tabIndex: Int
    public let url: String
    public let title: String
    public let isActiveTab: Bool

    public init(windowIndex: Int, tabIndex: Int, url: String, title: String, isActiveTab: Bool) {
        self.windowIndex = windowIndex
        self.tabIndex = tabIndex
        self.url = url
        self.title = title
        self.isActiveTab = isActiveTab
    }
}

public struct ParsedBrowserMedia: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let siteName: String
    public let artworkURL: String?
    public let youtubeVideoID: String?
    public let isRecognizedMediaSite: Bool

    public init(
        title: String,
        artist: String,
        album: String,
        siteName: String,
        artworkURL: String?,
        youtubeVideoID: String?,
        isRecognizedMediaSite: Bool
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.siteName = siteName
        self.artworkURL = artworkURL
        self.youtubeVideoID = youtubeVideoID
        self.isRecognizedMediaSite = isRecognizedMediaSite
    }
}

public enum BrowserMediaParser {

    /// Known media host domains mapped to their display site name.
    private static let mediaHosts: [(match: String, site: String)] = [
        ("music.youtube.com", "YouTube Music"),
        ("youtube.com", "YouTube"),
        ("youtu.be", "YouTube"),
        ("open.spotify.com", "Spotify Web"),
        ("music.apple.com", "Apple Music Web"),
        ("podcasts.apple.com", "Apple Podcasts"),
        ("soundcloud.com", "SoundCloud"),
        ("twitch.tv", "Twitch"),
        ("kick.com", "Kick"),
        ("netflix.com", "Netflix"),
        ("vimeo.com", "Vimeo"),
        ("bandcamp.com", "Bandcamp"),
        ("deezer.com", "Deezer"),
        ("listen.tidal.com", "Tidal"),
        ("tidal.com", "Tidal"),
        ("bilibili.com", "Bilibili"),
        ("disneyplus.com", "Disney+"),
        ("primevideo.com", "Prime Video"),
        ("dailymotion.com", "Dailymotion"),
        ("mixcloud.com", "Mixcloud")
    ]

    public static func recognizedSiteName(for urlString: String) -> String? {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return nil }
        for entry in mediaHosts {
            if host == entry.match || host.hasSuffix(".\(entry.match)") {
                return entry.site
            }
        }
        return nil
    }

    /// Higher score means stronger likelihood the tab is actively playing media.
    public static func mediaTabScore(for tab: BrowserTabCandidate) -> Int {
        guard let site = recognizedSiteName(for: tab.url) else {
            return tab.isActiveTab ? 10 : 0
        }
        var score = 50
        let lower = tab.url.lowercased()
        if site == "YouTube Music" || site == "Spotify Web" || site == "SoundCloud" || site == "Apple Music Web" {
            score += 20
        }
        if lower.contains("/watch") || lower.contains("/shorts/") || lower.contains("/live/") || lower.contains("youtu.be/") || lower.contains("/track/") || lower.contains("/video/") {
            score += 30
        }
        if tab.isActiveTab {
            score += 25
        }
        if tab.windowIndex == 1 {
            score += 5
        }
        return score
    }

    public static func selectBestTab(from tabs: [BrowserTabCandidate]) -> BrowserTabCandidate? {
        guard !tabs.isEmpty else { return nil }
        return tabs.max { lhs, rhs in
            mediaTabScore(for: lhs) < mediaTabScore(for: rhs)
        }
    }

    /// Extracts an 11-char (or general alphanumeric/dash/underscore) YouTube video ID from standard watch, shorts, live, embed, or youtu.be URLs.
    public static func extractYouTubeVideoID(from urlString: String) -> String? {
        guard let comps = URLComponents(string: urlString),
              let host = comps.host?.lowercased() else {
            return nil
        }

        if host == "youtu.be" || host.hasSuffix(".youtu.be") {
            let trimmed = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let firstSegment = trimmed.components(separatedBy: "/").first ?? ""
            return isValidYouTubeID(firstSegment) ? firstSegment : nil
        }

        guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }

        if let v = comps.queryItems?.first(where: { $0.name == "v" })?.value, isValidYouTubeID(v) {
            return v
        }

        let parts = comps.path.split(separator: "/").map(String.init)
        if parts.count >= 2, ["shorts", "live", "embed", "v"].contains(parts[0]), isValidYouTubeID(parts[1]) {
            return parts[1]
        }
        return nil
    }

    private static func isValidYouTubeID(_ id: String) -> Bool {
        guard id.count >= 8 && id.count <= 16 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return id.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    public static func parse(url: String, rawTitle: String, browserName: String) -> ParsedBrowserMedia {
        let site = recognizedSiteName(for: url)
        let isRecognized = (site != nil)
        let cleaned = cleanTabTitle(rawTitle)
        let videoID = extractYouTubeVideoID(from: url)

        let artworkURL: String? = videoID.map { id in
            if site == "YouTube Music" {
                return "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"
            }
            return "https://i.ytimg.com/vi/\(id)/mqdefault.jpg"
        }

        let siteBadge: String
        if let site {
            siteBadge = "\(site) · \(browserName)"
        } else {
            siteBadge = browserName
        }

        // Split "Artist - Track" / "Track • Artist" cleanly when recognizable
        let (title, artist) = splitTitleAndArtist(cleaned: cleaned, site: site, fallbackArtist: site ?? browserName)

        return ParsedBrowserMedia(
            title: title.isEmpty ? (site ?? browserName) : title,
            artist: artist.isEmpty ? (site ?? browserName) : artist,
            album: site ?? browserName,
            siteName: siteBadge,
            artworkURL: artworkURL,
            youtubeVideoID: videoID,
            isRecognizedMediaSite: isRecognized
        )
    }

    public static func cleanTabTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading unread/notification counters like "(3) Song Name"
        if text.hasPrefix("("), let closeIdx = text.firstIndex(of: ")") {
            let inside = text[text.index(after: text.startIndex)..<closeIdx]
            if !inside.isEmpty && inside.allSatisfy(\.isNumber) {
                text = String(text[text.index(after: closeIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Strip known browser/site suffixes
        let suffixes = [
            " - YouTube Music",
            " - YouTube",
            " | Listen online for free on SoundCloud",
            " - SoundCloud",
            " - Twitch",
            " | Spotify",
            " - Spotify",
            " - Netflix",
            " on Vimeo",
            " - Vimeo",
            " | Bandcamp",
            " - Apple Music",
            " - Bilibili",
            " - Kick"
        ]
        for suffix in suffixes where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private static func splitTitleAndArtist(cleaned: String, site: String?, fallbackArtist: String) -> (String, String) {
        // Spotify Web format: "Song • Artist" or "Song - song and lyrics by Artist"
        if site == "Spotify Web" {
            if let range = cleaned.range(of: " • ") {
                let title = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let artist = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty && !artist.isEmpty { return (title, artist) }
            }
            if let range = cleaned.range(of: " - song and lyrics by ", options: .caseInsensitive) {
                let title = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let artist = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty && !artist.isEmpty { return (title, artist) }
            }
        }

        // Standard "Artist - Song" for YouTube / YouTube Music / SoundCloud
        if site == "YouTube" || site == "YouTube Music" || site == "SoundCloud" {
            for sep in [" - ", " – ", " — "] {
                if let range = cleaned.range(of: sep) {
                    let left = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let right = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !left.isEmpty && !right.isEmpty && left.count <= 48 {
                        return (right, left)
                    }
                }
            }
        }

        return (cleaned, fallbackArtist)
    }

    /// Parses output lines of the form `windowIdx||tabIdx||isActive||url||title`.
    public static func parseTabListOutput(_ output: String) -> [BrowserTabCandidate] {
        output
            .components(separatedBy: .newlines)
            .compactMap { line -> BrowserTabCandidate? in
                let parts = line.components(separatedBy: "||")
                guard parts.count >= 5,
                      let winIdx = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                      let tabIdx = Int(parts[1].trimmingCharacters(in: .whitespaces)) else {
                    return nil
                }
                let isActive = parts[2].trimmingCharacters(in: .whitespaces).lowercased() == "true"
                let url = parts[3].trimmingCharacters(in: .whitespaces)
                let title = parts[4...].joined(separator: "||").trimmingCharacters(in: .whitespaces)
                guard !url.isEmpty else { return nil }
                return BrowserTabCandidate(
                    windowIndex: winIdx,
                    tabIndex: tabIdx,
                    url: url,
                    title: title,
                    isActiveTab: isActive
                )
            }
    }
}

// MARK: - Universal AppleScript Templates & System Media Key Dispatcher

public enum UniversalMediaScripts {

    private static func escapeForAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    public static let vlcStateScript = """
    tell application "VLC"
        if not (exists current item) then
            return "STOPPED"
        end if
        set isPlay to playing
        set tName to name of current item
        set tDur to duration of current item
        set tPos to current time
        return (isPlay as string) & "||" & tName & "||" & (tDur as string) & "||" & (tPos as string)
    end tell
    """

    public static let vlcPlayPauseScript = """
    if application "VLC" is running then
        tell application "VLC" to play
    end if
    """

    public static let vlcNextScript = """
    if application "VLC" is running then
        tell application "VLC" to next
    end if
    """

    public static let vlcPreviousScript = """
    if application "VLC" is running then
        tell application "VLC" to previous
    end if
    """

    public static func vlcSeekScript(seconds: Int) -> String {
        """
        if application "VLC" is running then
            tell application "VLC" to set current time to \(max(0, seconds))
        end if
        """
    }

    public static let quickTimeStateScript = """
    tell application "QuickTime Player"
        if (count of documents) is 0 then
            return "STOPPED"
        end if
        tell front document
            set isPlay to playing
            set tName to name
            set tDur to duration
            set tPos to current time
            return (isPlay as string) & "||" & tName & "||" & (tDur as string) & "||" & (tPos as string)
        end tell
    end tell
    """

    public static let quickTimePlayPauseScript = """
    if application "QuickTime Player" is running then
        tell application "QuickTime Player"
            if (count of documents) > 0 then
                tell front document
                    if playing then
                        pause
                    else
                        play
                    end if
                end tell
            end if
        end tell
    end if
    """

    public static func quickTimeSeekScript(seconds: Int) -> String {
        """
        if application "QuickTime Player" is running then
            tell application "QuickTime Player"
                if (count of documents) > 0 then
                    set current time of front document to \(max(0, seconds))
                end if
            end tell
        end if
        """
    }

    /// Reads tab URLs and titles from any Chromium browser (Chrome, Brave, Arc, Helium, Edge, Vivaldi, Opera).
    /// Works with standard Automation permission — does NOT require "Allow JavaScript from Apple Events".
    public static func chromiumTabsScript(appName: String) -> String {
        let safe = escapeForAppleScript(appName)
        return """
        tell application "\(safe)"
            if (count of windows) is 0 then return ""
            set outLines to {}
            set winLimit to count of windows
            if winLimit > 4 then set winLimit to 4
            repeat with wIdx from 1 to winLimit
                set w to window wIdx
                set activeIdx to 1
                try
                    set activeIdx to active tab index of w
                end try
                set tabLimit to count of tabs of w
                if tabLimit > 25 then set tabLimit to 25
                repeat with tIdx from 1 to tabLimit
                    set t to tab tIdx of w
                    set tURL to ""
                    set tTitle to ""
                    try
                        set tURL to URL of t
                        set tTitle to title of t
                    end try
                    set isAct to "false"
                    if wIdx is 1 and tIdx is activeIdx then set isAct to "true"
                    if isAct is "true" or tURL contains "youtube.com" or tURL contains "youtu.be" or tURL contains "soundcloud.com" or tURL contains "open.spotify.com" or tURL contains "twitch.tv" or tURL contains "netflix.com" or tURL contains "vimeo.com" or tURL contains "bandcamp.com" or tURL contains "music.apple.com" or tURL contains "bilibili.com" or tURL contains "deezer.com" or tURL contains "tidal.com" or tURL contains "kick.com" then
                        set end of outLines to (wIdx as string) & "||" & (tIdx as string) & "||" & isAct & "||" & tURL & "||" & tTitle
                    end if
                end repeat
            end repeat
            set AppleScript's text item delimiters to linefeed
            return outLines as string
        end tell
        """
    }

    /// Reads tab URLs and titles from Safari (works without "Allow JavaScript from Apple Events").
    public static func safariTabsScript(appName: String) -> String {
        let safe = escapeForAppleScript(appName)
        return """
        tell application "\(safe)"
            if (count of windows) is 0 then return ""
            set outLines to {}
            set winLimit to count of windows
            if winLimit > 4 then set winLimit to 4
            repeat with wIdx from 1 to winLimit
                set w to window wIdx
                set curURL to ""
                try
                    set curURL to URL of current tab of w
                end try
                set tabLimit to count of tabs of w
                if tabLimit > 25 then set tabLimit to 25
                repeat with tIdx from 1 to tabLimit
                    set t to tab tIdx of w
                    set tURL to ""
                    set tTitle to ""
                    try
                        set tURL to URL of t
                        set tTitle to name of t
                    end try
                    set isAct to "false"
                    if wIdx is 1 and tURL is curURL and tURL is not "" then set isAct to "true"
                    if isAct is "true" or tURL contains "youtube.com" or tURL contains "youtu.be" or tURL contains "soundcloud.com" or tURL contains "open.spotify.com" or tURL contains "twitch.tv" or tURL contains "netflix.com" or tURL contains "vimeo.com" or tURL contains "bandcamp.com" or tURL contains "music.apple.com" or tURL contains "bilibili.com" or tURL contains "deezer.com" or tURL contains "tidal.com" or tURL contains "kick.com" then
                        set end of outLines to (wIdx as string) & "||" & (tIdx as string) & "||" & isAct & "||" & tURL & "||" & tTitle
                    end if
                end repeat
            end repeat
            set AppleScript's text item delimiters to linefeed
            return outLines as string
        end tell
        """
    }

    private static let domQueryJS = #"""
    (function(){
      var els = Array.from(document.querySelectorAll('video, audio'));
      var el = els.find(function(e){ return !e.paused && !e.ended && e.readyState > 1; })
        || els.find(function(e){ return e.duration > 0; })
        || els[0];
      var ms = (navigator.mediaSession && navigator.mediaSession.metadata) ? navigator.mediaSession.metadata : null;
      var playing = el ? (!el.paused && !el.ended) : (navigator.mediaSession && navigator.mediaSession.playbackState === 'playing');
      var title = (ms && ms.title) ? ms.title : (document.title || '');
      var artist = (ms && ms.artist) ? ms.artist : '';
      var album = (ms && ms.album) ? ms.album : '';
      var dur = (el && isFinite(el.duration) && el.duration > 0) ? el.duration : 0;
      var pos = (el && isFinite(el.currentTime) && el.currentTime >= 0) ? el.currentTime : 0;
      var art = '';
      if (ms && ms.artwork && ms.artwork.length > 0) {
        art = ms.artwork[ms.artwork.length - 1].src || '';
      }
      return (playing ? 'playing' : 'paused') + '||' + title + '||' + artist + '||' + album + '||' + dur + '||' + pos + '||' + art;
    })();
    """#

    public enum BrowserControlAction: Sendable {
        case playPause
        case next
        case previous
        case seek(Double)

        var javascript: String {
            switch self {
            case .playPause:
                return #"""
                (function(){
                  var els = Array.from(document.querySelectorAll('video, audio'));
                  var el = els.find(function(e){ return !e.paused && !e.ended; }) || els.find(function(e){ return e.duration > 0; }) || els[0];
                  if (el) { if (el.paused) { el.play(); } else { el.pause(); } return 'ok'; }
                  var btn = document.querySelector('.ytp-play-button, #play-pause-button, [data-testid="control-button-playpause"], .playControl');
                  if (btn) { btn.click(); return 'ok'; }
                  return 'none';
                })();
                """#
            case .next:
                return #"""
                (function(){
                  var btn = document.querySelector('.ytp-next-button, .next-button, [data-testid="control-button-skip-forward"], .skipControl__next, [aria-label="Next"], [aria-label="Next track"]');
                  if (btn) { btn.click(); return 'ok'; }
                  var el = document.querySelector('video, audio');
                  if (el && isFinite(el.duration)) { el.currentTime = Math.min(el.duration, el.currentTime + 10); return 'ok'; }
                  return 'none';
                })();
                """#
            case .previous:
                return #"""
                (function(){
                  var el = document.querySelector('video, audio');
                  if (el && el.currentTime > 3) { el.currentTime = 0; return 'ok'; }
                  var btn = document.querySelector('.ytp-prev-button, .previous-button, [data-testid="control-button-skip-back"], .skipControl__previous, [aria-label="Previous"], [aria-label="Previous track"]');
                  if (btn) { btn.click(); return 'ok'; }
                  if (el) { el.currentTime = 0; return 'ok'; }
                  return 'none';
                })();
                """#
            case .seek(let sec):
                let clamped = max(0, sec)
                return #"""
                (function(){
                  var el = document.querySelector('video, audio');
                  if (el && isFinite(el.duration)) { el.currentTime = Math.max(0, Math.min(el.duration, \#(clamped))); return 'ok'; }
                  return 'none';
                })();
                """#
            }
        }
    }

    public static func browserDOMQueryScript(kind: MediaAppKind, windowIndex: Int, tabIndex: Int) -> String? {
        let safeJS = escapeForAppleScript(domQueryJS.replacingOccurrences(of: "\n", with: " "))
        switch kind {
        case .chromium(let name, _):
            let safeName = escapeForAppleScript(name)
            return """
            tell application "\(safeName)"
                execute tab \(tabIndex) of window \(windowIndex) javascript "\(safeJS)"
            end tell
            """
        case .safari(let name, _):
            let safeName = escapeForAppleScript(name)
            return """
            tell application "\(safeName)"
                do JavaScript "\(safeJS)" in tab \(tabIndex) of window \(windowIndex)
            end tell
            """
        default:
            return nil
        }
    }

    public static func browserDOMControlScript(
        kind: MediaAppKind,
        windowIndex: Int,
        tabIndex: Int,
        action: BrowserControlAction
    ) -> String? {
        let safeJS = escapeForAppleScript(action.javascript.replacingOccurrences(of: "\n", with: " "))
        switch kind {
        case .chromium(let name, _):
            let safeName = escapeForAppleScript(name)
            return """
            tell application "\(safeName)"
                execute tab \(tabIndex) of window \(windowIndex) javascript "\(safeJS)"
            end tell
            """
        case .safari(let name, _):
            let safeName = escapeForAppleScript(name)
            return """
            tell application "\(safeName)"
                do JavaScript "\(safeJS)" in tab \(tabIndex) of window \(windowIndex)
            end tell
            """
        default:
            return nil
        }
    }
}

// MARK: - Universal System Media Key Dispatcher (Fallback for Non-JS Browsers & Generic Players)

public enum SystemMediaKey: Int32, Sendable {
    case playPause = 16 // NX_KEYTYPE_PLAY
    case next = 17      // NX_KEYTYPE_NEXT
    case previous = 18  // NX_KEYTYPE_PREVIOUS
}

public enum SystemMediaKeyController {
    /// Posts standard macOS hardware media key down + up events so any Now Playing app
    /// (Chrome, Brave, Helium, Safari, Firefox, VLC, IINA, Podcasts, TV) responds seamlessly.
    public static func send(_ key: SystemMediaKey) {
        postMediaKey(key.rawValue, down: true)
        postMediaKey(key.rawValue, down: false)
    }

    private static func postMediaKey(_ keyCode: Int32, down: Bool) {
        let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
        let data1 = Int((keyCode << 16) | (down ? 0xa00 : 0xb00))
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        ) else { return }
        event.cgEvent?.post(tap: .cghidEventTap)
    }
}
