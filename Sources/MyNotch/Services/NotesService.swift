import AppKit
import Combine
import Foundation
import SwiftUI

public enum NoteColor: String, CaseIterable, Identifiable {
    case indigo
    case cyan
    case emerald
    case amber
    case rose

    public var id: String { rawValue }

    public var color: Color {
        switch self {
        case .indigo: return Color(red: 0.45, green: 0.50, blue: 1.0)
        case .cyan: return Color(red: 0.30, green: 0.80, blue: 0.95)
        case .emerald: return Color(red: 0.30, green: 0.85, blue: 0.60)
        case .amber: return Color(red: 1.0, green: 0.76, blue: 0.28)
        case .rose: return Color(red: 1.0, green: 0.42, blue: 0.55)
        }
    }

    public var title: String { rawValue.capitalized }
}

/// Where a note sits on screen while it is detached from the notch as a sticky window
public struct FloatingNoteState: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var isAlwaysOnTop: Bool

    public init(frame: CGRect, isAlwaysOnTop: Bool = true) {
        self.x = frame.origin.x
        self.y = frame.origin.y
        self.width = frame.size.width
        self.height = frame.size.height
        self.isAlwaysOnTop = isAlwaysOnTop
    }

    public var frame: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

public struct NoteItem: Identifiable, Codable, Equatable {
    public var id: UUID
    public var title: String
    public var content: String
    public var isPinned: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var colorTag: String
    public var floating: FloatingNoteState?

    public init(
        id: UUID = UUID(),
        title: String = "Quick Note",
        content: String = "",
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        colorTag: String = "cyan",
        floating: FloatingNoteState? = nil
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.colorTag = colorTag
        self.floating = floating
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, content, isPinned, createdAt, updatedAt, colorTag, floating
    }

    // Tolerant decoding: notes saved before `createdAt` / `floating` existed must still load
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let updated = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Quick Note"
        self.content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        self.isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.updatedAt = updated
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? updated
        self.colorTag = try container.decodeIfPresent(String.self, forKey: .colorTag) ?? "cyan"
        self.floating = try container.decodeIfPresent(FloatingNoteState.self, forKey: .floating)
    }

    public var noteColor: NoteColor {
        NoteColor(rawValue: colorTag) ?? .cyan
    }

    /// A note nobody has typed into yet; safe to drop when the user moves on
    var isUntouchedBlank: Bool {
        content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (title.hasPrefix("Note #") || title == "Quick Note")
            && !isPinned
            && floating == nil
    }
}

public struct DeletedNote {
    public let note: NoteItem
    public let index: Int
}

@MainActor
public final class NotesService: ObservableObject {
    public static let shared = NotesService()

    @Published public var notes: [NoteItem] = [] {
        didSet {
            if !isUnloadingFromRAM {
                NotesStore.shared.save(notes)
            }
        }
    }
    @Published public var selectedNoteID: UUID?
    /// The last deleted note, kept briefly so the delete can be undone
    @Published public private(set) var recentlyDeleted: DeletedNote?

    private var isUnloadingFromRAM: Bool = false
    private var undoExpiryWorkItem: DispatchWorkItem?
    private let undoWindow: TimeInterval = 5

    private init() {
        ensureLoaded()
    }

    public func applyLifecycleState(isModuleEnabled: Bool, isTabOrHomeActive: Bool) {
        if !isModuleEnabled || !isTabOrHomeActive {
            guard !notes.isEmpty else { return }
            // Sticky notes on screen are backed by this array, so it has to stay in RAM
            if isModuleEnabled && notes.contains(where: { $0.floating != nil }) { return }
            NotesStore.shared.flush()
            isUnloadingFromRAM = true
            notes.removeAll(keepingCapacity: false)
            isUnloadingFromRAM = false
        } else {
            ensureLoaded()
        }
    }

    public func ensureLoaded() {
        guard notes.isEmpty else { return }
        loadNotes()
        if notes.isEmpty {
            let welcome = NoteItem(
                title: "Welcome to Sumbul",
                content: "• Hover over the notch (or right below it) to open.\n• Click the Pin icon in the top-right to keep it open while typing.\n• Drag a note out of the sidebar to stick it on your screen.\n• All notes save automatically!",
                isPinned: true,
                colorTag: NoteColor.indigo.rawValue
            )
            notes = [welcome]
            selectedNoteID = welcome.id
        } else if selectedNoteID == nil || !notes.contains(where: { $0.id == selectedNoteID }) {
            selectedNoteID = sortedNotes.first?.id
        }
    }

    /// Pinned first, then newest first. Sorted on read so the stored array never reshuffles while typing.
    public var sortedNotes: [NoteItem] {
        notes.sorted { a, b in
            if a.isPinned != b.isPinned {
                return a.isPinned && !b.isPinned
            }
            return a.createdAt > b.createdAt
        }
    }

    public func filteredNotes(query: String) -> [NoteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sortedNotes }
        return sortedNotes.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.content.localizedCaseInsensitiveContains(trimmed)
        }
    }

    public var selectedNote: NoteItem? {
        guard let id = selectedNoteID else { return sortedNotes.first }
        return notes.first(where: { $0.id == id }) ?? sortedNotes.first
    }

    public func note(id: UUID) -> NoteItem? {
        notes.first(where: { $0.id == id })
    }

    public func selectNote(_ id: UUID) {
        let previous = selectedNoteID
        selectedNoteID = id
        if let previous, previous != id {
            discardIfUntouchedBlank(previous)
        }
    }

    public func createNote() {
        let colors = NoteColor.allCases
        let tag = colors[notes.count % colors.count]
        let newNote = NoteItem(
            title: "Note #\(notes.count + 1)",
            content: "",
            colorTag: tag.rawValue
        )
        let previous = selectedNoteID
        notes.insert(newNote, at: 0)
        selectedNoteID = newNote.id
        if let previous {
            discardIfUntouchedBlank(previous)
        }
    }

    public func updateNote(id: UUID, title: String? = nil, content: String? = nil) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        var changed = false
        if let title = title, title != notes[idx].title {
            notes[idx].title = title
            changed = true
        }
        if let content = content, content != notes[idx].content {
            // Decide before the content changes: is the title still one we derived ourselves?
            let followsContent = isAutoTitle(notes[idx].title, for: notes[idx].content)
            notes[idx].content = content
            changed = true
            if followsContent {
                notes[idx].title = Self.derivedTitle(from: content) ?? "Quick Note"
            }
        }
        if changed {
            notes[idx].updatedAt = Date()
        }
    }

    /// First non-empty line of the content, capped to fit the sidebar
    private static func derivedTitle(from content: String) -> String? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstLine = trimmed.components(separatedBy: .newlines).first else { return nil }
        let clean = String(firstLine.prefix(28)).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : clean
    }

    /// A title keeps following the first line until the user types their own
    private func isAutoTitle(_ title: String, for content: String) -> Bool {
        if title.isEmpty || title.hasPrefix("Note #") || title == "Quick Note" { return true }
        guard let derived = Self.derivedTitle(from: content) else { return false }
        if title == derived { return true }
        // Earlier versions froze the title after the first keystroke, leaving a single leftover letter
        return title.count == 1 && derived.hasPrefix(title)
    }

    public func togglePin(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isPinned.toggle()
    }

    public func setColor(id: UUID, _ color: NoteColor) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].colorTag != color.rawValue else { return }
        notes[idx].colorTag = color.rawValue
    }

    // MARK: - Floating (sticky) state

    public func detach(id: UUID, frame: CGRect) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].floating = FloatingNoteState(frame: frame, isAlwaysOnTop: notes[idx].floating?.isAlwaysOnTop ?? true)
    }

    public func dock(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].floating != nil else { return }
        notes[idx].floating = nil
    }

    public func setAlwaysOnTop(id: UUID, _ isOn: Bool) {
        guard let idx = notes.firstIndex(where: { $0.id == id }),
              notes[idx].floating?.isAlwaysOnTop != isOn else { return }
        notes[idx].floating?.isAlwaysOnTop = isOn
    }

    /// Moving or resizing a sticky window is not an edit, so `updatedAt` stays untouched
    public func updateFloatingFrame(id: UUID, _ frame: CGRect) {
        guard let idx = notes.firstIndex(where: { $0.id == id }),
              var state = notes[idx].floating,
              state.frame != frame else { return }
        state = FloatingNoteState(frame: frame, isAlwaysOnTop: state.isAlwaysOnTop)
        notes[idx].floating = state
    }

    // MARK: - Delete / undo

    public func deleteNote(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        let removed = notes.remove(at: idx)
        recentlyDeleted = DeletedNote(note: removed, index: idx)
        scheduleUndoExpiry()

        if selectedNoteID == id {
            selectedNoteID = sortedNotes.first?.id
        }
        if notes.isEmpty {
            createNote()
        }
    }

    public func undoDelete() {
        guard let deleted = recentlyDeleted else { return }
        let index = min(deleted.index, notes.count)
        notes.insert(deleted.note, at: index)
        selectedNoteID = deleted.note.id
        clearRecentlyDeleted()
    }

    public func copyNoteToClipboard(id: UUID) {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(note.content, forType: .string)
    }

    private func scheduleUndoExpiry() {
        undoExpiryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    self?.recentlyDeleted = nil
                }
            }
        }
        undoExpiryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + undoWindow, execute: work)
    }

    private func clearRecentlyDeleted() {
        undoExpiryWorkItem?.cancel()
        undoExpiryWorkItem = nil
        recentlyDeleted = nil
    }

    private func discardIfUntouchedBlank(_ id: UUID) {
        guard notes.count > 1,
              let idx = notes.firstIndex(where: { $0.id == id }),
              notes[idx].isUntouchedBlank else { return }
        notes.remove(at: idx)
    }

    private func loadNotes() {
        guard let loaded = NotesStore.shared.load() else { return }
        isUnloadingFromRAM = true
        self.notes = loaded
        isUnloadingFromRAM = false
    }
}
