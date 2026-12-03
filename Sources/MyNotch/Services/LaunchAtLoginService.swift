import AppKit
import Combine
import Foundation
import ServiceManagement

/// Normalized macOS Login Item registration state derived from `SMAppService.mainApp.status`.
public enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable

    public init(serviceStatus: SMAppService.Status) {
        switch serviceStatus {
        case .enabled:
            self = .enabled
        case .notRegistered:
            self = .disabled
        case .requiresApproval:
            self = .requiresApproval
        case .notFound:
            self = .unavailable
        @unknown default:
            self = .disabled
        }
    }
}

/// Injectable abstraction over `SMAppService.mainApp` so unit tests verify all states cleanly
/// without mutating the user's real macOS Login Items.
public protocol LaunchAtLoginControlling: Sendable {
    func currentStatus() -> LaunchAtLoginStatus
    func register() throws
    func unregister() throws
    func openSystemSettingsLoginItems()
}

public struct LiveSMAppServiceController: LaunchAtLoginControlling {
    public init() {}

    public func currentStatus() -> LaunchAtLoginStatus {
        LaunchAtLoginStatus(serviceStatus: SMAppService.mainApp.status)
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    public func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Manages Sumbul's "Open Sumbul at Login" setting via Apple's native `SMAppService.mainApp` API.
/// Zero idle timers: refreshes on demand when Settings opens or when returning from System Settings.
@MainActor
public final class LaunchAtLoginService: ObservableObject {
    public static let shared = LaunchAtLoginService()

    @Published public private(set) var status: LaunchAtLoginStatus = .disabled
    @Published public private(set) var lastErrorMessage: String? = nil

    private let controller: any LaunchAtLoginControlling
    private var activeObserver: NSObjectProtocol?

    public init(
        controller: any LaunchAtLoginControlling = LiveSMAppServiceController(),
        observeAppActivation: Bool = true
    ) {
        self.controller = controller
        self.status = controller.currentStatus()

        if observeAppActivation {
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
        }
    }

    deinit {
        if let observer = activeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public var isEnabled: Bool {
        status == .enabled
    }

    public var requiresApproval: Bool {
        status == .requiresApproval
    }

    public var statusDescription: String {
        if let error = lastErrorMessage {
            return error
        }
        switch status {
        case .enabled:
            return "Sumbul starts automatically in your notch when you sign in to macOS."
        case .disabled:
            return "Automatically launch Sumbul quietly in your notch when you sign in to macOS."
        case .requiresApproval:
            return "Approve Sumbul under System Settings → General → Login Items to finish setup."
        case .unavailable:
            return "Run Sumbul from Sumbul.app (or Applications) to register it as a macOS Login Item."
        }
    }

    public func refresh() {
        let updated = controller.currentStatus()
        if status != updated {
            status = updated
        }
        if updated == .enabled || updated == .disabled {
            lastErrorMessage = nil
        }
    }

    public func setEnabled(_ enabled: Bool) {
        lastErrorMessage = nil
        do {
            if enabled {
                try controller.register()
            } else {
                try controller.unregister()
            }
            status = controller.currentStatus()
        } catch {
            status = controller.currentStatus()
            if status == .requiresApproval {
                lastErrorMessage = nil
            } else if !Bundle.main.bundleURL.pathExtension.lowercased().hasSuffix("app") {
                lastErrorMessage = "Run Sumbul.app to enable Launch at Login."
            } else {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func toggle() {
        setEnabled(!isEnabled)
    }

    public func openSystemSettingsLoginItems() {
        controller.openSystemSettingsLoginItems()
    }
}
