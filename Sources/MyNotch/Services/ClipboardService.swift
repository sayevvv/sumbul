import AppKit
import Combine
import CryptoKit
import Foundation
import ImageIO

public enum ClipboardFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case images = "Images"
    case text = "Text"

    public var id: String { rawValue }
}

public struct ClipboardEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var timestamp: Date
    public var isPinned: Bool
    public var kind: String // "image", "url", "code", "text"

    // Optional rich image metadata (pixel data lives on disk under Application Support, never inside UserDefaults)
    public var imageFileName: String?
    public var imageWidth: Int?
    public var imageHeight: Int?
    public var imageByteSize: Int64?
    public var imageHash: String?

    public init(
        id: UUID = UUID(),
        text: String,
        timestamp: Date = Date(),
        isPinned: Bool = false,
        kind: String = "text",
        imageFileName: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        imageByteSize: Int64? = nil,
        imageHash: String? = nil
    ) {
        self.id = id
        self.text = text
        self.timestamp = timestamp
        self.isPinned = isPinned
        self.kind = kind
        self.imageFileName = imageFileName
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.imageByteSize = imageByteSize
        self.imageHash = imageHash
    }

    public var isImage: Bool {
        kind == "image" && imageFileName != nil
    }

    public var dimensionsText: String? {
        guard let w = imageWidth, let h = imageHeight, w > 0, h > 0 else { return nil }
        return "\(w)×\(h)"
    }

    public var formattedByteSize: String? {
        guard let bytes = imageByteSize, bytes > 0 else { return nil }
        return FileByteFormatter.string(fromByteCount: bytes)
    }
}

@MainActor
public final class ClipboardService: ObservableObject {
    public static let shared = ClipboardService()

    public static let monitoringPausedKey = "MyNotch.Clipboard.isMonitoringPaused"
    public static let excludePasswordAppsKey = "MyNotch.Clipboard.excludePasswordApps"
    public static let excludeTerminalAppsKey = "MyNotch.Clipboard.excludeTerminalApps"

    @Published public var items: [ClipboardEntry] = [] {
        didSet {
            if !isUnloadingFromRAM {
                saveHistory()
            }
        }
    }
    @Published public var searchQuery: String = ""
    @Published public var activeFilter: ClipboardFilter = .all
    @Published public private(set) var lastCopiedID: UUID?
    /// Bounded live thumbnail cache mirrored only while the Clips tab is active.
    @Published public private(set) var thumbnails: [UUID: NSImage] = [:]

    /// Pauses clipboard history recording without deleting existing clips.
    @Published public var isMonitoringPaused: Bool {
        didSet {
            guard !isInitializing else { return }
            defaults.set(isMonitoringPaused, forKey: Self.monitoringPausedKey)
            if isMonitoringPaused {
                monitorTimer?.invalidate()
                monitorTimer = nil
            } else {
                // Skip anything copied while paused so secrets copied during pause are never captured on resume.
                lastChangeCount = NSPasteboard.general.changeCount
                updateMonitorTimer()
            }
        }
    }

    /// Automatically ignores clipboard writes while a password manager or Keychain is frontmost (default ON).
    @Published public var excludePasswordApps: Bool {
        didSet {
            guard !isInitializing else { return }
            defaults.set(excludePasswordApps, forKey: Self.excludePasswordAppsKey)
        }
    }

    /// Automatically ignores clipboard writes while a terminal emulator is frontmost (opt-in).
    @Published public var excludeTerminalApps: Bool {
        didSet {
            guard !isInitializing else { return }
            defaults.set(excludeTerminalApps, forKey: Self.excludeTerminalAppsKey)
        }
    }

    /// Snapshot of persisted history metrics (accurate even when Clips tab is closed and `items` is unloaded from RAM).
    @Published public private(set) var storedEntryCount: Int = 0
    @Published public private(set) var storedImageCount: Int = 0
    @Published public private(set) var storedImageBytes: Int64 = 0

    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var monitorTimer: Timer?
    private let defaults: UserDefaults
    private let storageKey: String
    private let imagesDirectory: URL
    private let frontmostAppBundleIDProvider: () -> String?
    private let maxItems = 30
    private let maxImageItems = 15
    private let maxStringLength = 4096
    private let maxImageBytes = 40 * 1024 * 1024

    private static let ignoredPasteboardTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword"
    ]

    public nonisolated static let passwordManagerBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.1password.browser-helper",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "org.keepassx.keepassx",
        "com.mstarke.macpass",
        "com.apple.passwords",
        "com.apple.keychainaccess",
        "com.dashlane.dashlane",
        "com.lastpass.lastpass",
        "in.sinew.enpass-desktop",
        "com.nordpass.macos",
        "ch.protonmail.pass"
    ]

    public nonisolated static let terminalAppBundleIDs: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "dev.warp.warp-preview",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "io.alacritty",
        "com.github.wez.wezterm",
        "co.zeit.hyper",
        "org.tabby"
    ]

    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
    private var inFlightThumbnails = Set<UUID>()
    private var thumbnailTasks: [UUID: Task<Void, Never>] = [:]

    private var isModuleEnabled: Bool = true
    private var isTabActive: Bool = false
    private var isUnloadingFromRAM: Bool = false
    private var isInitializing: Bool = true
    private var hasCleanedOrphans = false
    private let monitorPasteboard: Bool

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "MyNotch.clipboardHistory.v1",
        imagesDirectory: URL? = nil,
        startMonitor: Bool = true,
        frontmostAppBundleIDProvider: @escaping () -> String? = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.imagesDirectory = imagesDirectory ?? Self.defaultImagesDirectory()
        self.monitorPasteboard = startMonitor
        self.frontmostAppBundleIDProvider = frontmostAppBundleIDProvider
        self.isMonitoringPaused = defaults.bool(forKey: Self.monitoringPausedKey)
        self.excludePasswordApps = defaults.object(forKey: Self.excludePasswordAppsKey) as? Bool ?? true
        self.excludeTerminalApps = defaults.bool(forKey: Self.excludeTerminalAppsKey)
        self.isInitializing = false
        refreshStorageMetrics()
        if startMonitor {
            updateMonitorTimer()
        }
    }

    /// Determines whether clipboard writes from the given frontmost app should be skipped for privacy.
    public nonisolated static func shouldIgnoreSourceApp(
        bundleIdentifier: String?,
        excludePasswordApps: Bool,
        excludeTerminalApps: Bool
    ) -> Bool {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return false
        }
        if excludePasswordApps {
            if passwordManagerBundleIDs.contains(raw)
                || raw.hasPrefix("com.agilebits.onepassword")
                || raw.hasPrefix("com.1password.") {
                return true
            }
        }
        if excludeTerminalApps, terminalAppBundleIDs.contains(raw) {
            return true
        }
        return false
    }

    private static func defaultImagesDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Sumbul", isDirectory: true)
            .appendingPathComponent("clipboard-images", isDirectory: true)
    }

    private func unloadItemsFromRAM() {
        cancelAllThumbnailTasks()
        if !thumbnails.isEmpty {
            thumbnails.removeAll(keepingCapacity: false)
        }
        guard !items.isEmpty else { return }
        isUnloadingFromRAM = true
        items.removeAll(keepingCapacity: false)
        isUnloadingFromRAM = false
    }

    public func applyLifecycleState(isModuleEnabled: Bool, isTabActive: Bool) {
        self.isModuleEnabled = isModuleEnabled
        self.isTabActive = isTabActive

        if !isModuleEnabled {
            monitorTimer?.invalidate()
            monitorTimer = nil
            thumbnailCache.removeAllObjects()
            unloadItemsFromRAM()
            return
        }

        updateMonitorTimer()
        if isTabActive {
            if items.isEmpty {
                loadHistory()
                if monitorPasteboard {
                    checkPasteboard(forceInitial: items.isEmpty)
                }
            } else if monitorPasteboard {
                checkPasteboard(forceInitial: false)
            }
            primeVisibleImageThumbnails()
        } else {
            unloadItemsFromRAM()
        }
    }

    private func updateMonitorTimer() {
        guard isModuleEnabled && monitorPasteboard && !isMonitoringPaused else {
            monitorTimer?.invalidate()
            monitorTimer = nil
            return
        }
        guard monitorTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkPasteboard(forceInitial: false)
            }
        }
        timer.tolerance = 0.4
        monitorTimer = timer
    }

    public var imageCount: Int {
        items.filter(\.isImage).count
    }

    public var filteredItems: [ClipboardEntry] {
        let base: [ClipboardEntry]
        switch activeFilter {
        case .all:
            base = items
        case .images:
            base = items.filter(\.isImage)
        case .text:
            base = items.filter { !$0.isImage }
        }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return base }
        return base.filter { entry in
            if entry.text.lowercased().contains(query) { return true }
            if entry.isImage {
                if "image".contains(query) || "screenshot".contains(query) || "png".contains(query) {
                    return true
                }
                if let dims = entry.dimensionsText?.lowercased(), dims.contains(query) {
                    return true
                }
            }
            return false
        }
    }

    // MARK: - Image File URL & Bounded Async Thumbnails

    public func imageURL(for entry: ClipboardEntry) -> URL? {
        guard let fileName = entry.imageFileName, !fileName.isEmpty else { return nil }
        let url = imagesDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func thumbnail(for entry: ClipboardEntry) -> NSImage? {
        guard entry.isImage, let fileName = entry.imageFileName else { return nil }
        if let live = thumbnails[entry.id] {
            return live
        }
        if let cached = thumbnailCache.object(forKey: fileName as NSString) {
            return cached
        }
        return nil
    }

    public func requestThumbnailIfNeeded(for entry: ClipboardEntry) {
        guard entry.isImage, let fileName = entry.imageFileName else { return }
        if thumbnails[entry.id] != nil { return }
        if let cached = thumbnailCache.object(forKey: fileName as NSString) {
            thumbnails[entry.id] = cached
            return
        }
        guard !inFlightThumbnails.contains(entry.id),
              let url = imageURL(for: entry) else { return }

        inFlightThumbnails.insert(entry.id)
        let entryID = entry.id
        let task = Task { [weak self] in
            let image: NSImage? = await Task.detached(priority: .userInitiated) {
                Self.decodeThumbnail(at: url, maxPixel: 112)
            }.value

            guard let self else { return }
            self.inFlightThumbnails.remove(entryID)
            self.thumbnailTasks[entryID] = nil
            guard !Task.isCancelled, let image else { return }

            let cost = Int(image.size.width * image.size.height * 4)
            self.thumbnailCache.setObject(image, forKey: fileName as NSString, cost: max(1024, cost))
            if self.isTabActive || !self.items.isEmpty {
                self.thumbnails[entryID] = image
            }
        }
        thumbnailTasks[entryID] = task
    }

    private func primeVisibleImageThumbnails() {
        for entry in items.filter(\.isImage).prefix(12) {
            requestThumbnailIfNeeded(for: entry)
        }
    }

    private func cancelAllThumbnailTasks() {
        for (_, task) in thumbnailTasks {
            task.cancel()
        }
        thumbnailTasks.removeAll()
        inFlightThumbnails.removeAll()
    }

    // MARK: - Actions (Copy, Convert, Shelf, Quick Look, Pin, Delete)

    public func copyItem(_ entry: ClipboardEntry) {
        let pb = NSPasteboard.general
        pb.clearContents()

        if entry.isImage, let url = imageURL(for: entry), let pngData = try? Data(contentsOf: url) {
            pb.setData(pngData, forType: .png)
            if let img = NSImage(data: pngData), let tiff = img.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
        } else {
            pb.setString(entry.text, forType: .string)
        }

        lastChangeCount = pb.changeCount
        lastCopiedID = entry.id

        // Move to top (respecting pinned ordering) in a single atomic mutation & disk save
        if let idx = items.firstIndex(where: { $0.id == entry.id }) {
            var next = items
            var updated = next.remove(at: idx)
            updated.timestamp = Date()
            next.insert(updated, at: 0)
            Self.sortEntries(&next)
            items = next
        }
    }

    /// Sends a rich clipboard image straight into Sumbul's native In-Notch Ember Glass Convert Panel.
    public func convertImageEntry(_ entry: ClipboardEntry) {
        guard entry.isImage, let url = imageURL(for: entry) else { return }
        let configuredDest = FileConverterSettings.shared.outputDestination
        // Avoid writing converted files inside Application Support/clipboard-images; save to Desktop by default
        let destination: ConverterOutputDestination = (configuredDest == .sameFolder) ? .desktop : configuredDest
        FileShelfService.shared.beginInlineConvert(urls: [url], destinationOverride: destination)
        NotchViewModel.shared.selectTab(.shelf)
    }

    /// Parks a rich clipboard image straight onto Sumbul's File Shelf for dragging across Spaces.
    @discardableResult
    public func parkImageEntryOnShelf(_ entry: ClipboardEntry) -> Bool {
        guard entry.isImage, let url = imageURL(for: entry) else { return false }
        let added = FileShelfService.shared.add(urls: [url])
        if added > 0 {
            FileShelfService.shared.flashStatus("Parked clip image")
        }
        return added > 0
    }

    public func quickLookImageEntry(_ entry: ClipboardEntry) {
        guard entry.isImage, let url = imageURL(for: entry) else { return }
        FileShelfService.shared.quickLook(urls: [url])
    }

    public func revealImageEntryInFinder(_ entry: ClipboardEntry) {
        guard entry.isImage, let url = imageURL(for: entry) else { return }
        FileShelfService.shared.revealInFinder(urls: [url])
    }

    public func togglePin(_ entry: ClipboardEntry) {
        guard let idx = items.firstIndex(where: { $0.id == entry.id }) else { return }
        var next = items
        next[idx].isPinned.toggle()
        Self.sortEntries(&next)
        items = next
    }

    public func deleteItem(_ entry: ClipboardEntry) {
        if let fileName = entry.imageFileName {
            removeImageFile(named: fileName)
        }
        thumbnailTasks[entry.id]?.cancel()
        thumbnailTasks[entry.id] = nil
        inFlightThumbnails.remove(entry.id)
        thumbnails.removeValue(forKey: entry.id)
        items.removeAll { $0.id == entry.id }
    }

    public func clearUnpinned() {
        let removed = items.filter { !$0.isPinned }
        for entry in removed {
            if let fileName = entry.imageFileName {
                removeImageFile(named: fileName)
            }
            thumbnailTasks[entry.id]?.cancel()
            thumbnailTasks[entry.id] = nil
            inFlightThumbnails.remove(entry.id)
            thumbnails.removeValue(forKey: entry.id)
        }
        items.removeAll { !$0.isPinned }
    }

    /// Permanently deletes all clipboard history (including pinned items) from UserDefaults and removes all stored clipboard images from disk.
    public func clearAllHistory() {
        cancelAllThumbnailTasks()
        thumbnails.removeAll(keepingCapacity: false)
        thumbnailCache.removeAllObjects()

        isUnloadingFromRAM = true
        items.removeAll(keepingCapacity: false)
        isUnloadingFromRAM = false

        defaults.removeObject(forKey: storageKey)
        let fm = FileManager.default
        if fm.fileExists(atPath: imagesDirectory.path) {
            try? fm.removeItem(at: imagesDirectory)
        }
        lastChangeCount = NSPasteboard.general.changeCount
        refreshStorageMetrics()
    }

    /// Recomputes stored entry count, image count, and on-disk image byte size without hydrating thumbnails.
    public func refreshStorageMetrics() {
        let entries: [ClipboardEntry]
        if !items.isEmpty {
            entries = items
        } else if let data = defaults.data(forKey: storageKey),
                  let decoded = try? JSONDecoder().decode([ClipboardEntry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }

        let count = entries.count
        let imgCount = entries.filter(\.isImage).count
        var bytes: Int64 = 0
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for file in files {
                if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    bytes += Int64(size)
                }
            }
        }
        if storedEntryCount != count { storedEntryCount = count }
        if storedImageCount != imgCount { storedImageCount = imgCount }
        if storedImageBytes != bytes { storedImageBytes = bytes }
    }

    // MARK: - Recording Helpers (Used by Pasteboard Monitor & Unit Tests)

    @discardableResult
    public func recordText(_ rawText: String) -> ClipboardEntry? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let storedText = rawText.count > maxStringLength ? String(rawText.prefix(maxStringLength)) : rawText

        let shouldUnloadAfter = !isTabActive && items.isEmpty
        if shouldUnloadAfter {
            loadHistory()
        }

        var next = items
        if let existingIdx = next.firstIndex(where: { !$0.isImage && $0.text == storedText }) {
            var existing = next.remove(at: existingIdx)
            existing.timestamp = Date()
            next.insert(existing, at: 0)
            Self.sortEntries(&next)
            items = next
            if shouldUnloadAfter { unloadItemsFromRAM() }
            return existing
        }

        let entry = ClipboardEntry(
            text: storedText,
            timestamp: Date(),
            isPinned: false,
            kind: Self.classifyKind(trimmed)
        )
        next.insert(entry, at: 0)
        trimOverflow(&next)
        Self.sortEntries(&next)
        items = next
        if shouldUnloadAfter { unloadItemsFromRAM() }
        return entry
    }

    /// Normalizes raw PNG/TIFF/JPEG/HEIC image bytes into a crisp on-disk PNG clip with SHA-256 deduplication.
    @discardableResult
    public func recordImageData(_ rawData: Data, suggestedName: String? = nil) -> ClipboardEntry? {
        guard !rawData.isEmpty, rawData.count <= maxImageBytes else { return nil }
        guard let normalized = Self.normalizeImageDataToPNG(rawData) else { return nil }
        guard normalized.width >= 8, normalized.height >= 8 else { return nil }

        let digest = SHA256.hash(data: normalized.pngData)
        let hashHex = digest.map { String(format: "%02x", $0) }.joined()

        let shouldUnloadAfter = !isTabActive && items.isEmpty
        if shouldUnloadAfter {
            loadHistory()
        }

        var next = items
        // Deduplicate identical images via SHA-256 hash
        if let existingIdx = next.firstIndex(where: { $0.isImage && $0.imageHash == hashHex }),
           let fileName = next[existingIdx].imageFileName,
           FileManager.default.fileExists(atPath: imagesDirectory.appendingPathComponent(fileName).path) {
            var existing = next.remove(at: existingIdx)
            existing.timestamp = Date()
            next.insert(existing, at: 0)
            Self.sortEntries(&next)
            items = next
            if shouldUnloadAfter { unloadItemsFromRAM() }
            return existing
        }

        let entryID = UUID()
        let fileName = Self.makeImageFileName(suggestedName: suggestedName, id: entryID)
        let fileURL = imagesDirectory.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
            try normalized.pngData.write(to: fileURL, options: .atomic)
        } catch {
            return nil
        }

        let displayTitle: String
        if let suggestedName, !suggestedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayTitle = suggestedName
        } else {
            displayTitle = "Screenshot \(normalized.width)×\(normalized.height)"
        }

        let entry = ClipboardEntry(
            id: entryID,
            text: displayTitle,
            timestamp: Date(),
            isPinned: false,
            kind: "image",
            imageFileName: fileName,
            imageWidth: normalized.width,
            imageHeight: normalized.height,
            imageByteSize: Int64(normalized.pngData.count),
            imageHash: hashHex
        )

        if let thumb = Self.decodeThumbnail(at: fileURL, maxPixel: 112) {
            let cost = Int(thumb.size.width * thumb.size.height * 4)
            thumbnailCache.setObject(thumb, forKey: fileName as NSString, cost: max(1024, cost))
            if isTabActive || !shouldUnloadAfter {
                thumbnails[entry.id] = thumb
            }
        }

        next.insert(entry, at: 0)
        trimOverflow(&next)
        Self.sortEntries(&next)
        items = next
        if shouldUnloadAfter { unloadItemsFromRAM() }
        return entry
    }

    // MARK: - Pasteboard Monitoring

    private func checkPasteboard(forceInitial: Bool) {
        guard isModuleEnabled && !isMonitoringPaused else { return }
        let pb = NSPasteboard.general
        let currentCount = pb.changeCount
        guard forceInitial || currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        // Respect user-configured app privacy exclusions (Password Managers / Terminal apps)
        if Self.shouldIgnoreSourceApp(
            bundleIdentifier: frontmostAppBundleIDProvider(),
            excludePasswordApps: excludePasswordApps,
            excludeTerminalApps: excludeTerminalApps
        ) {
            return
        }

        // Password managers and other apps mark secrets (nspasteboard.org convention); never record those
        if let types = pb.types,
           types.contains(where: { Self.ignoredPasteboardTypes.contains($0.rawValue) }) {
            return
        }

        // 1. Handle Finder file copies carefully so copying a folder or PDF never records a Finder TIFF icon as a screenshot!
        let copiedFileURLs = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []

        if !copiedFileURLs.isEmpty {
            if copiedFileURLs.count == 1,
               let fileURL = copiedFileURLs.first,
               FileConverterEngine.categorize(url: fileURL) == .image,
               FileByteFormatter.fileSize(at: fileURL) <= maxImageBytes,
               let fileData = try? Data(contentsOf: fileURL) {
                _ = recordImageData(fileData, suggestedName: fileURL.lastPathComponent)
                return
            }
            // Non-image files/folders: skip Finder's TIFF icon and fall back to text only if explicitly copied
            return
        }

        // 2. True clipboard images & screenshots (⌘⌃⇧4, Browser "Copy Image", Preview, Figma, etc.)
        if let pngData = pb.data(forType: .png) {
            if recordImageData(pngData) != nil { return }
        }
        if let tiffData = pb.data(forType: .tiff) {
            if recordImageData(tiffData) != nil { return }
        }

        // 3. Standard text, URL, or code clip
        if let rawText = pb.string(forType: .string) {
            _ = recordText(rawText)
        }
    }

    // MARK: - Image Normalization, Naming & Disk Housekeeping

    private struct NormalizedPNG {
        let pngData: Data
        let width: Int
        let height: Int
    }

    private static func normalizeImageDataToPNG(_ data: Data) -> NormalizedPNG? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            return nil
        }

        // Fast path: if already valid PNG, keep lossless bytes directly without re-encoding
        if let uti = CGImageSourceGetType(source) as String?, uti == "public.png" {
            return NormalizedPNG(pngData: data, width: width, height: height)
        }

        // Convert TIFF / JPEG / HEIC / WebP pasteboard data to canonical PNG
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData as CFMutableData, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return NormalizedPNG(pngData: mutableData as Data, width: cgImage.width, height: cgImage.height)
    }

    private nonisolated static func decodeThumbnail(at url: URL, maxPixel: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private static func makeImageFileName(suggestedName: String?, id: UUID) -> String {
        let suffix = String(id.uuidString.prefix(4)).lowercased()
        if let suggestedName {
            let stem = URL(fileURLWithPath: suggestedName)
                .deletingPathExtension()
                .lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let safeStem = stem
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            if !safeStem.isEmpty {
                let capped = String(safeStem.prefix(42))
                return "\(capped)-\(suffix).png"
            }
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        return "Clip-\(stamp)-\(suffix).png"
    }

    private func trimOverflow(_ array: inout [ClipboardEntry]) {
        // Enforce bounded disk image count first
        while array.filter(\.isImage).count > maxImageItems {
            if let victimIdx = array.lastIndex(where: { $0.isImage && !$0.isPinned }) {
                let victim = array.remove(at: victimIdx)
                if let fileName = victim.imageFileName { removeImageFile(named: fileName) }
            } else if let victimIdx = array.lastIndex(where: { $0.isImage }) {
                let victim = array.remove(at: victimIdx)
                if let fileName = victim.imageFileName { removeImageFile(named: fileName) }
            } else {
                break
            }
        }

        // Enforce total history cap
        while array.count > maxItems {
            let victim: ClipboardEntry
            if let lastUnpinned = array.lastIndex(where: { !$0.isPinned }) {
                victim = array.remove(at: lastUnpinned)
            } else {
                victim = array.removeLast()
            }
            if let fileName = victim.imageFileName {
                removeImageFile(named: fileName)
            }
        }
    }

    private func removeImageFile(named fileName: String) {
        thumbnailCache.removeObject(forKey: fileName as NSString)
        let url = imagesDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
    }

    private func cleanOrphanImageFiles(keeping entries: [ClipboardEntry]) {
        guard !hasCleanedOrphans else { return }
        hasCleanedOrphans = true
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: imagesDirectory.path) else { return }
        let kept = Set(entries.compactMap(\.imageFileName))
        for file in files where !kept.contains(file) {
            try? fm.removeItem(at: imagesDirectory.appendingPathComponent(file))
        }
    }

    private static func sortEntries(_ array: inout [ClipboardEntry]) {
        array.sort { a, b in
            if a.isPinned != b.isPinned {
                return a.isPinned && !b.isPinned
            }
            return a.timestamp > b.timestamp
        }
    }

    private static func classifyKind(_ text: String) -> String {
        if text.hasPrefix("http://") || text.hasPrefix("https://") {
            return "url"
        }
        if text.contains("{") && text.contains("}") ||
           text.contains("func ") || text.contains("import ") || text.contains("const ") {
            return "code"
        }
        return "text"
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
        refreshStorageMetrics()
    }

    public func loadHistory() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([ClipboardEntry].self, from: data) else {
            return
        }
        // Drop image entries whose underlying PNG was manually removed from disk
        let fm = FileManager.default
        let valid = decoded.filter { entry in
            guard entry.isImage, let fileName = entry.imageFileName else { return true }
            return fm.fileExists(atPath: imagesDirectory.appendingPathComponent(fileName).path)
        }
        isUnloadingFromRAM = true
        self.items = valid
        isUnloadingFromRAM = false
        if valid.count != decoded.count {
            saveHistory()
        }
        cleanOrphanImageFiles(keeping: valid)
    }
}
