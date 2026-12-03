import AppKit
import SwiftUI

public struct CalendarTabView: View {
    @ObservedObject var calService = CalendarService.shared
    @State private var newEventTitle: String = ""
    @State private var newEventTime: String = "10:00"

    // The month grid is the saffron card of Home carried over; the agenda stays open on the glass
    private let monthStyle = NotchCardStyle.saffron
    private let rowStyle = NotchCardStyle.graphite

    private let weekdaySymbols = CalendarService.orderedWeekdaySymbols()
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let halfWidth = max(130, (geo.size.width - 10) / 2.0)

            HStack(spacing: 10) {
                // LEFT 50%: Interactive Mini Month Grid on a solid card
                leftMonthCalendarColumn
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(width: halfWidth, height: geo.size.height)
                    .notchCard(monthStyle)

                // RIGHT 50%: Selected Date Agenda & Quick Event Input
                rightAgendaColumn
                    .frame(width: halfWidth, height: geo.size.height)
            }
        }
    }

    // MARK: - Left 50%: Interactive Month Grid

    private var leftMonthCalendarColumn: some View {
        let style = monthStyle

        return VStack(spacing: 4) {
            // Month Header + Navigation
            HStack(spacing: 4) {
                Text(calService.monthYearTitle)
                    .font(NotchFont.pixel(11, weight: 700))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        calService.jumpToToday()
                    }
                } label: {
                    Text("Today")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(style.onChip)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(style.chip))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        calService.stepMonth(by: -1)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(style.foreground)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous Month")

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        calService.stepMonth(by: 1)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(style.foreground)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next Month")
            }

            // Weekday Header Row
            LazyVGrid(columns: columns, spacing: 1) {
                ForEach(weekdaySymbols.enumerated(), id: \.offset) { _, sym in
                    Text(sym)
                        .font(NotchFont.pixel(9, weight: 700))
                        .foregroundStyle(style.foregroundMuted)
                        .frame(maxWidth: .infinity)
                }
            }

            // 6x7 Day Cells
            let days = calService.monthGridDays()
            LazyVGrid(columns: columns, spacing: 1.5) {
                ForEach(days) { cell in
                    let isSelected = Calendar.current.isDate(cell.date, inSameDayAs: calService.selectedDate)

                    Button {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                            calService.selectedDate = cell.date
                        }
                    } label: {
                        VStack(spacing: 1) {
                            Text("\(cell.dayNumber)")
                                .font(.system(size: 9, weight: (cell.isToday || isSelected) ? .semibold : .regular, design: .rounded))
                                .foregroundStyle(
                                    cell.isToday && isSelected ? style.chip :
                                    (cell.isCurrentMonth ? style.foreground : style.foregroundMuted.opacity(0.5))
                                )

                            Circle()
                                .fill(
                                    cell.hasEvents
                                        ? (cell.isToday && isSelected ? style.chip : (isSelected ? NotchTheme.Palette.keffiyehRed : style.foreground))
                                        : Color.clear
                                )
                                .frame(width: 3, height: 3)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 16)
                        .background {
                            if cell.isToday && isSelected {
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(style.foreground)
                            } else if isSelected {
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(style.chip)
                            } else if cell.isToday {
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .strokeBorder(style.foreground, lineWidth: 1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Right 50%: Agenda & Quick Event Input

    private var rightAgendaColumn: some View {
        let style = rowStyle
        let dayEvents = calService.selectedDateEvents

        return VStack(alignment: .leading, spacing: 6) {
            // Selected Date Header
            HStack(spacing: 5) {
                Text(calService.selectedDateHeading)
                    .font(NotchFont.pixel(11, weight: 700))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if !calService.calendarAccessGranted {
                    let isDenied = calService.authorizationStatus == .denied || calService.authorizationStatus == .restricted
                    Button {
                        if isDenied {
                            PermissionService.shared.openCalendarSettings()
                        } else {
                            Task {
                                _ = await calService.requestAccessIfNeeded()
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isDenied ? "gearshape" : "calendar.badge.plus")
                                .font(.system(size: 8, weight: .semibold))
                            Text(isDenied ? "Enable Sync" : "Sync Calendar")
                                .font(NotchFont.pixel(8, weight: 700))
                        }
                        .foregroundStyle(NotchCardStyle.saffron.foreground)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(NotchCardStyle.saffron.surface))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isDenied ? "Open Calendar Privacy Settings" : "Sync Apple Calendar")
                    .help(isDenied ? "Open System Settings → Privacy & Security → Calendars" : "Allow access to display Apple Calendar events")
                } else {
                    Text("\(dayEvents.count) event\(dayEvents.count == 1 ? "" : "s")")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(style.foregroundMuted)
                }
            }

            // Events List for Selected Day
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if dayEvents.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No events scheduled")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(style.foregroundMuted)
                            Text("Add a quick reminder below.")
                                .font(.system(size: 8.5))
                                .foregroundStyle(style.foregroundMuted.opacity(0.7))
                        }
                        .padding(.top, 10)
                    } else {
                        ForEach(dayEvents) { ev in
                            HStack(spacing: 6) {
                                if ev.isSystemEvent {
                                    Image(systemName: "calendar")
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(style.foregroundMuted)
                                } else {
                                    Button {
                                        calService.toggleEventCompletion(ev)
                                    } label: {
                                        Image(systemName: ev.isCompleted ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 10))
                                            .foregroundStyle(ev.isCompleted ? style.label : style.foregroundMuted)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(ev.isCompleted ? "Mark incomplete" : "Mark complete")
                                }

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(ev.title)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .strikethrough(ev.isCompleted, color: style.foregroundMuted)
                                        .foregroundStyle(ev.isCompleted ? style.foregroundMuted : style.foreground)
                                        .lineLimit(1)

                                    Text(ev.timeText)
                                        .font(.system(size: 8, weight: .regular, design: .monospaced))
                                        .foregroundStyle(style.foregroundMuted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                if !ev.isSystemEvent {
                                    Button {
                                        calService.deleteEvent(ev)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 7.5, weight: .semibold))
                                            .foregroundStyle(style.foregroundMuted)
                                            .frame(width: 14, height: 14)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Delete \(ev.title)")
                                }
                            }
                            .padding(.horizontal, 2)
                            .padding(.vertical, 6)
                            .overlay(alignment: .bottom) { NotchHairline() }
                        }
                    }
                }
                .padding(.bottom, 2)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: .infinity)

            // Quick Add Event Row
            HStack(spacing: 4) {
                TextField("Time", text: $newEventTime)
                    .textFieldStyle(.plain)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(style.foreground)
                    .frame(width: 34)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                    .notchCard(style, cornerRadius: 6, edge: 0)

                TextField("Add event…", text: $newEventTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 9.5))
                    .foregroundStyle(style.foreground)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .notchCard(style, cornerRadius: 6, edge: 0)
                    .onSubmit {
                        submitNewEvent()
                    }

                Button {
                    submitNewEvent()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(NotchCardStyle.saffron.foreground)
                        .frame(width: 22, height: 22)
                        .notchCard(NotchCardStyle.saffron, cornerRadius: 6, edge: 1.5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Event")
            }
        }
    }

    private func submitNewEvent() {
        let trimmed = newEventTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        calService.addEvent(title: trimmed, timeText: newEventTime)
        newEventTitle = ""
    }
}
