import AppKit
import Combine
import Foundation

public struct ClipboardEntry: Identifiable, Codable, Equatable {
    public var id: UUID
    public var text: String
    public var timestamp: Date
    public var isPinned: Bool
    public var kind: String // "url", "code", "text"

    public init(
        id: UUID = UUID(),
        text: String,
        timestamp: Date = Date(),
        isPinned: Bool = false,
        kind: String = "text"
    ) {
        self.id = id
        self.text = text
        self.timestamp = timestamp
        self.isPinned = isPinned
        self.kind = kind
    }
}

@MainActor
public final class ClipboardService: ObservableObject {
    public static let shared = ClipboardService()

    @Published public var items: [ClipboardEntry] = [] {
        didSet {
            if !isUnloadingFromRAM {
                saveHistory()
            }
        }
    }
    @Published public var searchQuery: String = ""
    @Published public private(set) var lastCopiedID: UUID?

    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var monitorTimer: Timer?
    private let storageKey = "MyNotch.clipboardHistory.v1"
    private let maxItems = 25
    private let maxStringLength = 4096
    private var isModuleEnabled: Bool = true
    private var isTabActive: Bool = false
    private var isUnloadingFromRAM: Bool = false

    private init() {
        updateMonitorTimer()
    }

    private func unloadItemsFromRAM() {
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
            unloadItemsFromRAM()
            return
        }

        updateMonitorTimer()
        if isTabActive {
            if items.isEmpty {
                loadHistory()
                checkPasteboard(forceInitial: items.isEmpty)
            } else {
                checkPasteboard(forceInitial: false)
            }
        } else {
            unloadItemsFromRAM()
        }
    }

    private func updateMonitorTimer() {
        guard isModuleEnabled else {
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

    public var filteredItems: [ClipboardEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return items }
        return items.filter { $0.text.lowercased().contains(query) }
    }

    public func copyItem(_ entry: ClipboardEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        lastChangeCount = NSPasteboard.general.changeCount
        lastCopiedID = entry.id

        // Move to top (respecting pinned ordering)
        if let idx = items.firstIndex(where: { $0.id == entry.id }) {
            var updated = items.remove(at: idx)
            updated.timestamp = Date()
            items.insert(updated, at: 0)
            sortItems()
        }
    }

    public func togglePin(_ entry: ClipboardEntry) {
        guard let idx = items.firstIndex(where: { $0.id == entry.id }) else { return }
        items[idx].isPinned.toggle()
        sortItems()
    }

    public func deleteItem(_ entry: ClipboardEntry) {
        items.removeAll { $0.id == entry.id }
    }

    public func clearUnpinned() {
        items.removeAll { !$0.isPinned }
    }

    private func checkPasteboard(forceInitial: Bool) {
        guard isModuleEnabled else { return }
        let currentCount = NSPasteboard.general.changeCount
        guard forceInitial || currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        guard let rawText = NSPasteboard.general.string(forType: .string) else { return }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let storedText = rawText.count > maxStringLength ? String(rawText.prefix(maxStringLength)) : rawText

        if !isTabActive && items.isEmpty {
            loadHistory()
        }

        // If already exists, update timestamp and move to top
        if let existingIdx = items.firstIndex(where: { $0.text == storedText }) {
            var existing = items.remove(at: existingIdx)
            existing.timestamp = Date()
            items.insert(existing, at: 0)
            sortItems()
            if !isTabActive { unloadItemsFromRAM() }
            return
        }

        let kind = Self.classifyKind(trimmed)
        let entry = ClipboardEntry(text: storedText, timestamp: Date(), isPinned: false, kind: kind)
        items.insert(entry, at: 0)
        if items.count > maxItems {
            if let lastUnpinned = items.lastIndex(where: { !$0.isPinned }) {
                items.remove(at: lastUnpinned)
            }
        }
        sortItems()
        if !isTabActive {
            unloadItemsFromRAM()
        }
    }

    private func sortItems() {
        items.sort { a, b in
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
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([ClipboardEntry].self, from: data) else {
            return
        }
        isUnloadingFromRAM = true
        self.items = decoded
        isUnloadingFromRAM = false
    }
}
