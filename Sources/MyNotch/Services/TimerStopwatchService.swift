import AppKit
import Combine
import Foundation

public enum TimeToolMode: String, CaseIterable, Identifiable {
    case timer = "Timer"
    case stopwatch = "Stopwatch"

    public var id: String { rawValue }
}

public struct StopwatchLap: Identifiable, Equatable {
    public let id = UUID()
    public let lapNumber: Int
    public let splitTime: TimeInterval
    public let totalTime: TimeInterval
}

@MainActor
public final class TimerStopwatchService: ObservableObject {
    public static let shared = TimerStopwatchService()

    @Published public var mode: TimeToolMode = .timer

    // MARK: - Countdown Timer State
    @Published public private(set) var timerTotalSeconds: TimeInterval = 300 // default 5m
    @Published public private(set) var timerRemainingSeconds: TimeInterval = 300
    @Published public private(set) var isTimerRunning: Bool = false
    @Published public private(set) var didTimerJustFinish: Bool = false

    // MARK: - Stopwatch State
    @Published public private(set) var stopwatchElapsed: TimeInterval = 0
    @Published public private(set) var isStopwatchRunning: Bool = false
    @Published public private(set) var laps: [StopwatchLap] = []

    private var timerTargetEndDate: Date?
    private var stopwatchLastStartDate: Date?
    private var stopwatchAccumulated: TimeInterval = 0
    private var tickTimer: Timer?
    /// True only while the stopwatch centiseconds are on screen (notch open on the Timer tab)
    private var wantsFineTicks = false

    private init() {
        // No idle timer running at launch — tickTimer is started on-demand only when active
    }

    public func applyLifecycleState(isModuleEnabled: Bool, wantsFineTicks: Bool) {
        if !isModuleEnabled {
            isTimerRunning = false
            isStopwatchRunning = false
            timerTargetEndDate = nil
            stopwatchLastStartDate = nil
            laps.removeAll(keepingCapacity: false)
            updateTickTimerState()
        }

        if self.wantsFineTicks != wantsFineTicks {
            self.wantsFineTicks = wantsFineTicks
            updateTickTimerState()
        }
    }

    public var isAnyActive: Bool {
        isTimerRunning || isStopwatchRunning
    }

    public var compactBadgeText: String? {
        if isTimerRunning {
            return Self.formatShortTime(timerRemainingSeconds)
        } else if isStopwatchRunning {
            return Self.formatElapsedShortTime(stopwatchElapsed)
        }
        return nil
    }

    private func updateTickTimerState() {
        guard isAnyActive else {
            tickTimer?.invalidate()
            tickTimer = nil
            return
        }
        // 20Hz only while the stopwatch centiseconds are visible; every tick refreshes all views observing this
        // service (the notch root included), so the collapsed pill and other tabs get the 4Hz rate of the countdown
        let desiredInterval: TimeInterval = (isStopwatchRunning && wantsFineTicks) ? 0.05 : 0.25
        if let existing = tickTimer, abs(existing.timeInterval - desiredInterval) < 0.01 {
            return
        }
        tickTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: desiredInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onTick()
            }
        }
        timer.tolerance = desiredInterval * 0.2
        tickTimer = timer
    }

    // MARK: - Timer Controls

    public var timerProgress: Double {
        guard timerTotalSeconds > 0 else { return 0 }
        return max(0, min(1, 1.0 - (timerRemainingSeconds / timerTotalSeconds)))
    }

    public func setTimerPreset(seconds: TimeInterval) {
        isTimerRunning = false
        timerTargetEndDate = nil
        didTimerJustFinish = false
        timerTotalSeconds = max(5, seconds)
        timerRemainingSeconds = timerTotalSeconds
        updateTickTimerState()
    }

    public func adjustTimer(by deltaSeconds: TimeInterval) {
        let newRemaining = max(5, timerRemainingSeconds + deltaSeconds)
        timerRemainingSeconds = newRemaining
        if newRemaining > timerTotalSeconds {
            timerTotalSeconds = newRemaining
        }
        if isTimerRunning {
            timerTargetEndDate = Date().addingTimeInterval(newRemaining)
        }
    }

    public func toggleTimer() {
        didTimerJustFinish = false
        if isTimerRunning {
            if let end = timerTargetEndDate {
                timerRemainingSeconds = max(0, end.timeIntervalSinceNow)
            }
            timerTargetEndDate = nil
            isTimerRunning = false
        } else {
            if timerRemainingSeconds <= 0 {
                timerRemainingSeconds = timerTotalSeconds
            }
            timerTargetEndDate = Date().addingTimeInterval(timerRemainingSeconds)
            isTimerRunning = true
        }
        updateTickTimerState()
    }

    public func resetTimer() {
        isTimerRunning = false
        timerTargetEndDate = nil
        didTimerJustFinish = false
        timerRemainingSeconds = timerTotalSeconds
        updateTickTimerState()
    }

    // MARK: - Stopwatch Controls

    public func toggleStopwatch() {
        if isStopwatchRunning {
            if let start = stopwatchLastStartDate {
                stopwatchAccumulated += Date().timeIntervalSince(start)
            }
            stopwatchLastStartDate = nil
            stopwatchElapsed = stopwatchAccumulated
            isStopwatchRunning = false
        } else {
            stopwatchLastStartDate = Date()
            isStopwatchRunning = true
        }
        updateTickTimerState()
    }

    public func recordLap() {
        guard isStopwatchRunning || stopwatchElapsed > 0 else { return }
        let previousTotal = laps.first?.totalTime ?? 0
        let split = max(0, stopwatchElapsed - previousTotal)
        let lap = StopwatchLap(
            lapNumber: laps.count + 1,
            splitTime: split,
            totalTime: stopwatchElapsed
        )
        laps.insert(lap, at: 0)
        if laps.count > 30 {
            laps.removeLast()
        }
    }

    public func resetStopwatch() {
        isStopwatchRunning = false
        stopwatchLastStartDate = nil
        stopwatchAccumulated = 0
        stopwatchElapsed = 0
        laps.removeAll()
        updateTickTimerState()
    }

    public nonisolated static func shouldPlayCompletionSound(hapticsAndSoundEnabled: Bool) -> Bool {
        hapticsAndSoundEnabled
    }

    // MARK: - Tick

    private func onTick() {
        if isTimerRunning, let end = timerTargetEndDate {
            let remaining = end.timeIntervalSinceNow
            if remaining <= 0 {
                timerRemainingSeconds = 0
                isTimerRunning = false
                timerTargetEndDate = nil
                didTimerJustFinish = true
                if Self.shouldPlayCompletionSound(hapticsAndSoundEnabled: FileConverterSettings.shared.hapticsAndSoundEnabled) {
                    NSSound(named: NSSound.Name("Glass"))?.play()
                }
                updateTickTimerState()
            } else if abs(timerRemainingSeconds - remaining) >= 0.2 {
                timerRemainingSeconds = remaining
            }
        }

        if isStopwatchRunning, let start = stopwatchLastStartDate {
            stopwatchElapsed = stopwatchAccumulated + Date().timeIntervalSince(start)
        }
    }

    public static func formatShortTime(_ interval: TimeInterval) -> String {
        let total = Int(ceil(max(0, interval)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public static func formatElapsedShortTime(_ interval: TimeInterval) -> String {
        let total = Int(floor(max(0, interval)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public static func formatStopwatchTime(_ interval: TimeInterval) -> String {
        let clamped = max(0, interval)
        let totalSecs = Int(clamped)
        let mins = totalSecs / 60
        let secs = totalSecs % 60
        let centis = Int((clamped - Double(totalSecs)) * 100)
        return String(format: "%02d:%02d.%02d", mins, secs, centis)
    }
}
