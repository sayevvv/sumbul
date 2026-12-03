import AppKit
import Combine
import Foundation

public enum NotchDisplayMode: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case forceNotch = "Notch"
    case forcePill = "Pill"

    public var id: String { rawValue }
}

public enum NotchDisplayBehavior: String, CaseIterable, Identifiable, Sendable {
    case followCursor = "Follow Cursor"
    case builtInNotchOnly = "Built-in Only"

    public var id: String { rawValue }

    public var summaryDescription: String {
        switch self {
        case .followCursor:
            return "Moves Sumbul to whichever display your pointer is on (Pill on external monitors)."
        case .builtInNotchOnly:
            return "Pins Sumbul to your MacBook's built-in display and ignores external monitors."
        }
    }
}

public enum NotchActivationMode: String, CaseIterable, Identifiable, Sendable {
    case hover = "Hover"
    case click = "Click"

    public var id: String { rawValue }

    public var summaryDescription: String {
        switch self {
        case .hover:
            return "Hover over the notch to open the full dashboard immediately."
        case .click:
            return "Hover to peek left & right around the notch, then click to open Sumbul."
        }
    }
}

public enum NotchMaterialStyle: String, CaseIterable, Identifiable {
    case liquidClear = "Liquid Glass"
    case liquidRegular = "Adaptive Glass"
    case frosted = "Frosted"
    case smoked = "Smoked"
    case matteBlack = "Matte"

    public var id: String { rawValue }
}

@MainActor
public final class DeviceNotchManager: ObservableObject {
    public static let shared = DeviceNotchManager()

    @Published public private(set) var modelIdentifier: String = "Mac"
    @Published public private(set) var marketingModelName: String = "Mac"
    @Published public private(set) var chipName: String = "Apple Silicon"
    @Published public private(set) var screenName: String = "Built-in Display"
    @Published public private(set) var hardwareHasNotch: Bool = false
    @Published public private(set) var physicalNotchSize: CGSize = CGSize(width: 185, height: 32)
    @Published public private(set) var menuBarHeight: CGFloat = 24

    @Published public var displayMode: NotchDisplayMode = .auto {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: "MyNotch.displayMode")
            updateScreenMetrics()
        }
    }

    @Published public var materialStyle: NotchMaterialStyle = .liquidClear {
        didSet {
            UserDefaults.standard.set(materialStyle.rawValue, forKey: "MyNotch.materialStyle")
        }
    }

    @Published public var cornerRadius: CGFloat = 22 {
        didSet {
            UserDefaults.standard.set(Double(cornerRadius), forKey: "MyNotch.cornerRadius")
        }
    }

    /// Hover trigger distance below the physical notch (in points)
    @Published public var hoverTriggerBelowNotch: CGFloat = 12 {
        didSet {
            UserDefaults.standard.set(Double(hoverTriggerBelowNotch), forKey: "MyNotch.hoverTriggerBelowNotch")
        }
    }

    /// Whether hovering the notch opens the full dashboard immediately (`.hover`)
    /// or peeks left & right first and requires a click to expand (`.click`, classic Sumbul behavior).
    @Published public var activationMode: NotchActivationMode = .click {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(activationMode.rawValue, forKey: "MyNotch.activationMode")
        }
    }

    /// Hides the notch and companion while a fullscreen app or video is active on the target display.
    @Published public var hideInFullscreen: Bool = false {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(hideInFullscreen, forKey: "MyNotch.hideInFullscreen")
        }
    }

    /// Sets `NSWindow.sharingType = .none` across all Sumbul windows so screen shares and recordings stay clean.
    @Published public var hideFromScreenRecording: Bool = false {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(hideFromScreenRecording, forKey: "MyNotch.hideFromScreenRecording")
        }
    }

    /// Controls whether Sumbul follows the pointer across displays or stays locked to the built-in notch display.
    @Published public var displayBehavior: NotchDisplayBehavior = .followCursor {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(displayBehavior.rawValue, forKey: "MyNotch.displayBehavior")
            updateScreenMetrics()
        }
    }

    public var windowSharingType: NSWindow.SharingType {
        hideFromScreenRecording ? .none : .readOnly
    }

    public var notchPanelCollectionBehavior: NSWindow.CollectionBehavior {
        if hideInFullscreen {
            return [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
        return [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    private var isInitializing: Bool = true

    /// Enabled primary tab rawValues configured by the user in Settings
    @Published public var enabledTabIDs: Set<String> = ["Home", "Shelf", "Music", "Calendar", "Notes", "Clips", "Timer", "Monitor", "Agents"] {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(Array(enabledTabIDs), forKey: "MyNotch.enabledTabIDs")
            NotchViewModel.shared.enforceValidSelectedTab()
            NotchViewModel.shared.notifyLifecycleStateChanged()
        }
    }

    public func isTabEnabled(_ tab: NotchTab) -> Bool {
        return enabledTabIDs.contains(tab.rawValue)
    }

    public func toggleTab(_ tab: NotchTab) {
        if enabledTabIDs.contains(tab.rawValue) {
            // Keep at least 1 primary tab enabled
            guard enabledTabIDs.count > 1 else { return }
            enabledTabIDs.remove(tab.rawValue)
        } else {
            enabledTabIDs.insert(tab.rawValue)
        }
    }

    /// Effective state: whether the app hides behind a physical notch
    public var actsAsPhysicalNotch: Bool {
        switch displayMode {
        case .auto:
            return hardwareHasNotch
        case .forceNotch:
            return true
        case .forcePill:
            return false
        }
    }

    /// Collapsed size when idle (tucked slightly inside physical notch footprint on notched Macs;
    /// on external non-notch displays, renders a sleek 28pt virtual notch flush with the top edge).
    public var collapsedSize: CGSize {
        if actsAsPhysicalNotch {
            return CGSize(
                width: max(120, physicalNotchSize.width - 10),
                height: max(22, physicalNotchSize.height - 4)
            )
        } else {
            return CGSize(width: 136, height: 28)
        }
    }

    /// Top padding that vertically centers the 24pt floating side pills (`Agent` and `Timer`)
    /// beside the physical notch (on notched MacBooks) or the 28pt virtual notch (on external displays).
    public var collapsedPillTopPadding: CGFloat {
        let referenceHeight = actsAsPhysicalNotch ? physicalNotchSize.height : collapsedSize.height
        return max(2, floor((referenceHeight - 24.0) / 2.0))
    }

    /// Horizontal expansion added to EACH side (left & right) of the physical notch when hovered in peek state.
    public var peekWingWidth: CGFloat {
        46
    }

    /// Compact horizontal size when hovered: expands left and right from the physical notch while staying flush with its height.
    public var peekSize: CGSize {
        if actsAsPhysicalNotch {
            return CGSize(
                width: physicalNotchSize.width + (peekWingWidth * 2.0),
                height: max(physicalNotchSize.height + 2, 34)
            )
        } else {
            return CGSize(
                width: collapsedSize.width + (peekWingWidth * 2.0),
                height: 34
            )
        }
    }

    /// Subtle pitch-black chin peeking just beneath the physical notch when an external file drag begins anywhere on screen.
    public var dragHintPeekSize: CGSize {
        if actsAsPhysicalNotch {
            return CGSize(
                width: max(physicalNotchSize.width + 20, 206),
                height: physicalNotchSize.height + 24
            )
        } else {
            return CGSize(
                width: 176,
                height: 32
            )
        }
    }

    /// Expanded horizontal pitch-black bar when hovering the Dynamic Island Music Pill (shows mini track info + Prev/Play-Pause/Next).
    public var musicPeekSize: CGSize {
        if actsAsPhysicalNotch {
            return CGSize(
                width: physicalNotchSize.width + (MusicNotchPillMetrics.peekWingWidth * 2.0),
                height: max(physicalNotchSize.height + 6, 38)
            )
        } else {
            return CGSize(
                width: MusicNotchPillMetrics.floatingPeekWidth,
                height: MusicNotchPillMetrics.floatingPeekHeight
            )
        }
    }

    /// Expanded size is fixed; the notch hosts enough features that only the large layout fits them
    public var expandedSize: CGSize {
        CGSize(width: 444, height: 230)
    }

    /// Tabs whose content is taller than the standard layout grow the notch instead of making the user scroll
    public func expandedHeight(for tab: NotchTab) -> CGFloat {
        switch tab {
        case .monitor: return expandedSize.height + 96
        case .agents: return expandedSize.height + 64
        default: return expandedSize.height
        }
    }

    private var screenObserver: NSObjectProtocol?

    private init() {
        if let savedMode = UserDefaults.standard.string(forKey: "MyNotch.displayMode"),
           let mode = NotchDisplayMode(rawValue: savedMode) {
            self.displayMode = mode
        }
        if let savedMaterial = UserDefaults.standard.string(forKey: "MyNotch.materialStyle"),
           let style = NotchMaterialStyle(rawValue: savedMaterial) {
            self.materialStyle = style
        }
        // The size option was removed; drop the value saved by earlier versions
        UserDefaults.standard.removeObject(forKey: "MyNotch.sizePreset")
        let savedRadius = UserDefaults.standard.double(forKey: "MyNotch.cornerRadius")
        if savedRadius >= 10 {
            self.cornerRadius = CGFloat(savedRadius)
        }
        let savedTrigger = UserDefaults.standard.double(forKey: "MyNotch.hoverTriggerBelowNotch")
        if savedTrigger > 0 {
            self.hoverTriggerBelowNotch = CGFloat(savedTrigger)
        }
        if let savedActivation = UserDefaults.standard.string(forKey: "MyNotch.activationMode"),
           let activation = NotchActivationMode(rawValue: savedActivation) {
            self.activationMode = activation
        }
        self.hideInFullscreen = UserDefaults.standard.bool(forKey: "MyNotch.hideInFullscreen")
        self.hideFromScreenRecording = UserDefaults.standard.bool(forKey: "MyNotch.hideFromScreenRecording")
        if let savedBehavior = UserDefaults.standard.string(forKey: "MyNotch.displayBehavior"),
           let behavior = NotchDisplayBehavior(rawValue: savedBehavior) {
            self.displayBehavior = behavior
        }
        if let savedTabs = UserDefaults.standard.stringArray(forKey: "MyNotch.enabledTabIDs"), !savedTabs.isEmpty {
            let validRawValues = Set(NotchTab.allCases.map(\.rawValue))
            var set = Set(savedTabs).intersection(validRawValues)
            if !UserDefaults.standard.bool(forKey: "MyNotch.didAddMonitorTabDefault") {
                set.insert("Monitor")
                UserDefaults.standard.set(true, forKey: "MyNotch.didAddMonitorTabDefault")
            }
            if !UserDefaults.standard.bool(forKey: "MyNotch.didAddAgentsTabDefault") {
                set.insert("Agents")
                // didSet does not save while initializing, so save the migrated list here
                UserDefaults.standard.set(Array(set), forKey: "MyNotch.enabledTabIDs")
                UserDefaults.standard.set(true, forKey: "MyNotch.didAddAgentsTabDefault")
            }
            if !UserDefaults.standard.bool(forKey: "MyNotch.didAddShelfTabDefault") {
                set.insert("Shelf")
                UserDefaults.standard.set(Array(set), forKey: "MyNotch.enabledTabIDs")
                UserDefaults.standard.set(true, forKey: "MyNotch.didAddShelfTabDefault")
            }
            if set.isEmpty {
                set = [NotchTab.home.rawValue]
            }
            self.enabledTabIDs = set
        } else {
            UserDefaults.standard.set(true, forKey: "MyNotch.didAddMonitorTabDefault")
            UserDefaults.standard.set(true, forKey: "MyNotch.didAddAgentsTabDefault")
            UserDefaults.standard.set(true, forKey: "MyNotch.didAddShelfTabDefault")
        }

        detectHardwareIdentity()
        updateScreenMetrics()
        isInitializing = false

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateScreenMetrics()
            }
        }
    }

    /// Returns the built-in display (preferring one with a physical notch, then `CGDisplayIsBuiltin`, then main screen).
    public func builtInScreen(from screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        if let notched = screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        if let builtIn = screens.first(where: { screen in
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(CGDirectDisplayID(num.uint32Value)) != 0
        }) {
            return builtIn
        }
        return NSScreen.main ?? screens.first
    }

    public func targetScreen() -> NSScreen? {
        if displayBehavior == .builtInNotchOnly {
            return builtInScreen()
        }
        let mouseLocation = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return mouseScreen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    /// Converts an AppKit screen frame (bottom-left global origin) into CoreGraphics coordinates (top-left primary origin).
    public nonisolated static func cgRect(forAppKitScreenFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: frame.minX,
            y: primaryScreenHeight - frame.maxY,
            width: frame.width,
            height: frame.height
        )
    }

    /// Pure fullscreen detector for a single CoreGraphics window entry against a target screen rect.
    public nonisolated static func isWindowBoundsFullscreen(
        _ windowBounds: CGRect,
        onScreenCGRect screenRect: CGRect,
        layer: Int,
        ownerPID: pid_t,
        selfPID: pid_t
    ) -> Bool {
        guard layer == 0, ownerPID != selfPID else { return false }
        let tolerance: CGFloat = 4.0
        return abs(windowBounds.minX - screenRect.minX) <= tolerance
            && abs(windowBounds.minY - screenRect.minY) <= tolerance
            && windowBounds.width >= screenRect.width - tolerance
            && windowBounds.height >= screenRect.height - tolerance
    }

    /// Zero-permission check for whether a fullscreen app or video covers `screen`.
    public func isFullscreenAppActive(on screen: NSScreen) -> Bool {
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? screen.frame.height
        let screenCG = Self.cgRect(forAppKitScreenFrame: screen.frame, primaryScreenHeight: primaryHeight)
        let selfPID = ProcessInfo.processInfo.processIdentifier

        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        for info in infoList {
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0.01 else { continue }
            let pid = pid_t((info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0)
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            if Self.isWindowBoundsFullscreen(bounds, onScreenCGRect: screenCG, layer: layer, ownerPID: pid, selfPID: selfPID) {
                return true
            }
        }
        return false
    }

    public func updateScreenMetrics(for specificScreen: NSScreen? = nil) {
        guard let screen = specificScreen ?? targetScreen() else { return }

        screenName = screen.localizedName
        let topInset = screen.safeAreaInsets.top

        if topInset > 0 {
            hardwareHasNotch = true
            if let leftArea = screen.auxiliaryTopLeftArea,
               let rightArea = screen.auxiliaryTopRightArea {
                let exactWidth = rightArea.minX - leftArea.maxX
                let width = exactWidth > 60 ? exactWidth : 185
                physicalNotchSize = CGSize(width: width, height: topInset)
            } else {
                physicalNotchSize = CGSize(width: 185, height: topInset)
            }
            menuBarHeight = topInset
        } else {
            hardwareHasNotch = false
            physicalNotchSize = CGSize(width: 185, height: 32)
            menuBarHeight = max(NSStatusBar.system.thickness, 24)
        }
    }

    private func detectHardwareIdentity() {
        let rawModel = Self.sysctlString(for: "hw.model") ?? "Mac"
        self.modelIdentifier = rawModel
        self.chipName = Self.sysctlString(for: "machdep.cpu.brand_string") ?? "Apple Silicon"
        self.marketingModelName = Self.resolveMarketingName(modelID: rawModel, chip: self.chipName)
    }

    private static func sysctlString(for key: String) -> String? {
        var size: Int = 0
        sysctlbyname(key, nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func resolveMarketingName(modelID: String, chip: String) -> String {
        if modelID.hasPrefix("MacBookPro") {
            return "MacBook Pro"
        } else if modelID.hasPrefix("MacBookAir") {
            return "MacBook Air"
        } else if modelID.hasPrefix("Mac") {
            if chip.contains("Pro") || chip.contains("Max") {
                return "MacBook Pro"
            }
            return "Mac"
        }
        return modelID
    }
}
