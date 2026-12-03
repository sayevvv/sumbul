import Combine
import EventKit
import Foundation

public struct NotchCalendarEvent: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var startDate: Date
    public var timeText: String
    public var isAllDay: Bool
    public var isCompleted: Bool
    public var isSystemEvent: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        startDate: Date,
        timeText: String = "09:00",
        isAllDay: Bool = false,
        isCompleted: Bool = false,
        isSystemEvent: Bool = false
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.timeText = timeText
        self.isAllDay = isAllDay
        self.isCompleted = isCompleted
        self.isSystemEvent = isSystemEvent
    }
}

public struct CalendarDayCell: Identifiable, Equatable {
    public let id: Int
    public let date: Date
    public let dayNumber: Int
    public let isCurrentMonth: Bool
    public let isToday: Bool
    public let hasEvents: Bool
}

@MainActor
public final class CalendarService: ObservableObject {
    public static let shared = CalendarService()

    @Published public var displayedMonth: Date = Date() {
        didSet { rebuildCachedMonthGrid() }
    }
    @Published public var selectedDate: Date = Date()
    @Published public private(set) var localEvents: [NotchCalendarEvent] = [] {
        didSet {
            rebuildCachedAllEvents()
            rebuildCachedMonthGrid()
        }
    }
    @Published public private(set) var systemEvents: [NotchCalendarEvent] = [] {
        didSet {
            rebuildCachedAllEvents()
            rebuildCachedMonthGrid()
        }
    }
    @Published public private(set) var calendarAccessGranted: Bool = false
    @Published public private(set) var authorizationStatus: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    @Published public private(set) var cachedMonthGrid: [CalendarDayCell] = []
    private var cachedAllEvents: [NotchCalendarEvent] = []

    private let eventStore = EKEventStore()
    private let calendar = Calendar.current
    private let storageURL: URL
    private var isModuleEnabled: Bool = true
    private var isCalendarTabActive: Bool = false
    private var isRequestingAccess: Bool = false

    /// Single-letter weekday headers rotated to match `calendar.firstWeekday` so column labels
    /// always align with `dateInterval(of: .weekOfMonth, for:)`.
    public static func orderedWeekdaySymbols(for calendar: Calendar = .current) -> [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        guard !symbols.isEmpty else { return ["S", "M", "T", "W", "T", "F", "S"] }
        let startIdx = max(0, min(symbols.count - 1, calendar.firstWeekday - 1))
        return Array(symbols[startIdx...] + symbols[..<startIdx])
    }

    // Shared static formatters to eliminate repeated ICU DateFormatter allocations
    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    private static let weekdayShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f
    }()

    private static let monthShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM"
        return f
    }()

    private static let shortHeadingFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, d MMM"
        return f
    }()

    private static let fullHeadingFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, d MMM"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let hourFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:00"
        return f
    }()

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent(".mynotch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("calendar_events.json")

        loadLocalEvents()
    }

    public func applyLifecycleState(isModuleEnabled: Bool, isCalendarTabActive: Bool) {
        self.isModuleEnabled = isModuleEnabled
        self.isCalendarTabActive = isCalendarTabActive

        // Only the Calendar tab shows events; Home shows just today's date, which needs none of this
        if !isModuleEnabled || !isCalendarTabActive {
            if !cachedMonthGrid.isEmpty { cachedMonthGrid.removeAll(keepingCapacity: false) }
            if !systemEvents.isEmpty { systemEvents.removeAll(keepingCapacity: false) }
            if !localEvents.isEmpty { localEvents.removeAll(keepingCapacity: false) }
            return
        }

        if localEvents.isEmpty {
            loadLocalEvents()
        }
        fetchSystemEventsIfAuthorized()
        rebuildCachedMonthGrid()
    }

    // MARK: - Month & Day Formatting

    public var monthYearTitle: String {
        Self.monthYearFormatter.string(from: displayedMonth)
    }

    public var todayWeekdayShort: String {
        Self.weekdayShortFormatter.string(from: Date()).uppercased()
    }

    public var todayMonthShort: String {
        Self.monthShortFormatter.string(from: Date()).uppercased()
    }

    public var todayDayNumberString: String {
        "\(calendar.component(.day, from: Date()))"
    }

    public var selectedDateHeading: String {
        if calendar.isDateInToday(selectedDate) {
            return "Today · \(Self.shortHeadingFormatter.string(from: selectedDate))"
        }
        return Self.fullHeadingFormatter.string(from: selectedDate)
    }

    public func stepMonth(by delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = next
            fetchSystemEventsIfAuthorized()
        }
    }

    public func jumpToToday() {
        let now = Date()
        displayedMonth = now
        selectedDate = now
        fetchSystemEventsIfAuthorized()
    }

    // MARK: - Events Query

    public var allEvents: [NotchCalendarEvent] {
        cachedAllEvents
    }

    private func rebuildCachedAllEvents() {
        cachedAllEvents = (systemEvents + localEvents).sorted { a, b in
            if calendar.isDate(a.startDate, inSameDayAs: b.startDate) {
                return a.timeText < b.timeText
            }
            return a.startDate < b.startDate
        }
    }

    public func events(for date: Date) -> [NotchCalendarEvent] {
        allEvents.filter { calendar.isDate($0.startDate, inSameDayAs: date) }
    }

    public var selectedDateEvents: [NotchCalendarEvent] {
        events(for: selectedDate)
    }

    public var todayOrNextEvent: NotchCalendarEvent? {
        let now = Date()
        let todayList = events(for: now).filter { !$0.isCompleted }
        if let firstToday = todayList.first {
            return firstToday
        }
        let startOfToday = calendar.startOfDay(for: now)
        return allEvents.first { $0.startDate >= startOfToday && !$0.isCompleted }
    }

    public func monthGridDays() -> [CalendarDayCell] {
        cachedMonthGrid
    }

    private func rebuildCachedMonthGrid() {
        guard isModuleEnabled && isCalendarTabActive else {
            if !cachedMonthGrid.isEmpty { cachedMonthGrid.removeAll(keepingCapacity: false) }
            return
        }
        guard let monthInterval = calendar.dateInterval(of: .month, for: displayedMonth),
              let firstWeek = calendar.dateInterval(of: .weekOfMonth, for: monthInterval.start) else {
            cachedMonthGrid = []
            return
        }

        let combined = systemEvents + localEvents
        var cells: [CalendarDayCell] = []
        cells.reserveCapacity(42)

        for offset in 0..<42 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstWeek.start) else { continue }
            let dayNum = calendar.component(.day, from: date)
            let isCurrentMonth = calendar.isDate(date, equalTo: displayedMonth, toGranularity: .month)
            let isToday = calendar.isDateInToday(date)
            let hasEv = combined.contains { calendar.isDate($0.startDate, inSameDayAs: date) }
            cells.append(
                CalendarDayCell(
                    id: offset,
                    date: date,
                    dayNumber: dayNum,
                    isCurrentMonth: isCurrentMonth,
                    isToday: isToday,
                    hasEvents: hasEv
                )
            )
        }
        cachedMonthGrid = cells
    }

    // MARK: - Local Event CRUD

    public func addEvent(title: String, timeText: String = "10:00", on date: Date? = nil) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targetDate = date ?? selectedDate
        let cleanTime = timeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "All Day" : timeText
        let newEvent = NotchCalendarEvent(
            title: trimmed,
            startDate: targetDate,
            timeText: cleanTime,
            isAllDay: cleanTime == "All Day",
            isCompleted: false,
            isSystemEvent: false
        )
        localEvents.append(newEvent)
        saveLocalEvents()
    }

    public func toggleEventCompletion(_ event: NotchCalendarEvent) {
        guard let idx = localEvents.firstIndex(where: { $0.id == event.id }) else { return }
        localEvents[idx].isCompleted.toggle()
        saveLocalEvents()
    }

    public func deleteEvent(_ event: NotchCalendarEvent) {
        localEvents.removeAll { $0.id == event.id }
        saveLocalEvents()
    }

    private func loadLocalEvents() {
        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode([NotchCalendarEvent].self, from: data) {
            self.localEvents = decoded
            return
        }

        let nextHour = calendar.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        self.localEvents = [
            NotchCalendarEvent(
                title: "Daily Focus Session",
                startDate: Date(),
                timeText: Self.hourFormatter.string(from: nextHour),
                isAllDay: false,
                isCompleted: false,
                isSystemEvent: false
            )
        ]
        saveLocalEvents()
    }

    private func saveLocalEvents() {
        if let data = try? JSONEncoder().encode(localEvents) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    // MARK: - Apple Calendar (EventKit) Integration

    /// Policy helper: passive tab open / month navigation must NEVER trigger an unexpected macOS permission dialog.
    public nonisolated static func shouldAutoPromptOnTabActivation(status: EKAuthorizationStatus) -> Bool {
        false
    }

    /// Explicitly requests macOS Calendar access (triggered ONLY by user tap in Calendar tab, Onboarding, or Settings).
    public func requestAccessIfNeeded() async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        authorizationStatus = status
        switch status {
        case .fullAccess:
            calendarAccessGranted = true
            if isModuleEnabled && isCalendarTabActive {
                fetchSystemEventsFromStore()
            }
            return true
        case .notDetermined:
            guard !isRequestingAccess else { return calendarAccessGranted }
            isRequestingAccess = true
            defer { isRequestingAccess = false }
            let granted = (try? await eventStore.requestFullAccessToEvents()) ?? false
            authorizationStatus = EKEventStore.authorizationStatus(for: .event)
            calendarAccessGranted = granted
            if granted && isModuleEnabled && isCalendarTabActive {
                fetchSystemEventsFromStore()
            }
            PermissionService.shared.refresh()
            return granted
        default:
            calendarAccessGranted = false
            return false
        }
    }

    /// Reads Apple Calendar events ONLY if the user has already granted full access; never auto-prompts.
    public func fetchSystemEventsIfAuthorized() {
        let status = EKEventStore.authorizationStatus(for: .event)
        if authorizationStatus != status {
            authorizationStatus = status
        }
        if status == .fullAccess {
            calendarAccessGranted = true
            fetchSystemEventsFromStore()
        } else {
            calendarAccessGranted = false
        }
    }

    private func fetchSystemEventsFromStore() {
        guard let start = calendar.date(byAdding: .day, value: -15, to: displayedMonth),
              let end = calendar.date(byAdding: .day, value: 45, to: displayedMonth) else {
            return
        }

        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let ekEvents = eventStore.events(matching: predicate)

        self.systemEvents = ekEvents.map { ek in
            NotchCalendarEvent(
                title: ek.title ?? "Untitled Event",
                startDate: ek.startDate,
                timeText: ek.isAllDay ? "All Day" : Self.timeFormatter.string(from: ek.startDate),
                isAllDay: ek.isAllDay,
                isCompleted: false,
                isSystemEvent: true
            )
        }
    }
}
