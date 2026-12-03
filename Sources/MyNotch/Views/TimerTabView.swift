import SwiftUI

public struct TimerTabView: View {
    @ObservedObject var timerService = TimerStopwatchService.shared

    // The display is the teal card of Home carried over; the mode switch and presets sit on the glass
    private let displayStyle = NotchCardStyle.teal
    private let controlStyle = NotchCardStyle.graphite

    public init() {}

    public var body: some View {
        let control = controlStyle

        VStack(spacing: 8) {
            // Top Sub-mode Bar + Presets
            HStack {
                HStack(spacing: 2) {
                    ForEach(TimeToolMode.allCases) { mode in
                        let selected = timerService.mode == mode
                        Button {
                            timerService.mode = mode
                        } label: {
                            Text(mode.rawValue)
                                .font(NotchFont.pixel(10, weight: selected ? 700 : 500))
                                .foregroundStyle(selected ? control.onChip : control.foregroundMuted)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(selected ? control.chip : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Capsule().fill(control.surface))

                Spacer()

                if timerService.mode == .timer {
                    HStack(spacing: 4) {
                        ForEach([("1m", 60.0), ("5m", 300.0), ("15m", 900.0), ("25m", 1500.0)], id: \.0) { label, secs in
                            let active = abs(timerService.timerTotalSeconds - secs) < 1
                            Button {
                                timerService.setTimerPreset(seconds: secs)
                            } label: {
                                Text(label)
                                    .font(NotchFont.pixel(10, weight: active ? 700 : 500))
                                    .foregroundStyle(active ? control.onChip : control.foregroundMuted)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(active ? control.chip : control.surface))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(spacing: 10) {
                Spacer(minLength: 0)

                if timerService.mode == .timer {
                    timerDisplay
                } else {
                    stopwatchDisplay
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .notchCard(displayStyle)
        }
    }

    // MARK: - Timer

    private var timerDisplay: some View {
        let style = displayStyle

        return VStack(spacing: 10) {
            HStack(spacing: 14) {
                NotchPixelClock(text: TimerStopwatchService.formatShortTime(timerService.timerRemainingSeconds), size: 40)
                    .equatable()
                    .foregroundStyle(style.foreground)

                Spacer()

                HStack(spacing: 5) {
                    ForEach([("-1m", -60.0), ("+1m", 60.0)], id: \.0) { label, delta in
                        cardChip(label) {
                            timerService.adjustTimer(by: delta)
                        }
                    }

                    cardChip(timerService.isTimerRunning ? "Pause" : "Start", primary: true) {
                        timerService.toggleTimer()
                    }

                    resetButton {
                        timerService.resetTimer()
                    }
                }
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(style.edge)
                        .frame(height: 3)

                    Capsule()
                        .fill(style.chip)
                        .frame(width: max(3, geo.size.width * timerService.timerProgress), height: 3)
                }
            }
            .frame(height: 4)
        }
    }

    // MARK: - Stopwatch

    private var stopwatchDisplay: some View {
        let style = displayStyle

        return HStack(spacing: 10) {
            NotchPixelClock(text: TimerStopwatchService.formatStopwatchTime(timerService.stopwatchElapsed), size: 32)
                .equatable()
                .foregroundStyle(style.foreground)

            Spacer()

            if let latestLap = timerService.laps.first {
                Text("Lap #\(latestLap.lapNumber)  \(TimerStopwatchService.formatStopwatchTime(latestLap.splitTime))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(style.foregroundMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            cardChip(timerService.isStopwatchRunning ? "Stop" : "Start", primary: true) {
                timerService.toggleStopwatch()
            }

            cardChip("Lap") {
                timerService.recordLap()
            }

            resetButton {
                timerService.resetStopwatch()
            }
        }
    }

    // MARK: - Pieces on the teal card

    /// Primary actions are cream chips with teal text; secondary ones are a darker teal with cream text
    private func cardChip(_ label: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        let style = displayStyle

        return Button(action: action) {
            Text(label)
                .font(NotchFont.pixel(primary ? 11 : 10, weight: 700))
                .foregroundStyle(primary ? style.onChip : style.foreground)
                .padding(.horizontal, primary ? 12 : 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(primary ? style.chip : style.edge))
        }
        .buttonStyle(.plain)
    }

    private func resetButton(action: @escaping () -> Void) -> some View {
        let style = displayStyle

        return Button(action: action) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 10.5))
                .foregroundStyle(style.foreground)
                .frame(width: 24, height: 24)
                .background(style.edge, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reset")
    }
}
