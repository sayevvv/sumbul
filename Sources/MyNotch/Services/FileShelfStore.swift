import Foundation

/// A single file or folder reference parked on Sumbul's temporary File Shelf.
/// Removing an item from the shelf only drops this reference; the original file on disk is never modified or deleted.
public struct ShelfItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var path: String
    public var bookmarkData: Data?
    public var addedAt: Date
    public var cachedFileSize: Int64
    public var isDirectory: Bool
    public var isPinned: Bool

    public var url: URL {
        URL(fileURLWithPath: path)
    }

    public var fileName: String {
        url.lastPathComponent
    }

    public var fileExtension: String {
        if isDirectory { return "DIR" }
        let ext = url.pathExtension.uppercased()
        return ext.isEmpty ? "FILE" : ext
    }

    public var formattedSize: String {
        if isDirectory && cachedFileSize <= 0 {
            return "Folder"
        }
        return FileByteFormatter.string(fromByteCount: cachedFileSize)
    }

    public init(
        id: UUID = UUID(),
        path: String,
        bookmarkData: Data? = nil,
        addedAt: Date = Date(),
        cachedFileSize: Int64 = 0,
        isDirectory: Bool = false,
        isPinned: Bool = false
    ) {
        self.id = id
        self.path = path
        self.bookmarkData = bookmarkData
        self.addedAt = addedAt
        self.cachedFileSize = cachedFileSize
        self.isDirectory = isDirectory
        self.isPinned = isPinned
    }
}

/// Persists parked File Shelf references as JSON in Application Support with debounced atomic writes
/// and corrupt-file quarantine (matching `NotesStore` conventions).
@MainActor
public final class FileShelfStore {
    public static let shared = FileShelfStore()

    private struct Envelope: Codable {
        var version: Int
        var items: [ShelfItem]
    }

    private static let currentVersion = 1
    private let debounceInterval: TimeInterval = 0.35

    public let fileURL: URL

    private var pendingItems: [ShelfItem]?
    private var saveWorkItem: DispatchWorkItem?

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? NotesStore.supportDirectory.appendingPathComponent("shelf.json")
    }

    /// Loads persisted shelf items, flushing any pending debounced write first.
    public func load() -> [ShelfItem] {
        flush()
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(Envelope.self, from: data).items
        } catch {
            quarantineUnreadableFile()
            return []
        }
    }

    /// Schedules an atomic write; rapid bursts collapse into a single disk write.
    public func save(_ items: [ShelfItem]) {
        pendingItems = items
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.flush()
            }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    /// Flushes any pending write immediately (called on terminate / resign active).
    public func flush() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        guard let items = pendingItems else { return }
        pendingItems = nil
        if !write(items) {
            pendingItems = items
        }
    }

    private func write(_ items: [ShelfItem]) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(Envelope(version: Self.currentVersion, items: items))
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func quarantineUnreadableFile() {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let target = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent("shelf.corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: fileURL, to: target)
    }
}
