import AppKit
import Combine
import Foundation
import ImageIO
import QuickLookThumbnailing

/// Sub-target zones inside the Notch Drop Overlay when dragging external files onto the notch.
public enum ShelfDropTarget: Equatable, Sendable {
    case shelf
    case convert
    case airDrop
}

/// Manages parked files on Sumbul's Notch File Shelf with zero idle overhead:
/// - Lazy loads persisted references on demand
/// - Resolves macOS file bookmarks so moved/renamed files stay valid
/// - Prunes deleted/trashed files cleanly
/// - Caches thumbnails in a bounded `NSCache` evicted whenever the Shelf tab closes
/// - Hosts the native in-Notch Convert session (Ember Glass UI, zero floating wheel)
@MainActor
public final class FileShelfService: ObservableObject {
    public static let shared = FileShelfService()

    public static let maxItems = 60

    @Published public private(set) var items: [ShelfItem] = []
    /// Explicit multi-select mode toggled via the Shelf header's "Select" button.
    /// Default is `false` so Shelf stays strictly one-by-one until the user opts in.
    @Published public var isSelectionMode: Bool = false
    /// Currently selected Shelf item IDs (active only while `isSelectionMode == true`).
    @Published public var selectedIDs: Set<UUID> = []
    /// Live thumbnail map mirrored from `thumbnailCache` only while the Shelf tab is active.
    @Published public private(set) var thumbnails: [UUID: NSImage] = [:]
    /// True while an external file drag is hovering over the notch drop zones.
    @Published public var isReceivingExternalDrop: Bool = false
    /// Subtle Stage-1 drag hint active when the user starts dragging a file anywhere on screen
    /// before approaching the upper drop funnel.
    @Published public var isExternalDragHintActive: Bool = false
    /// Number of files currently in an active external Finder drag (for `"DROP N FILES"` hint label).
    @Published public var externalDragItemCount: Int = 0
    /// Highlighted drop pad (`shelf`, `convert`, or `airDrop`) during an external drag.
    @Published public var activeDropTarget: ShelfDropTarget? = nil
    /// Short feedback banner shown after Zip / Copy / AirDrop actions inside the Shelf tab.
    @Published public var statusMessage: String? = nil

    // MARK: - Inline Notch Convert Session State

    /// Source files currently loaded into the in-Notch Convert panel. Empty when inactive.
    @Published public var convertURLs: [URL] = []
    /// Active mode inside the in-Notch Convert panel (`.convert` or `.tools`).
    @Published public var convertMode: WheelMode = .convert
    /// Fast preview thumbnail for the primary file loaded in the in-Notch Convert panel.
    @Published public var convertPreviewThumbnail: NSImage? = nil
    /// True while an offline conversion is running inside the Notch panel.
    @Published public var isConverting: Bool = false
    /// Target title currently being converted (e.g. `"WEBP"`).
    @Published public var activeConvertTargetTitle: String? = nil
    /// Latest conversion result displayed inline inside the Notch panel.
    @Published public var latestConvertResult: ConversionJobResult? = nil

    private let store: FileShelfStore
    private var lastSelectedID: UUID?
    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    private var hasLoaded = false
    private var isModuleEnabled = true
    private var isTabActive = false
    private var inFlightThumbnails = Set<UUID>()
    private var thumbnailTasks: [UUID: Task<Void, Never>] = [:]
    private var convertTask: Task<Void, Never>?
    private var convertThumbTask: Task<Void, Never>?
    private var convertDestinationOverride: ConverterOutputDestination?
    private var statusWorkItem: DispatchWorkItem?

    public init(store: FileShelfStore? = nil) {
        self.store = store ?? .shared
    }

    public var isConvertPanelActive: Bool {
        !convertURLs.isEmpty
    }

    public var convertTotalInputBytes: Int64 {
        FileByteFormatter.totalSize(of: convertURLs)
    }

    public var convertSlices: [WheelSliceItem] {
        guard !convertURLs.isEmpty else { return [] }
        let mode: WheelMode = (convertMode == .tools) ? .tools : .convert
        return FileConverterEngine.slices(for: convertURLs, mode: mode)
    }

    public var totalCachedBytes: Int64 {
        items.reduce(0) { $0 + $1.cachedFileSize }
    }

    public var validItemURLs: [URL] {
        items.compactMap { existingURL(for: $0) }
    }

    public var selectedItems: [ShelfItem] {
        guard isSelectionMode, !selectedIDs.isEmpty else { return [] }
        return items.filter { selectedIDs.contains($0.id) }
    }

    public var selectedURLs: [URL] {
        selectedItems.compactMap { existingURL(for: $0) }
    }

    public var selectedCachedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.cachedFileSize }
    }

    public var hasSelection: Bool {
        isSelectionMode && !selectedIDs.isEmpty
    }

    public var isAllSelected: Bool {
        isSelectionMode && !items.isEmpty && selectedIDs.count == items.count
    }

    /// URLs targeted by toolbar actions: selected items in selection mode, otherwise all shelf items.
    public var effectiveActionURLs: [URL] {
        isSelectionMode ? selectedURLs : validItemURLs
    }

    /// URLs to drag when dragging a specific tile: drags the full selection only when in selection mode
    /// and the dragged tile is selected; otherwise strictly drags that single tile.
    public func dragURLs(startingFrom item: ShelfItem) -> [URL] {
        if isSelectionMode && selectedIDs.contains(item.id) {
            return selectedURLs
        }
        return existingURL(for: item).map { [$0] } ?? []
    }

    // MARK: - Explicit Multi-Selection Mode

    public func enterSelectionMode() {
        guard !items.isEmpty else { return }
        isSelectionMode = true
    }

    public func exitSelectionMode() {
        isSelectionMode = false
        clearSelection()
    }

    public func toggleSelectionMode() {
        if isSelectionMode {
            exitSelectionMode()
        } else {
            enterSelectionMode()
        }
    }

    public func isSelected(_ id: UUID) -> Bool {
        isSelectionMode && selectedIDs.contains(id)
    }

    /// Handles clicking a tile: only toggles selection while `isSelectionMode == true`.
    /// In default one-by-one mode this is intentionally a no-op so clicks never accidentally multi-select.
    public func handleTileClick(id: UUID, shiftHeld: Bool) {
        guard isSelectionMode else { return }

        if shiftHeld,
           let anchorID = lastSelectedID,
           let anchorIdx = items.firstIndex(where: { $0.id == anchorID }),
           let targetIdx = items.firstIndex(where: { $0.id == id }) {
            let lower = min(anchorIdx, targetIdx)
            let upper = max(anchorIdx, targetIdx)
            for idx in lower...upper {
                selectedIDs.insert(items[idx].id)
            }
            lastSelectedID = id
            return
        }

        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            if lastSelectedID == id {
                lastSelectedID = selectedItems.first?.id
            }
        } else {
            selectedIDs.insert(id)
            lastSelectedID = id
        }
    }

    public func selectAll() {
        guard !items.isEmpty else { return }
        isSelectionMode = true
        selectedIDs = Set(items.map(\.id))
        lastSelectedID = items.last?.id
    }

    public func clearSelection() {
        guard !selectedIDs.isEmpty || lastSelectedID != nil else { return }
        selectedIDs.removeAll()
        lastSelectedID = nil
    }

    public func toggleSelectAll() {
        if isAllSelected {
            clearSelection()
        } else {
            selectAll()
        }
    }

    private func pruneSelectionToValidItems() {
        let validIDs = Set(items.map(\.id))
        let pruned = selectedIDs.intersection(validIDs)
        if pruned != selectedIDs {
            selectedIDs = pruned
        }
        if let last = lastSelectedID, !validIDs.contains(last) {
            lastSelectedID = nil
        }
        if items.isEmpty && isSelectionMode {
            isSelectionMode = false
        }
    }

    // MARK: - Lifecycle (Zero Idle Overhead)

    public func ensureLoaded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        items = store.load()
        reconcileExistingFiles()
    }

    public func applyLifecycleState(isModuleEnabled: Bool, isTabActive: Bool) {
        self.isModuleEnabled = isModuleEnabled
        self.isTabActive = isModuleEnabled && isTabActive

        if self.isTabActive {
            ensureLoaded()
            reconcileExistingFiles()
            primeThumbnailsForVisibleItems()
        } else {
            cancelAllThumbnailTasks()
            if !thumbnails.isEmpty {
                thumbnails.removeAll(keepingCapacity: false)
            }
            if !isModuleEnabled {
                thumbnailCache.removeAllObjects()
            }
            store.flush()
        }
    }

    public func flush() {
        store.flush()
    }

    // MARK: - Item Mutations (Strictly Non-Destructive to Disk)

    /// Adds or bumps valid local file/folder URLs to the front of the Shelf.
    /// Returns the number of accepted items.
    @discardableResult
    public func add(urls: [URL]) -> Int {
        ensureLoaded()
        let fm = FileManager.default
        var accepted = 0
        var updated = items

        // Process in reverse so the first dragged file ends up at index 0
        for rawURL in urls.reversed() where rawURL.isFileURL {
            let url = rawURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            let fileSize = FileByteFormatter.fileSize(at: url)
            let bookmark = try? url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )

            if let existingIndex = updated.firstIndex(where: { $0.path == url.path }) {
                var existing = updated.remove(at: existingIndex)
                existing.addedAt = Date()
                existing.cachedFileSize = fileSize
                existing.isDirectory = isDir.boolValue
                if let bookmark { existing.bookmarkData = bookmark }
                updated.insert(existing, at: 0)
            } else {
                let item = ShelfItem(
                    path: url.path,
                    bookmarkData: bookmark,
                    addedAt: Date(),
                    cachedFileSize: fileSize,
                    isDirectory: isDir.boolValue,
                    isPinned: false
                )
                updated.insert(item, at: 0)
            }
            accepted += 1
        }

        guard accepted > 0 else { return 0 }

        // Keep pinned items first, then most recently added; cap total count cleanly
        updated = sortAndTrim(updated)
        items = updated
        store.save(items)

        if isTabActive {
            primeThumbnailsForVisibleItems()
        }
        return accepted
    }

    public func remove(id: UUID) {
        remove(ids: [id])
    }

    /// Removes a batch of references from the Shelf (never deletes files on disk).
    public func remove(ids: Set<UUID>) {
        ensureLoaded()
        guard !ids.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        for id in ids {
            thumbnailTasks[id]?.cancel()
            thumbnailTasks[id] = nil
            inFlightThumbnails.remove(id)
            thumbnails.removeValue(forKey: id)
        }
        pruneSelectionToValidItems()
        store.save(items)
    }

    public func removeSelected() {
        guard !selectedIDs.isEmpty else { return }
        let count = selectedIDs.count
        remove(ids: selectedIDs)
        flashStatus(count == 1 ? "Removed 1 item" : "Removed \(count) items")
    }

    public func togglePin(id: UUID) {
        ensureLoaded()
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        items = sortAndTrim(items)
        store.save(items)
    }

    /// Removes all unpinned references from the Shelf (never deletes files on disk).
    public func clearUnpinned() {
        ensureLoaded()
        let kept = items.filter(\.isPinned)
        let keptIDs = Set(kept.map(\.id))
        for item in items where !keptIDs.contains(item.id) {
            thumbnailTasks[item.id]?.cancel()
            thumbnailTasks[item.id] = nil
            inFlightThumbnails.remove(item.id)
            thumbnails.removeValue(forKey: item.id)
        }
        items = kept
        pruneSelectionToValidItems()
        store.save(items)
    }

    /// Removes all references from the Shelf including pinned items (never deletes files on disk).
    public func clearAll() {
        ensureLoaded()
        cancelAllThumbnailTasks()
        thumbnails.removeAll()
        items.removeAll()
        exitSelectionMode()
        store.save(items)
    }

    /// Resolves bookmarks for moved/renamed files and removes references whose underlying files no longer exist.
    @discardableResult
    public func reconcileExistingFiles() -> Int {
        let fm = FileManager.default
        var changed = false
        var valid: [ShelfItem] = []
        valid.reserveCapacity(items.count)

        for var item in items {
            if fm.fileExists(atPath: item.path) {
                valid.append(item)
                continue
            }

            // Attempt bookmark resolution in case the file was renamed or moved in Finder
            if let data = item.bookmarkData {
                var isStale = false
                let resolvedURL: URL? = try? URL(
                    resolvingBookmarkData: data,
                    options: [.withoutUI, .withoutMounting],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                if let resolved = resolvedURL?.standardizedFileURL,
                   fm.fileExists(atPath: resolved.path) {
                    item.path = resolved.path
                    if isStale {
                        item.bookmarkData = try? resolved.bookmarkData(
                            options: .minimalBookmark,
                            includingResourceValuesForKeys: nil,
                            relativeTo: nil
                        )
                    }
                    valid.append(item)
                    changed = true
                    continue
                }
            }

            // Underlying file was deleted/trashed
            thumbnailTasks[item.id]?.cancel()
            thumbnailTasks[item.id] = nil
            thumbnails.removeValue(forKey: item.id)
            changed = true
        }

        let removedCount = items.count - valid.count
        if changed {
            items = sortAndTrim(valid)
            pruneSelectionToValidItems()
            store.save(items)
        }
        return removedCount
    }

    private func sortAndTrim(_ input: [ShelfItem]) -> [ShelfItem] {
        var seenPaths = Set<String>()
        var deduped: [ShelfItem] = []
        deduped.reserveCapacity(input.count)
        for item in input {
            if seenPaths.insert(item.path).inserted {
                deduped.append(item)
            }
        }
        let sorted = deduped.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.addedAt > rhs.addedAt
        }
        if sorted.count <= Self.maxItems {
            return sorted
        }
        return Array(sorted.prefix(Self.maxItems))
    }

    public func existingURL(for item: ShelfItem) -> URL? {
        FileManager.default.fileExists(atPath: item.path) ? item.url : nil
    }

    // MARK: - Quick Actions on Shelf Items

    public func copyFiles(urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(existing as [NSURL])
        flashStatus(existing.count == 1 ? "Copied file" : "Copied \(existing.count) files")
    }

    public func copyPaths(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
        flashStatus(urls.count == 1 ? "Copied path" : "Copied \(urls.count) paths")
    }

    public func revealInFinder(urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(existing)
    }

    public func quickLook(urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        proc.arguments = ["-p"] + existing.map(\.path)
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }

    public func airDrop(urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            flashStatus("AirDrop unavailable")
            return
        }
        service.perform(withItems: existing)
        flashStatus("Opened AirDrop")
    }

    public func zipItems(urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        let slice = WheelSliceItem(id: "shelf-zip", title: "ZIP", action: .createArchive(.zip))
        let options = FileConverterSettings.shared.currentOptions
        flashStatus("Zipping \(existing.count) \(existing.count == 1 ? "item" : "items")…")

        Task { [weak self] in
            let result = await FileConverterEngine.execute(
                urls: existing,
                slice: slice,
                mode: .convert,
                options: options
            )
            guard let self else { return }
            FileConverterSettings.shared.recordJob(result)
            if result.isSuccess, !result.outputURLs.isEmpty {
                self.add(urls: result.outputURLs)
                self.playConvertFeedback(success: true)
                if FileConverterSettings.shared.revealInFinderAfterConvert {
                    NSWorkspace.shared.activateFileViewerSelecting(result.outputURLs)
                }
                let zipName = result.outputURLs.first?.lastPathComponent ?? "Archive.zip"
                self.flashStatus("Zipped → \(zipName)")
            } else {
                self.playConvertFeedback(success: false)
                self.flashStatus(result.errorMessage ?? "ZIP failed")
            }
        }
    }

    // MARK: - Inline In-Notch File Converter (Native Sumbul Ember Glass)

    /// Opens Sumbul's native in-Notch Convert panel for the given local file(s).
    public func beginInlineConvert(
        urls: [URL],
        destinationOverride: ConverterOutputDestination? = nil
    ) {
        let existing = urls.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }

        convertTask?.cancel()
        convertTask = nil
        convertThumbTask?.cancel()
        convertThumbTask = nil

        exitSelectionMode()
        endExternalDropPreview()

        convertURLs = existing
        convertDestinationOverride = destinationOverride
        convertMode = .convert
        isConverting = false
        activeConvertTargetTitle = nil
        latestConvertResult = nil

        if let first = existing.first {
            convertPreviewThumbnail = NSWorkspace.shared.icon(forFile: first.path)
            loadConvertPreviewThumbnail(for: first)
        } else {
            convertPreviewThumbnail = nil
        }
    }

    /// Triggers an offline conversion from the in-Notch Convert panel UI.
    public func triggerInlineConvert(slice: WheelSliceItem) {
        guard !convertURLs.isEmpty, !isConverting else { return }
        convertTask?.cancel()
        convertTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.performInlineConvert(slice: slice)
        }
    }

    /// Performs the offline conversion synchronously via Swift concurrency and publishes the inline result.
    @discardableResult
    public func performInlineConvert(
        slice: WheelSliceItem,
        options: ConversionOptions? = nil
    ) async -> ConversionJobResult? {
        guard !convertURLs.isEmpty else { return nil }
        let sourceURLs = convertURLs
        let mode: WheelMode = (convertMode == .tools) ? .tools : .convert
        let resolvedOptions: ConversionOptions
        if let options {
            resolvedOptions = options
        } else if let overrideDest = convertDestinationOverride {
            resolvedOptions = ConversionOptions(
                destination: overrideDest,
                imageQuality: FileConverterSettings.shared.imageQuality
            )
        } else {
            resolvedOptions = FileConverterSettings.shared.currentOptions
        }

        isConverting = true
        activeConvertTargetTitle = slice.title
        latestConvertResult = nil

        let result = await FileConverterEngine.execute(
            urls: sourceURLs,
            slice: slice,
            mode: mode,
            options: resolvedOptions
        )

        guard !Task.isCancelled else {
            isConverting = false
            activeConvertTargetTitle = nil
            return nil
        }

        FileConverterSettings.shared.recordJob(result)
        isConverting = false
        activeConvertTargetTitle = nil
        latestConvertResult = result
        playConvertFeedback(success: result.isSuccess)

        if result.isSuccess,
           !result.outputURLs.isEmpty,
           FileConverterSettings.shared.revealInFinderAfterConvert {
            NSWorkspace.shared.activateFileViewerSelecting(result.outputURLs)
        }

        return result
    }

    /// Returns from the conversion result view back to the format grid for the same source file(s).
    public func resetInlineConvertResult() {
        latestConvertResult = nil
    }

    /// Parks the newly converted output file(s) straight onto the Shelf and exits the Convert panel.
    public func parkConvertedOutputsOnShelf() {
        guard let outputs = latestConvertResult?.outputURLs, !outputs.isEmpty else {
            dismissInlineConvert()
            return
        }
        let added = add(urls: outputs)
        dismissInlineConvert()
        if added > 0 {
            flashStatus(added == 1 ? "Parked converted file" : "Parked \(added) converted files")
        }
    }

    /// Closes the in-Notch Convert panel and frees transient preview memory.
    public func dismissInlineConvert() {
        convertTask?.cancel()
        convertTask = nil
        convertThumbTask?.cancel()
        convertThumbTask = nil
        convertURLs = []
        convertDestinationOverride = nil
        convertMode = .convert
        convertPreviewThumbnail = nil
        isConverting = false
        activeConvertTargetTitle = nil
        latestConvertResult = nil
    }

    private func loadConvertPreviewThumbnail(for url: URL) {
        if let cached = thumbnailCache.object(forKey: url.path as NSString) {
            convertPreviewThumbnail = cached
            return
        }
        let isImage = FileConverterEngine.categorize(url: url) == .image
        convertThumbTask = Task { [weak self] in
            let generated: NSImage?
            if isImage {
                generated = await Task.detached(priority: .userInitiated) {
                    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 80
                    ]
                    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
                    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }.value
            } else {
                let req = QLThumbnailGenerator.Request(
                    fileAt: url,
                    size: CGSize(width: 64, height: 64),
                    scale: 2.0,
                    representationTypes: .thumbnail
                )
                generated = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req))?.nsImage
            }
            guard let self, !Task.isCancelled, let image = generated else { return }
            self.convertPreviewThumbnail = image
        }
    }

    private func playConvertFeedback(success: Bool) {
        guard FileConverterSettings.shared.hapticsAndSoundEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(
            success ? .generic : .levelChange,
            performanceTime: .now
        )
        if success {
            if let sound = NSSound(named: NSSound.Name("Pop")) {
                sound.volume = 0.42
                sound.play()
            }
        } else {
            NSSound.beep()
        }
    }

    public func presentAddFilesPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Add Files to Sumbul Shelf"
        panel.prompt = "Add to Shelf"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let added = add(urls: panel.urls)
        if added > 0 {
            flashStatus("Parked \(added) \(added == 1 ? "item" : "items")")
        }
    }

    public func flashStatus(_ message: String) {
        statusWorkItem?.cancel()
        statusMessage = message
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.statusWorkItem = nil
                self?.statusMessage = nil
            }
        }
        statusWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    // MARK: - External Drop State Management

    public func beginExternalDragHint(itemCount: Int) {
        externalDragItemCount = max(1, itemCount)
        isExternalDragHintActive = true
        isReceivingExternalDrop = false
        activeDropTarget = nil
    }

    public func beginExternalDropPreview(itemCount: Int? = nil) {
        if let itemCount {
            externalDragItemCount = max(1, itemCount)
        }
        isExternalDragHintActive = false
        isReceivingExternalDrop = true
        if activeDropTarget == nil {
            activeDropTarget = .shelf
        }
    }

    public func endExternalDropPreview() {
        isExternalDragHintActive = false
        isReceivingExternalDrop = false
        activeDropTarget = nil
        externalDragItemCount = 0
    }

    // MARK: - Bounded Async Thumbnails

    public func thumbnail(for item: ShelfItem) -> NSImage {
        if let live = thumbnails[item.id] {
            return live
        }
        if let cached = thumbnailCache.object(forKey: item.path as NSString) {
            return cached
        }
        return NSWorkspace.shared.icon(forFile: item.path)
    }

    public func requestThumbnailIfNeeded(for item: ShelfItem) {
        guard isTabActive else { return }
        if thumbnails[item.id] != nil { return }
        if let cached = thumbnailCache.object(forKey: item.path as NSString) {
            thumbnails[item.id] = cached
            return
        }
        guard !inFlightThumbnails.contains(item.id) else { return }
        inFlightThumbnails.insert(item.id)

        let url = item.url
        let itemID = item.id
        let itemPath = item.path
        let isDir = item.isDirectory

        let task = Task { [weak self] in
            let generated: NSImage?
            if isDir {
                generated = NSWorkspace.shared.icon(forFile: itemPath)
            } else if FileConverterEngine.categorize(url: url) == .image {
                generated = await Task.detached(priority: .utility) {
                    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 128
                    ]
                    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
                    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }.value
            } else {
                let req = QLThumbnailGenerator.Request(
                    fileAt: url,
                    size: CGSize(width: 96, height: 96),
                    scale: 2.0,
                    representationTypes: .thumbnail
                )
                generated = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req))?.nsImage
            }

            guard let self else { return }
            self.inFlightThumbnails.remove(itemID)
            self.thumbnailTasks[itemID] = nil
            guard !Task.isCancelled, let image = generated else { return }

            let cost = Int(image.size.width * image.size.height * 4)
            self.thumbnailCache.setObject(image, forKey: itemPath as NSString, cost: max(1024, cost))
            if self.isTabActive {
                self.thumbnails[itemID] = image
            }
        }
        thumbnailTasks[itemID] = task
    }

    private func primeThumbnailsForVisibleItems() {
        for item in items.prefix(16) {
            requestThumbnailIfNeeded(for: item)
        }
    }

    private func cancelAllThumbnailTasks() {
        for (_, task) in thumbnailTasks {
            task.cancel()
        }
        thumbnailTasks.removeAll()
        inFlightThumbnails.removeAll()
    }
}
