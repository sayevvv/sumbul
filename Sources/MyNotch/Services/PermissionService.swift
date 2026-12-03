import AppKit
import Combine
import EventKit
import Foundation

/// Centralizes macOS permission status, on-demand prompts, System Settings deep-links,
/// and first-launch onboarding completion state.
@MainActor
public final class PermissionService: ObservableObject {
    public static let shared = PermissionService()

    public static let onboardingCompletedKey = "MyNotch.hasCompletedOnboarding"

    @Published public private(set) var calendarStatus: EKAuthorizationStatus
    @Published public private(set) var hasCompletedOnboarding: Bool

    private let defaults: UserDefaults
    private let openSettingsURL: (String) -> Void
    private var pollTimer: Timer?
    private var pollingClients: Int = 0

    public init(
        defaults: UserDefaults = .standard,
        openSettingsURL: @escaping (String) -> Void = { urlString in
            guard let url = URL(string: urlString) else { return }
            NSWorkspace.shared.open(url)
        }
    ) {
        self.defaults = defaults
        self.openSettingsURL = openSettingsURL
        self.calendarStatus = EKEventStore.authorizationStatus(for: .event)
        self.hasCompletedOnboarding = defaults.bool(forKey: Self.onboardingCompletedKey)
    }

    public var isCalendarGranted: Bool {
        calendarStatus == .fullAccess
    }

    public var isCalendarDenied: Bool {
        calendarStatus == .denied || calendarStatus == .restricted
    }

    public var shouldShowOnboardingOnLaunch: Bool {
        !hasCompletedOnboarding
    }

    public func markOnboardingCompleted() {
        guard !hasCompletedOnboarding else { return }
        hasCompletedOnboarding = true
        defaults.set(true, forKey: Self.onboardingCompletedKey)
    }

    public func resetOnboarding() {
        hasCompletedOnboarding = false
        defaults.set(false, forKey: Self.onboardingCompletedKey)
    }

    /// Re-reads macOS Calendar authorization state.
    public func refresh() {
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        if calendarStatus != calStatus {
            calendarStatus = calStatus
        }
    }

    /// Reference-counted live polling used ONLY while Onboarding or Settings is open.
    /// Zero idle polling when both windows are closed.
    public func beginLiveMonitoring() {
        pollingClients += 1
        refresh()
        guard pollTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        timer.tolerance = 0.15
        pollTimer = timer
    }

    public func endLiveMonitoring() {
        pollingClients = max(0, pollingClients - 1)
        guard pollingClients == 0 else { return }
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - Requests & System Settings Links

    public func requestCalendarAccess() {
        Task {
            _ = await CalendarService.shared.requestAccessIfNeeded()
            refresh()
        }
    }

    public func openCalendarSettings() {
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
    }

    public func openAutomationSettings() {
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    private func openSystemSettings(_ urlString: String) {
        openSettingsURL(urlString)
    }
}
