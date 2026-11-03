import Foundation

/// Persists notes as JSON in Application Support: debounced, atomic writes, with a one-time migration from UserDefaults
@MainActor
public final class NotesStore {
    public static let shared = NotesStore()

    private struct Envelope: Codable {
        var version: Int
        var notes: [NoteItem]
    }

    private static let currentVersion = 2
    private let legacyDefaultsKey = "MyNotch.savedNotes.v1"
    private let debounceInterval: TimeInterval = 0.5

    private var pendingNotes: [NoteItem]?
    private var saveWorkItem: DispatchWorkItem?

    private init() {}

    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Sumbul", isDirectory: true)
    }

    public var fileURL: URL {
        Self.supportDirectory.appendingPathComponent("notes.json")
    }

    /// Returns the stored notes, or nil when nothing usable exists yet
    public func load() -> [NoteItem]? {
        // A pending debounced write must reach disk before we read it back
        flush()

        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let data = try Data(contentsOf: fileURL)
                return try makeDecoder().decode(Envelope.self, from: data).notes
            } catch {
                quarantineUnreadableFile()
                return nil
            }
        }
        return migrateFromUserDefaults()
    }

    /// Schedules a write; rapid calls (typing) collapse into one
    public func save(_ notes: [NoteItem]) {
        pendingNotes = notes
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.flush()
            }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    /// Writes any pending change immediately
    public func flush() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        guard let notes = pendingNotes else { return }
        pendingNotes = nil
        if !write(notes) {
            // Keep it so the next flush retries instead of dropping the edit
            pendingNotes = notes
        }
    }

    private func write(_ notes: [NoteItem]) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(Envelope(version: Self.currentVersion, notes: notes))
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The old format lives in UserDefaults; the key is removed only after the file is safely written
    private func migrateFromUserDefaults() -> [NoteItem]? {
        guard let data = UserDefaults.standard.data(forKey: legacyDefaultsKey),
              let notes = try? JSONDecoder().decode([NoteItem].self, from: data) else {
            return nil
        }
        if write(notes) {
            UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
        }
        return notes
    }

    /// Never overwrite a file we cannot read: move it aside so the user's data can still be recovered
    private func quarantineUnreadableFile() {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let target = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent("notes.corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: fileURL, to: target)
    }
}
