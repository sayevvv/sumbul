import AppKit
import Combine
import Foundation

public enum AppInstallLocationStatus: Equatable, Sendable {
    case installedInApplications
    case translocated
    case diskImageOrRemovableVolume
    case temporaryOrDownloadsFolder
    case customFolder

    public var needsMoveToApplications: Bool {
        switch self {
        case .translocated, .diskImageOrRemovableVolume, .temporaryOrDownloadsFolder:
            return true
        case .installedInApplications, .customFolder:
            return false
        }
    }

    public var headline: String {
        switch self {
        case .translocated:
            return "Move Sumbul to Applications"
        case .diskImageOrRemovableVolume:
            return "Running from Disk Image"
        case .temporaryOrDownloadsFolder:
            return "Running from a Temporary Folder"
        case .installedInApplications, .customFolder:
            return "Installed"
        }
    }

    public var summaryDescription: String {
        switch self {
        case .translocated:
            return "macOS launched Sumbul from a randomized App Translocation path. Move it to Applications so Login Items and permissions stay working."
        case .diskImageOrRemovableVolume:
            return "Sumbul is running directly from a mounted disk image. Move it to Applications before enabling Login Items or permissions."
        case .temporaryOrDownloadsFolder:
            return "Sumbul is running from Downloads, Desktop, or a temporary folder. Move it to Applications so permissions don't reset later."
        case .installedInApplications, .customFolder:
            return "Sumbul is installed in a permanent folder."
        }
    }
}

public enum AppLocationError: LocalizedError {
    case invalidBundle(String)
    case copyFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBundle(let detail): return detail
        case .copyFailed(let detail): return detail
        }
    }
}

/// Detects when Sumbul is launched from a DMG, ~/Downloads, ~/Desktop, or macOS App Translocation
/// and offers a one-click move into /Applications (or ~/Applications for non-admin accounts) with relaunch.
@MainActor
public final class AppLocationService: ObservableObject {
    public static let shared = AppLocationService()

    @Published public private(set) var status: AppInstallLocationStatus
    @Published public private(set) var isMoving: Bool = false
    @Published public private(set) var lastErrorMessage: String?

    private let bundleURL: URL
    private let homeDirectoryURL: URL
    private var hasPromptedThisSession: Bool = false

    public init(
        bundleURL: URL = Bundle.main.bundleURL,
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        isVolumeReadOnly: Bool? = nil
    ) {
        self.bundleURL = bundleURL
        self.homeDirectoryURL = homeDirectoryURL
        let readOnly = isVolumeReadOnly ?? Self.detectReadOnlyVolume(for: bundleURL)
        self.status = Self.classify(
            bundleURL: bundleURL,
            homeDirectoryURL: homeDirectoryURL,
            isVolumeReadOnly: readOnly
        )
    }

    public var needsMoveToApplications: Bool {
        status.needsMoveToApplications
    }

    public func refresh() {
        let readOnly = Self.detectReadOnlyVolume(for: bundleURL)
        status = Self.classify(
            bundleURL: bundleURL,
            homeDirectoryURL: homeDirectoryURL,
            isVolumeReadOnly: readOnly
        )
    }

    /// Pure classifier for app bundle install location.
    /// Does not flag local developer build folders (e.g. `~/DEV/...`) or XCTest hosts.
    public nonisolated static func classify(
        bundleURL: URL,
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        isVolumeReadOnly: Bool = false
    ) -> AppInstallLocationStatus {
        let rawPath = bundleURL.path
        let stdPath = bundleURL.standardizedFileURL.path
        let homePath = homeDirectoryURL.standardizedFileURL.path

        // Ignore non-.app executables (e.g. swift test / xctest / CLI)
        guard stdPath.lowercased().hasSuffix(".app") else {
            return .customFolder
        }

        // 1. macOS Gatekeeper App Translocation
        if rawPath.contains("/AppTranslocation/") || stdPath.contains("/AppTranslocation/") {
            return .translocated
        }

        // 2. Installed properly in /Applications or ~/Applications
        let userAppsPrefix = homePath.hasSuffix("/") ? "\(homePath)Applications/" : "\(homePath)/Applications/"
        if stdPath.hasPrefix("/Applications/") || stdPath.hasPrefix(userAppsPrefix) {
            return .installedInApplications
        }

        // 3. Mounted DMG or read-only volume
        if stdPath.hasPrefix("/Volumes/") || isVolumeReadOnly {
            return .diskImageOrRemovableVolume
        }

        // 4. Ephemeral user folders (Downloads, Desktop, Trash, /tmp, /var/folders)
        let normalizedHome = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        let ephemeralPrefixes = [
            "\(normalizedHome)/Downloads/",
            "\(normalizedHome)/Desktop/",
            "\(normalizedHome)/.Trash/",
            "/tmp/",
            "/private/tmp/",
            "/var/folders/",
            "/private/var/folders/"
        ]
        if ephemeralPrefixes.contains(where: { stdPath.hasPrefix($0) }) {
            return .temporaryOrDownloadsFolder
        }

        return .customFolder
    }

    /// Chooses `/Applications` if writable, otherwise falls back to `~/Applications`.
    public nonisolated static func preferredApplicationsDirectory(
        fileManager: FileManager = .default,
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if fileManager.isWritableFile(atPath: systemApps.path) {
            return systemApps
        }
        return homeDirectoryURL.appendingPathComponent("Applications", isDirectory: true)
    }

    /// Copies the app bundle into `applicationsDirectory` using `ditto` (preserving code signature & stapled ticket),
    /// replaces any previous copy safely via Trash, and moves non-read-only source copies (e.g. from Downloads) to Trash.
    public nonisolated static func installBundle(
        from sourceBundleURL: URL,
        into applicationsDirectory: URL,
        status: AppInstallLocationStatus,
        fileManager: FileManager = .default
    ) throws -> URL {
        let appName = sourceBundleURL.lastPathComponent
        guard appName.lowercased().hasSuffix(".app"),
              fileManager.fileExists(atPath: sourceBundleURL.path) else {
            throw AppLocationError.invalidBundle("Could not locate Sumbul.app bundle.")
        }

        if !fileManager.fileExists(atPath: applicationsDirectory.path) {
            try fileManager.createDirectory(at: applicationsDirectory, withIntermediateDirectories: true)
        }

        let destinationURL = applicationsDirectory.appendingPathComponent(appName, isDirectory: true)
        let stagingURL = applicationsDirectory.appendingPathComponent(".\(appName).staging-\(UUID().uuidString)", isDirectory: true)
        defer {
            if fileManager.fileExists(atPath: stagingURL.path) {
                try? fileManager.removeItem(at: stagingURL)
            }
        }

        // Preserve bundle signatures, symlinks, extended attributes, and stapled notarization ticket
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = [sourceBundleURL.path, stagingURL.path]
        let stderrPipe = Pipe()
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = stderrPipe
        try ditto.run()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        ditto.waitUntilExit()

        guard ditto.terminationStatus == 0 else {
            let detail = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppLocationError.copyFailed(
                detail?.isEmpty == false ? detail! : "Failed to copy Sumbul to \(applicationsDirectory.path)."
            )
        }

        if fileManager.fileExists(atPath: destinationURL.path) {
            do {
                try fileManager.trashItem(at: destinationURL, resultingItemURL: nil)
            } catch {
                try fileManager.removeItem(at: destinationURL)
            }
        }

        try fileManager.moveItem(at: stagingURL, to: destinationURL)

        // If launched from a writable ephemeral folder (Downloads/Desktop), clean up the old copy to Trash
        if status == .temporaryOrDownloadsFolder {
            try? fileManager.trashItem(at: sourceBundleURL, resultingItemURL: nil)
        }

        return destinationURL
    }

    /// Moves Sumbul into Applications and relaunches from the installed copy.
    public func moveToApplicationsAndRelaunch() {
        guard !isMoving else { return }
        isMoving = true
        lastErrorMessage = nil

        let sourceURL = self.bundleURL
        let currentStatus = self.status
        let homeURL = self.homeDirectoryURL

        Task.detached(priority: .userInitiated) {
            do {
                let targetDir = Self.preferredApplicationsDirectory(homeDirectoryURL: homeURL)
                let installedURL = try Self.installBundle(
                    from: sourceURL,
                    into: targetDir,
                    status: currentStatus
                )
                await MainActor.run {
                    let config = NSWorkspace.OpenConfiguration()
                    config.createsNewApplicationInstance = true
                    config.activates = true
                    NSWorkspace.shared.openApplication(at: installedURL, configuration: config) { _, error in
                        Task { @MainActor in
                            if let error {
                                self.isMoving = false
                                self.lastErrorMessage = "Moved to Applications, but relaunch failed: \(error.localizedDescription)"
                            } else {
                                NSApplication.shared.terminate(nil)
                            }
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    self.isMoving = false
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }
    }

    public func openApplicationsFolder() {
        let dir = Self.preferredApplicationsDirectory(homeDirectoryURL: homeDirectoryURL)
        NSWorkspace.shared.open(dir)
    }

    /// Shown once per launch for returning users who open a fresh DMG/Downloads copy after onboarding was already completed.
    public func promptIfNeededAfterOnboarding() {
        refresh()
        guard needsMoveToApplications, !hasPromptedThisSession else { return }
        hasPromptedThisSession = true

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = status.headline
        alert.informativeText = status.summaryDescription
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            moveToApplicationsAndRelaunch()
        }
    }

    private nonisolated static func detectReadOnlyVolume(for url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeIsEjectableKey])
        return values?.volumeIsReadOnly == true
    }
}
