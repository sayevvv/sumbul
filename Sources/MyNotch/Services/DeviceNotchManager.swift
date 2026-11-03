import AppKit
import Combine
import Foundation

public enum NotchDisplayMode: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case forceNotch = "Notch"
    case forcePill = "Pill"

    public var id: String { rawValue }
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

    private var isInitializing: Bool = true

    /// Enabled primary tab rawValues configured by the user in Settings
    @Published public var enabledTabIDs: Set<String> = ["Home", "Music", "Calendar", "Notes", "Clips", "Timer", "Monitor"] {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(Array(enabledTabIDs), forKey: "MyNotch.enabledTabIDs")
            NotchViewModel.shared.enforceValidSelectedTab()
            NotchViewModel.shared.notifyLifecycleStateChanged()
        }
    }

    public func isTabEnabled(_ tab: NotchTab) -> Bool {
        if tab == .settings { return true }
        return enabledTabIDs.contains(tab.rawValue)
    }

    public func toggleTab(_ tab: NotchTab) {
        guard tab != .settings else { return }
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

    /// Collapsed size when idle (tucked slightly inside physical notch footprint so 0 pixels peek out)
    public var collapsedSize: CGSize {
        if actsAsPhysicalNotch {
            return CGSize(
                width: max(120, physicalNotchSize.width - 10),
                height: max(22, physicalNotchSize.height - 4)
            )
        } else {
            return CGSize(width: 136, height: 26)
        }
    }

    /// Expanded size is fixed; the notch hosts enough features that only the large layout fits them
    public var expandedSize: CGSize {
        CGSize(width: 444, height: 230)
    }

    /// Tabs whose content is taller than the standard layout grow the notch instead of making the user scroll
    public func expandedHeight(for tab: NotchTab) -> CGFloat {
        switch tab {
        case .settings: return max(expandedSize.height + 68, 278)
        case .monitor: return expandedSize.height + 96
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
        if let savedTabs = UserDefaults.standard.stringArray(forKey: "MyNotch.enabledTabIDs"), !savedTabs.isEmpty {
            var set = Set(savedTabs)
            if !UserDefaults.standard.bool(forKey: "MyNotch.didAddMonitorTabDefault") {
                set.insert("Monitor")
                UserDefaults.standard.set(true, forKey: "MyNotch.didAddMonitorTabDefault")
            }
            self.enabledTabIDs = set
        } else {
            UserDefaults.standard.set(true, forKey: "MyNotch.didAddMonitorTabDefault")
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

    public func targetScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return mouseScreen
        }
        return NSScreen.main ?? NSScreen.screens.first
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
