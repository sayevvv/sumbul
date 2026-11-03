import AppKit
import SwiftUI

public struct HomeTabView: View {
    // Read without observing: only the Companion column follows the pointer, so a mouse move
    // no longer redraws the music and date cards
    private let vm = NotchViewModel.shared
    @ObservedObject var device = DeviceNotchManager.shared
    @ObservedObject var music = MusicPlayerService.shared
    @ObservedObject var timerService = TimerStopwatchService.shared
    @ObservedObject var notesService = NotesService.shared
    private let calendarService = CalendarService.shared

    // Solid card colors of the Home dashboard: cream hosts the note, the rest are bold
    private let musicStyle = NotchCardStyle.red
    private let calendarStyle = NotchCardStyle.saffron
    private let timerStyle = NotchCardStyle.teal
    private let noteStyle = NotchCardStyle.cream

    public init() {}

    public var body: some View {
        HStack(spacing: 7) {
            // LEFT: Tall Vertical Companion Card (Click to attach/recall Companion to bottom-right of cursor)
            HomeCompanionColumn()
                .frame(width: 108)

            // RIGHT: Now Playing on top, today's date with Timer and Note beside it (Only renders enabled modules)
            VStack(spacing: 6) {
                if device.isTabEnabled(.music) {
                    nowPlayingQuickCard
                }
                if device.isTabEnabled(.calendar) || device.isTabEnabled(.timer) || device.isTabEnabled(.notes) {
                    bottomQuickRow
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Right Side Quick Cards

    private var nowPlayingQuickCard: some View {
        let style = musicStyle

        return HStack(spacing: 9) {
            ZStack {
                if let art = music.artworkImage {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(style.edge, lineWidth: 1)
                        )
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(style.edge)
                        .frame(width: 34, height: 34)
                    Image(systemName: music.isPlaying ? "waveform" : "music.note")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(style.foreground)
                }
            }
            .onTapGesture {
                vm.selectTab(.music)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(music.trackTitle)
                    .font(NotchFont.pixel(12, weight: 700))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)

                Text("\(music.trackArtist) · \(music.activeSourceLabel)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(style.foregroundMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                vm.selectTab(.music)
            }

            HStack(spacing: 6) {
                Button {
                    music.togglePlayPause()
                } label: {
                    Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(style.onChip)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(style.chip))
                }
                .buttonStyle(.plain)

                Button {
                    music.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(style.foreground)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .notchCard(style)
    }

    private var bottomQuickRow: some View {
        HStack(spacing: 6) {
            // 1. Date Quick Card: today's date only, events live in the Calendar tab so Home loads none of them
            if device.isTabEnabled(.calendar) {
                let style = calendarStyle

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(calendarService.todayWeekdayShort)
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(style.label)
                        Text(calendarService.todayMonthShort)
                            .font(NotchFont.pixel(9, weight: 500))
                            .foregroundStyle(style.foregroundMuted)
                    }

                    Spacer(minLength: 2)

                    Text(calendarService.todayDayNumberString)
                        .font(NotchFont.pixel(40, weight: 700))
                        .foregroundStyle(style.foreground)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(alignment: .bottomTrailing) { cornerIcon(.calendar, style: style) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .notchCard(style)
                .contentShape(Rectangle())
                .onTapGesture {
                    vm.selectTab(.calendar)
                }
            }

            // 2. Timer Quick Card
            if device.isTabEnabled(.timer) {
                let style = timerStyle

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Image(systemName: "timer")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(style.label)
                        Text("TIMER")
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(style.label)
                        Spacer(minLength: 2)
                        Button {
                            timerService.toggleTimer()
                        } label: {
                            Image(systemName: timerService.isTimerRunning ? "pause.fill" : "play.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(style.onChip)
                                .frame(width: 16, height: 16)
                                .background(Circle().fill(style.chip))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 2)

                    NotchPixelClock(text: TimerStopwatchService.formatShortTime(timerService.timerRemainingSeconds), size: 26)
                        .foregroundStyle(style.foreground)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(alignment: .bottomTrailing) { cornerIcon(.timer, style: style) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .notchCard(style)
                .contentShape(Rectangle())
                .onTapGesture {
                    vm.selectTab(.timer)
                }
            }

            // 3. Quick Note Card
            if device.isTabEnabled(.notes) {
                let style = noteStyle

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Image(systemName: "note.text")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(style.label)
                        Text("NOTE")
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(style.label)
                        Spacer()
                    }

                    Spacer(minLength: 2)

                    Text(notesService.selectedNote?.content.isEmpty == false ? (notesService.selectedNote?.content.replacingOccurrences(of: "\n", with: " ") ?? "") : "Tap to write…")
                        .font(.system(size: 8.5, weight: .regular))
                        .foregroundStyle(style.foreground)
                        .lineLimit(2)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(alignment: .bottomTrailing) { cornerIcon(.note, style: style) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .notchCard(style)
                .contentShape(Rectangle())
                .onTapGesture {
                    vm.selectTab(.notes)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Big pixel icon in a slightly darker shade of the card, pushed past the bottom-right corner so the card crops it
    private func cornerIcon(_ glyph: NotchPixelGlyph, style: NotchCardStyle) -> some View {
        NotchPixelIcon(glyph, cell: 6)
            .foregroundStyle(style.edge.opacity(0.8))
            .offset(x: 10, y: 10)
    }
}

// MARK: - Tall Vertical Companion Card (Follows Mouse Arrow / Attaches to Cursor on Click)

/// The only part of Home that watches the pointer, so it is its own view: the rest of Home stays still while the mouse moves
private struct HomeCompanionColumn: View {
    @ObservedObject var vm = NotchViewModel.shared

    // The Companion has no card; it stands on the glass and borrows the graphite pairing for its text.
    private let style = NotchCardStyle.graphite

    /// Normalized look vector (-1...1, -1...1) pointing from the Notch Companion toward the user's mouse arrow
    private var lookVector: CGPoint {
        guard let screen = DeviceNotchManager.shared.targetScreen() else { return .zero }
        let screenFrame = screen.frame
        let companionScreenX = screenFrame.midX - 115
        let companionScreenY = screenFrame.maxY - 120

        let dx = vm.mouseLocation.x - companionScreenX
        let dy = companionScreenY - vm.mouseLocation.y

        let normX = max(-1.0, min(1.0, dx / 260.0))
        let normY = max(-1.0, min(1.0, dy / 220.0))
        return CGPoint(x: normX, y: normY)
    }

    var body: some View {
        let vec = lookVector

        return VStack(spacing: 0) {
            Spacer(minLength: 2)

            if vm.isCompanionAttachedToCursor {
                // Dock placeholder when Companion is actively following at the bottom-right of the cursor
                VStack(spacing: 5) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                style.foregroundMuted,
                                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                            )
                            .frame(width: 50, height: 38)

                        Image(systemName: "cursorarrow.motionlines")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(style.foreground)
                    }

                    Text("On Cursor")
                        .font(NotchFont.pixel(11, weight: 600))
                        .foregroundStyle(style.foreground)
                }
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else {
                // Rigged pixel Companion tracking the mouse arrow
                PixelCompanionView(look: vec)
                    .frame(width: 96, height: 88)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            Spacer(minLength: 2)

            // Footer Action Hint
            HStack(spacing: 4) {
                Image(systemName: vm.isCompanionAttachedToCursor ? "arrow.uturn.backward" : "cursorarrow.click.2")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(style.foregroundMuted)
                Text(vm.isCompanionAttachedToCursor ? "Click to Recall" : "Click to Follow")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(style.foregroundMuted)
                    .lineLimit(1)
            }
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                vm.isCompanionAttachedToCursor.toggle()
            }
        }
        .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.78), value: vm.mouseLocation)
    }
}
