import AppKit
import SwiftUI

public enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case appearance = "Appearance"
    case privacy = "Privacy"
    case permissions = "Permissions"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .general: return "square.grid.2x2"
        case .appearance: return "paintbrush"
        case .privacy: return "lock.shield"
        case .permissions: return "hand.raised"
        }
    }
}

/// Standalone Settings Island shown in its own floating window separate from the notch dock.
public struct SettingsIslandView: View {
    @ObservedObject var device = DeviceNotchManager.shared
    @ObservedObject var music = MusicPlayerService.shared
    @ObservedObject var permissions = PermissionService.shared
    @ObservedObject var vm = NotchViewModel.shared
    @ObservedObject var launchAtLogin = LaunchAtLoginService.shared
    @ObservedObject var appLocation = AppLocationService.shared
    @ObservedObject var converter = FileConverterSettings.shared
    @ObservedObject var clipboard = ClipboardService.shared
    @ObservedObject var agents = AgentMonitorService.shared
    @ObservedObject var navigation: SettingsNavigationModel

    @State private var clipboardClearFeedback: Bool = false
    @State private var sumbulCleanupMessage: String?

    private let onClose: () -> Void
    private let onOpenOnboarding: () -> Void
    private let useScrollContainer: Bool

    private let idleStyle = NotchCardStyle.graphite
    private let activeStyle = NotchCardStyle.cream
    private let accentStyle = NotchCardStyle.saffron
    private let grantedStyle = NotchCardStyle.teal
    private let tabGridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    public init(
        initialSection: SettingsSection = .general,
        useScrollContainer: Bool = true,
        navigationModel: SettingsNavigationModel? = nil,
        onClose: @escaping () -> Void = {},
        onOpenOnboarding: @escaping () -> Void = {}
    ) {
        if let navigationModel {
            _navigation = ObservedObject(wrappedValue: navigationModel)
        } else {
            _navigation = ObservedObject(wrappedValue: SettingsNavigationModel(selectedSection: initialSection))
        }
        self.useScrollContainer = useScrollContainer
        self.onClose = onClose
        self.onOpenOnboarding = onOpenOnboarding
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            sectionSwitcher
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 10)

            NotchHairline()
                .padding(.horizontal, 18)

            Group {
                if useScrollContainer {
                    ScrollView(.vertical, showsIndicators: false) {
                        sectionBodyContent
                    }
                } else {
                    sectionBodyContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()

            NotchHairline()
                .padding(.horizontal, 18)

            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchSurface(
            style: device.materialStyle,
            cornerRadius: 22,
            bottomCornersOnly: false
        )
        .environment(\.colorScheme, .dark)
        .onAppear {
            permissions.refresh()
            launchAtLogin.refresh()
            appLocation.refresh()
            clipboard.refreshStorageMetrics()
            agents.refreshSumbulDirectoryState()
        }
    }

    private var sectionBodyContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if appLocation.needsMoveToApplications {
                moveToApplicationsBanner
            }

            switch navigation.selectedSection {
            case .general:
                generalSection
            case .appearance:
                appearanceSection
            case .privacy:
                privacySection
            case .permissions:
                permissionsSection
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(accentStyle.surface)
                    .frame(width: 28, height: 28)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accentStyle.foreground)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("SUMBUL SETTINGS")
                    .font(NotchFont.pixel(13, weight: 700))
                    .foregroundStyle(NotchTheme.Palette.cream)
                    .tracking(0.5)

                Text("\(device.marketingModelName) · \(device.hardwareHasNotch ? "Notch \(Int(device.physicalNotchSize.width))×\(Int(device.physicalNotchSize.height))" : "Pill Mode")")
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.Palette.creamDim)
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(idleStyle.foreground)
                    .frame(width: 24, height: 24)
                    .background(idleStyle.surface, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Settings")
            .help("Close Settings (Esc)")
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
        }
    }

    // MARK: - Section Switcher

    private var sectionSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(Array(SettingsSection.allCases.enumerated()), id: \.element.id) { index, section in
                let isSelected = navigation.selectedSection == section

                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        navigation.selectedSection = section
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: section.icon)
                            .font(.system(size: 10, weight: .semibold))
                        Text(section.rawValue)
                            .font(NotchFont.pixel(11, weight: isSelected ? 700 : 500))
                    }
                    .foregroundStyle(isSelected ? activeStyle.foreground : NotchTheme.Palette.creamDim)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(activeStyle.surface)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(section.rawValue) settings")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help("\(section.rawValue) (⌘\(index + 1))")
            }
        }
        .padding(3)
        .background(Capsule().fill(idleStyle.surface))
    }

    // MARK: - 1. General & Modules

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Active Tabs Grid
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("ACTIVE TABS & MODULES")
                        .font(NotchFont.pixel(10, weight: 700))
                        .foregroundStyle(idleStyle.label)
                        .tracking(0.5)
                    Spacer()
                    Text("Disabled tabs stop timers & free RAM")
                        .font(.system(size: 10))
                        .foregroundStyle(idleStyle.foregroundMuted)
                }

                LazyVGrid(columns: tabGridColumns, spacing: 7) {
                    ForEach(NotchTab.primaryTabs) { tab in
                        let enabled = device.isTabEnabled(tab)
                        let style = enabled ? activeStyle : idleStyle
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                device.toggleTab(tab)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: enabled ? "checkmark.circle.fill" : tab.icon)
                                    .font(.system(size: 10, weight: .medium))
                                Text(tab.rawValue)
                                    .font(.system(size: 10.5, weight: enabled ? .semibold : .regular))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(enabled ? style.foreground : style.foregroundMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .notchCard(style, cornerRadius: 8, edge: 1.5)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Notch Activation Mode (Hover vs Click to Toggle)
            VStack(alignment: .leading, spacing: 6) {
                Text("NOTCH ACTIVATION")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open Notch Trigger")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(idleStyle.foreground)
                        Text(device.activationMode.summaryDescription)
                            .font(.system(size: 10))
                            .foregroundStyle(idleStyle.foregroundMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 3) {
                        ForEach(NotchActivationMode.allCases) { mode in
                            let selected = device.activationMode == mode
                            Button {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    device.activationMode = mode
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: mode == .hover ? "cursorarrow.motionlines" : "hand.tap")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(mode.rawValue)
                                        .font(NotchFont.pixel(10, weight: selected ? 700 : 500))
                                }
                                .foregroundStyle(selected ? activeStyle.foreground : idleStyle.foregroundMuted)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(
                                    Capsule()
                                        .fill(selected ? activeStyle.surface : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Notch Activation: \(mode.rawValue)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(3)
                    .background(Capsule().fill(Color.black.opacity(0.28)))
                }
                .padding(10)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }

            // Startup: Launch at Login (SMAppService)
            VStack(alignment: .leading, spacing: 6) {
                Text("STARTUP")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open Sumbul at Login")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(idleStyle.foreground)
                        Text(launchAtLogin.statusDescription)
                            .font(.system(size: 10))
                            .foregroundStyle(
                                launchAtLogin.requiresApproval
                                    ? NotchTheme.Palette.saffron
                                    : (launchAtLogin.lastErrorMessage != nil
                                        ? Color(red: 1.0, green: 0.72, blue: 0.72)
                                        : idleStyle.foregroundMuted)
                            )
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        if launchAtLogin.requiresApproval {
                            Button {
                                launchAtLogin.openSystemSettingsLoginItems()
                            } label: {
                                Text("Login Items")
                                    .font(NotchFont.pixel(9.5, weight: 700))
                                    .foregroundStyle(accentStyle.foreground)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .notchCard(accentStyle, cornerRadius: 8, edge: 1.5)
                            }
                            .buttonStyle(.plain)
                            .help("Open macOS System Settings → General → Login Items")
                        }

                        let enabled = launchAtLogin.isEnabled
                        let chipStyle = enabled ? activeStyle : idleStyle
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                launchAtLogin.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: enabled ? "checkmark.circle.fill" : "power")
                                    .font(.system(size: 9.5, weight: .medium))
                                Text(enabled ? "On" : "Off")
                                    .font(NotchFont.pixel(10, weight: 700))
                            }
                            .foregroundStyle(enabled ? chipStyle.foreground : chipStyle.foregroundMuted)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .notchCard(chipStyle, cornerRadius: 8, edge: 1.5)
                            .overlay {
                                if !enabled {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(NotchTheme.Palette.cream.opacity(0.18), lineWidth: 0.8)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(enabled ? "Disable Open Sumbul at Login" : "Enable Open Sumbul at Login")
                    }
                }
                .padding(10)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }

            // File Converter & Feedback Settings (exposes FileConverterSettings)
            VStack(alignment: .leading, spacing: 6) {
                Text("FILE CONVERTER & FEEDBACK")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                VStack(spacing: 10) {
                    // Output Folder
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Output Folder")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(idleStyle.foreground)
                            Text("Where converted files and archives are saved.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(idleStyle.foregroundMuted)
                        }

                        Spacer(minLength: 6)

                        HStack(spacing: 3) {
                            ForEach(ConverterOutputDestination.allCases) { dest in
                                let selected = converter.outputDestination == dest
                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                        converter.outputDestination = dest
                                    }
                                } label: {
                                    Text(dest.rawValue)
                                        .font(NotchFont.pixel(9.5, weight: selected ? 700 : 500))
                                        .foregroundStyle(selected ? activeStyle.foreground : idleStyle.foregroundMuted)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule().fill(selected ? activeStyle.surface : Color.clear)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.black.opacity(0.28)))
                    }

                    NotchHairline()

                    // Image Quality Slider
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Image Quality")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(idleStyle.foreground)
                            Text("Compression quality for JPG, HEIC, AVIF and WebP exports.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(idleStyle.foregroundMuted)
                        }

                        Spacer()

                        Text("\(Int(round(converter.imageQuality * 100)))%")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(idleStyle.foreground)
                            .frame(width: 40, alignment: .trailing)

                        Slider(value: $converter.imageQuality, in: 0.2...1.0, step: 0.05)
                            .frame(width: 120)
                            .tint(idleStyle.chip)
                    }

                    NotchHairline()

                    // Reveal in Finder after Convert
                    settingsToggleRow(
                        title: "Reveal in Finder After Convert",
                        subtitle: "Automatically highlights the converted output file in Finder.",
                        isOn: converter.revealInFinderAfterConvert,
                        onIcon: "checkmark.circle.fill",
                        offIcon: "folder",
                        action: { converter.revealInFinderAfterConvert.toggle() }
                    )

                    NotchHairline()

                    // Haptics & Sound (Shelf, Converter, and Timer completion)
                    settingsToggleRow(
                        title: "Haptics & Sound",
                        subtitle: "Applies to File Shelf, Converter feedback, and Timer completion chime.",
                        isOn: converter.hapticsAndSoundEnabled,
                        onIcon: "speaker.wave.2.fill",
                        offIcon: "speaker.slash",
                        action: { converter.hapticsAndSoundEnabled.toggle() }
                    )
                }
                .padding(10)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }

            // Companion Quick Controls
            VStack(alignment: .leading, spacing: 6) {
                Text("CURSOR COMPANION")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.isCompanionAttachedToCursor ? "Companion is following your cursor" : "Companion is resting in the notch")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(idleStyle.foreground)
                        Text("Walks along with your pointer across macOS.")
                            .font(.system(size: 10))
                            .foregroundStyle(idleStyle.foregroundMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            vm.isCompanionAttachedToCursor.toggle()
                        }
                    } label: {
                        Text(vm.isCompanionAttachedToCursor ? "Recall" : "Follow")
                            .font(NotchFont.pixel(10, weight: 700))
                            .foregroundStyle(vm.isCompanionAttachedToCursor ? accentStyle.foreground : activeStyle.foreground)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .notchCard(vm.isCompanionAttachedToCursor ? accentStyle : activeStyle, cornerRadius: 8, edge: 1.5)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }
        }
    }

    // MARK: - 2. Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Surface / Material Picker
            VStack(alignment: .leading, spacing: 7) {
                Text("SURFACE MATERIAL")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                HStack(spacing: 6) {
                    ForEach(NotchMaterialStyle.allCases) { style in
                        let selected = device.materialStyle == style
                        let chip = selected ? activeStyle : idleStyle
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                device.materialStyle = style
                            }
                        } label: {
                            Text(style.rawValue)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? chip.foreground : chip.foregroundMuted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .notchCard(chip, cornerRadius: 8, edge: 1.5)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Display Mode
            VStack(alignment: .leading, spacing: 7) {
                Text("DISPLAY MODE")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notch or Floating Pill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(idleStyle.foreground)
                        Text("Auto adapts to built-in notch displays and switches to Pill on external screens.")
                            .font(.system(size: 10))
                            .foregroundStyle(idleStyle.foregroundMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 3) {
                        ForEach(NotchDisplayMode.allCases) { mode in
                            let selected = device.displayMode == mode
                            Button {
                                device.displayMode = mode
                            } label: {
                                Text(mode.rawValue)
                                    .font(NotchFont.pixel(10, weight: selected ? 700 : 500))
                                    .foregroundStyle(selected ? activeStyle.foreground : idleStyle.foregroundMuted)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule()
                                            .fill(selected ? activeStyle.surface : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(Capsule().fill(Color.black.opacity(0.28)))
                }
                .padding(11)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }

            // Display Behavior & Visibility (Built-in Only vs Follow Cursor, Hide in Fullscreen, Hide from Screen Recording)
            VStack(alignment: .leading, spacing: 7) {
                Text("DISPLAY BEHAVIOR & VISIBILITY")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Multi-Monitor Behavior")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(idleStyle.foreground)
                            Text(device.displayBehavior.summaryDescription)
                                .font(.system(size: 10))
                                .foregroundStyle(idleStyle.foregroundMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 3) {
                            ForEach(NotchDisplayBehavior.allCases) { behavior in
                                let selected = device.displayBehavior == behavior
                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                        device.displayBehavior = behavior
                                    }
                                } label: {
                                    Text(behavior.rawValue)
                                        .font(NotchFont.pixel(9.5, weight: selected ? 700 : 500))
                                        .foregroundStyle(selected ? activeStyle.foreground : idleStyle.foregroundMuted)
                                        .padding(.horizontal, 8.5)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule()
                                                .fill(selected ? activeStyle.surface : Color.clear)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.black.opacity(0.28)))
                    }

                    NotchHairline()

                    settingsToggleRow(
                        title: "Hide in Fullscreen",
                        subtitle: "Automatically hides the notch and companion during fullscreen apps and videos.",
                        isOn: device.hideInFullscreen,
                        onIcon: "arrow.down.right.and.arrow.up.left",
                        offIcon: "rectangle.inset.filled",
                        action: { device.hideInFullscreen.toggle() }
                    )

                    NotchHairline()

                    settingsToggleRow(
                        title: "Hide from Screen Recording",
                        subtitle: "Excludes Sumbul windows from Zoom, Meet, OBS, and macOS screen capture.",
                        isOn: device.hideFromScreenRecording,
                        onIcon: "eye.slash.fill",
                        offIcon: "video",
                        action: { device.hideFromScreenRecording.toggle() }
                    )
                }
                .padding(11)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }

            // Sliders: Corner Radius & Hover Zone
            VStack(alignment: .leading, spacing: 7) {
                Text("GEOMETRY & TRIGGER")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Corner Radius")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(idleStyle.foreground)
                            Text("Applies to the expanded notch and floating sticky notes.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(idleStyle.foregroundMuted)
                        }

                        Spacer()

                        Text("\(Int(device.cornerRadius)) pt")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(idleStyle.foreground)
                            .frame(width: 40, alignment: .trailing)

                        Slider(value: $device.cornerRadius, in: 12...28, step: 2)
                            .frame(width: 120)
                            .tint(idleStyle.chip)
                    }

                    NotchHairline()

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Hover Trigger Below Notch")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(idleStyle.foreground)
                            Text(
                                device.activationMode == .click
                                    ? "How far below the notch your pointer triggers the hover peek before clicking."
                                    : "How far below the notch your pointer triggers Sumbul to open."
                            )
                                .font(.system(size: 9.5))
                                .foregroundStyle(idleStyle.foregroundMuted)
                        }

                        Spacer()

                        Text("\(Int(device.hoverTriggerBelowNotch)) pt")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(idleStyle.foreground)
                            .frame(width: 40, alignment: .trailing)

                        Slider(value: $device.hoverTriggerBelowNotch, in: 4...26, step: 2)
                            .frame(width: 120)
                            .tint(idleStyle.chip)
                    }
                }
                .padding(11)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }
        }
    }

    // MARK: - 3. Privacy & Storage

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Clipboard History & App Exclusions
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("CLIPBOARD PRIVACY & STORAGE")
                        .font(NotchFont.pixel(10, weight: 700))
                        .foregroundStyle(idleStyle.label)
                        .tracking(0.5)
                    Spacer()
                    let imgSummary = clipboard.storedImageCount > 0
                        ? " · \(clipboard.storedImageCount) img (\(FileByteFormatter.string(fromByteCount: clipboard.storedImageBytes)))"
                        : ""
                    Text("\(clipboard.storedEntryCount) clips\(imgSummary)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(idleStyle.foregroundMuted)
                }

                VStack(spacing: 10) {
                    settingsToggleRow(
                        title: "Pause Clipboard Monitoring",
                        subtitle: clipboard.isMonitoringPaused
                            ? "Paused — nothing you copy is recorded until you resume."
                            : "Recording text and images while Clips is enabled.",
                        isOn: clipboard.isMonitoringPaused,
                        onLabel: "Paused",
                        offLabel: "Active",
                        onIcon: "pause.circle.fill",
                        offIcon: "doc.on.clipboard",
                        useAccentWhenOn: true,
                        action: { clipboard.isMonitoringPaused.toggle() }
                    )

                    NotchHairline()

                    settingsToggleRow(
                        title: "Exclude Password Managers",
                        subtitle: "Skips copies from 1Password, Bitwarden, KeePassXC, Apple Passwords & Keychain.",
                        isOn: clipboard.excludePasswordApps,
                        onIcon: "lock.shield.fill",
                        offIcon: "lock.open",
                        action: { clipboard.excludePasswordApps.toggle() }
                    )

                    NotchHairline()

                    settingsToggleRow(
                        title: "Exclude Terminal Apps",
                        subtitle: "Skips copies from Terminal, iTerm2, Warp, Ghostty, Kitty, Alacritty & WezTerm.",
                        isOn: clipboard.excludeTerminalApps,
                        onIcon: "terminal.fill",
                        offIcon: "terminal",
                        action: { clipboard.excludeTerminalApps.toggle() }
                    )

                    NotchHairline()

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Clear Clipboard History")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(idleStyle.foreground)
                            Text("Deletes all saved clips (including pinned items) and removes cached screenshots from disk.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(idleStyle.foregroundMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Button {
                            clipboard.clearAllHistory()
                            clipboardClearFeedback = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                clipboardClearFeedback = false
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: clipboardClearFeedback ? "checkmark.circle.fill" : "trash")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(clipboardClearFeedback ? "Cleared" : "Clear All")
                                    .font(NotchFont.pixel(10, weight: 700))
                            }
                            .foregroundStyle(clipboardClearFeedback ? grantedStyle.foreground : NotchCardStyle.red.foreground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .notchCard(clipboardClearFeedback ? grantedStyle : NotchCardStyle.red, cornerRadius: 8, edge: 1.5)
                        }
                        .buttonStyle(.plain)
                        .disabled(clipboard.storedEntryCount == 0 && clipboard.storedImageBytes == 0 && !clipboardClearFeedback)
                        .opacity((clipboard.storedEntryCount == 0 && clipboard.storedImageBytes == 0 && !clipboardClearFeedback) ? 0.55 : 1.0)
                    }
                }
                .padding(10)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }

            // AI Agent Process Scanning & ~/.sumbul Storage
            VStack(alignment: .leading, spacing: 6) {
                Text("AI AGENTS & LOCAL HOOKS")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                VStack(spacing: 10) {
                    settingsToggleRow(
                        title: "Agent Process Scanning",
                        subtitle: "Scans local AI coding agents (Claude, Codex, Gemini, Cursor) and installs ~/.sumbul/bin/sumbul-agent.",
                        isOn: agents.isScanningEnabled,
                        onIcon: "sparkles",
                        offIcon: "eye.slash",
                        action: { agents.isScanningEnabled.toggle() }
                    )

                    NotchHairline()

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Local Hook Folder (~/.sumbul)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(idleStyle.foreground)
                                Text(agents.sumbulDirectoryExists ? "Present" : "Clean")
                                    .font(NotchFont.pixel(8.5, weight: 700))
                                    .foregroundStyle(agents.sumbulDirectoryExists ? accentStyle.foreground : grantedStyle.foreground)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(agents.sumbulDirectoryExists ? accentStyle.surface : grantedStyle.surface))
                            }
                            Text(sumbulCleanupMessage ?? "Removes ~/.sumbul (hook helper & status files) and pauses Agent scanning until re-enabled.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(idleStyle.foregroundMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Button {
                            do {
                                let removed = try agents.removeSumbulDirectory()
                                sumbulCleanupMessage = removed
                                    ? "Removed ~/.sumbul and paused Agent scanning."
                                    : "~/.sumbul is already removed."
                            } catch {
                                sumbulCleanupMessage = "Could not remove ~/.sumbul: \(error.localizedDescription)"
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Remove ~/.sumbul")
                                    .font(NotchFont.pixel(9.5, weight: 700))
                            }
                            .foregroundStyle(NotchCardStyle.red.foreground)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .notchCard(NotchCardStyle.red, cornerRadius: 8, edge: 1.5)
                        }
                        .buttonStyle(.plain)
                        .disabled(!agents.sumbulDirectoryExists)
                        .opacity(agents.sumbulDirectoryExists ? 1.0 : 0.55)
                    }
                }
                .padding(10)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }

            // Online Synced Lyrics (Opt-In)
            VStack(alignment: .leading, spacing: 6) {
                Text("MUSIC NETWORK PRIVACY")
                    .font(NotchFont.pixel(10, weight: 700))
                    .foregroundStyle(idleStyle.label)
                    .tracking(0.5)

                settingsToggleRow(
                    title: "Online Synced Lyrics",
                    subtitle: "Off by default. Sends external streaming track title & artist to NetEase, LRCLIB and LRC.cx — never local audio files.",
                    isOn: music.onlineLyricsEnabled,
                    onIcon: "checkmark.circle.fill",
                    offIcon: "text.quote",
                    action: { music.onlineLyricsEnabled.toggle() }
                )
                .padding(10)
                .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
            }
        }
    }

    private func settingsToggleRow(
        title: String,
        subtitle: String,
        isOn: Bool,
        onLabel: String = "On",
        offLabel: String = "Off",
        onIcon: String,
        offIcon: String,
        useAccentWhenOn: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let chipStyle = isOn ? (useAccentWhenOn ? accentStyle : activeStyle) : idleStyle
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(idleStyle.foreground)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(idleStyle.foregroundMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    action()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isOn ? onIcon : offIcon)
                        .font(.system(size: 9.5, weight: .medium))
                    Text(isOn ? onLabel : offLabel)
                        .font(NotchFont.pixel(10, weight: 700))
                }
                .foregroundStyle(isOn ? chipStyle.foreground : chipStyle.foregroundMuted)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .notchCard(chipStyle, cornerRadius: 8, edge: 1.5)
                .overlay {
                    if !isOn {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(NotchTheme.Palette.cream.opacity(0.18), lineWidth: 0.8)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title): \(isOn ? onLabel : offLabel)")
        }
    }

    // MARK: - 4. Permissions

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MACOS PERMISSIONS")
                .font(NotchFont.pixel(10, weight: 700))
                .foregroundStyle(idleStyle.label)
                .tracking(0.5)

            // 1. Calendars
            permissionCard(
                icon: "calendar",
                title: "Calendars — Agenda & Events",
                description: "Shows your upcoming macOS Calendar events beside Sumbul's local reminders.",
                statusText: permissions.isCalendarGranted ? "Granted" : (permissions.isCalendarDenied ? "Denied" : "Not Set"),
                isGranted: permissions.isCalendarGranted,
                primaryTitle: (permissions.isCalendarGranted || permissions.isCalendarDenied) ? nil : "Allow Access",
                primaryAction: {
                    permissions.requestCalendarAccess()
                },
                secondaryTitle: "Open Settings",
                secondaryAction: {
                    permissions.openCalendarSettings()
                }
            )

            // 2. Automation (Apple Music / Spotify)
            permissionCard(
                icon: "music.note",
                title: "Automation — Spotify & Apple Music",
                description: "macOS prompts automatically the first time you control Spotify or Apple Music from the Music tab.",
                statusText: "Managed by macOS",
                isGranted: nil,
                primaryTitle: nil,
                primaryAction: {},
                secondaryTitle: "Open Settings",
                secondaryAction: {
                    permissions.openAutomationSettings()
                }
            )
        }
    }

    private var moveToApplicationsBanner: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accentStyle.foreground)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accentStyle.surface))

                VStack(alignment: .leading, spacing: 2) {
                    Text(appLocation.status.headline)
                        .font(NotchFont.pixel(11, weight: 700))
                        .foregroundStyle(NotchTheme.Palette.cream)
                    Text(appLocation.status.summaryDescription)
                        .font(.system(size: 9.5))
                        .foregroundStyle(NotchTheme.Palette.creamDim)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                Button {
                    appLocation.moveToApplicationsAndRelaunch()
                } label: {
                    HStack(spacing: 5) {
                        if appLocation.isMoving {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        Text(appLocation.isMoving ? "Moving…" : "Move & Relaunch")
                            .font(NotchFont.pixel(10, weight: 700))
                    }
                    .foregroundStyle(accentStyle.foreground)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .notchCard(accentStyle, cornerRadius: 8, edge: 1.5)
                }
                .buttonStyle(.plain)
                .disabled(appLocation.isMoving)

                Button {
                    appLocation.openApplicationsFolder()
                } label: {
                    Text("Open Applications")
                        .font(NotchFont.pixel(9.5, weight: 600))
                        .foregroundStyle(idleStyle.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }

            if let err = appLocation.lastErrorMessage {
                Text(err)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .notchCard(idleStyle, cornerRadius: 12, edge: 1.5)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(NotchTheme.Palette.saffron.opacity(0.45), lineWidth: 1)
        )
    }

    private func permissionCard(
        icon: String,
        title: String,
        description: String,
        statusText: String,
        isGranted: Bool?,
        primaryTitle: String?,
        primaryAction: @escaping () -> Void,
        secondaryTitle: String,
        secondaryAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(idleStyle.label)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.28)))

                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(idleStyle.foreground)

                Spacer(minLength: 6)

                statusPill(text: statusText, isGranted: isGranted)
            }

            Text(description)
                .font(.system(size: 10))
                .foregroundStyle(idleStyle.foregroundMuted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                if let primaryTitle {
                    Button(action: primaryAction) {
                        Text(primaryTitle)
                            .font(NotchFont.pixel(10, weight: 700))
                            .foregroundStyle(accentStyle.foreground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .notchCard(accentStyle, cornerRadius: 7, edge: 1.5)
                    }
                    .buttonStyle(.plain)
                }

                Button(action: secondaryAction) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 9, weight: .semibold))
                        Text(secondaryTitle)
                            .font(NotchFont.pixel(10, weight: 600))
                    }
                    .foregroundStyle(idleStyle.foreground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.black.opacity(0.28))
                    )
                }
                .buttonStyle(.plain)

                Spacer()
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
    }

    private func statusPill(text: String, isGranted: Bool?) -> some View {
        let bg: Color
        let fg: Color
        let symbol: String
        switch isGranted {
        case true:
            bg = grantedStyle.surface
            fg = grantedStyle.foreground
            symbol = "checkmark.circle.fill"
        case false:
            bg = accentStyle.surface
            fg = accentStyle.foreground
            symbol = "exclamationmark.circle.fill"
        case nil:
            bg = Color.black.opacity(0.30)
            fg = idleStyle.foregroundMuted
            symbol = "gearshape"
        }

        return HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
            Text(text)
                .font(NotchFont.pixel(9.5, weight: 700))
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(bg))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button(action: onOpenOnboarding) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Welcome Guide")
                        .font(NotchFont.pixel(10, weight: 600))
                }
                .foregroundStyle(idleStyle.foregroundMuted)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(idleStyle.surface))
            }
            .buttonStyle(.plain)

            Text("v\(appVersion)")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(NotchTheme.Palette.creamDim.opacity(0.75))

            Spacer()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Quit Sumbul")
                        .font(NotchFont.pixel(10, weight: 700))
                }
                .foregroundStyle(NotchCardStyle.red.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .notchCard(NotchCardStyle.red, cornerRadius: 10, edge: 1.5)
            }
            .buttonStyle(.plain)

            Button(action: onClose) {
                Text("Done")
                    .font(NotchFont.pixel(10.5, weight: 700))
                    .foregroundStyle(activeStyle.foreground)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5.5)
                    .notchCard(activeStyle, cornerRadius: 10, edge: 1.5)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}
