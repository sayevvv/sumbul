import AppKit
import SwiftUI

public enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome = 0
    case permissions = 1
    case ready = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .permissions: return "Permissions"
        case .ready: return "Ready"
        }
    }
}

/// First-launch onboarding floating island that welcomes the user and sets up optional
/// Calendar permissions up front.
public struct OnboardingIslandView: View {
    @ObservedObject var device = DeviceNotchManager.shared
    @ObservedObject var permissions = PermissionService.shared
    @ObservedObject var appLocation = AppLocationService.shared
    @ObservedObject var navigation: OnboardingNavigationModel

    private let useScrollContainer: Bool
    private let onComplete: () -> Void
    private let idleStyle = NotchCardStyle.graphite
    private let activeStyle = NotchCardStyle.cream
    private let accentStyle = NotchCardStyle.saffron
    private let grantedStyle = NotchCardStyle.teal

    public init(
        initialStep: OnboardingStep = .welcome,
        useScrollContainer: Bool = true,
        navigationModel: OnboardingNavigationModel? = nil,
        onComplete: @escaping () -> Void = {}
    ) {
        if let navigationModel {
            _navigation = ObservedObject(wrappedValue: navigationModel)
        } else {
            _navigation = ObservedObject(wrappedValue: OnboardingNavigationModel(step: initialStep))
        }
        self.useScrollContainer = useScrollContainer
        self.onComplete = onComplete
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            NotchHairline()
                .padding(.horizontal, 20)

            Group {
                if useScrollContainer {
                    ScrollView(.vertical, showsIndicators: false) {
                        stepBodyContent
                    }
                } else {
                    stepBodyContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()

            NotchHairline()
                .padding(.horizontal, 20)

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
            appLocation.refresh()
        }
    }

    private var stepBodyContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if appLocation.needsMoveToApplications {
                moveToApplicationsBanner
            }

            Group {
                switch navigation.step {
                case .welcome:
                    welcomeStep
                case .permissions:
                    permissionsStep
                case .ready:
                    readyStep
                }
            }
            .id(navigation.step)
            .transition(.opacity)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases) { item in
                    let isCurrent = item == navigation.step
                    let isDone = item.rawValue < navigation.step.rawValue
                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            navigation.step = item
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isDone ? "checkmark.circle.fill" : "\(item.rawValue + 1).circle.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text(item.title)
                                .font(NotchFont.pixel(10, weight: isCurrent ? 700 : 500))
                        }
                        .foregroundStyle(isCurrent ? activeStyle.foreground : (isDone ? NotchTheme.Palette.saffron : NotchTheme.Palette.creamDim))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background {
                            if isCurrent {
                                Capsule().fill(activeStyle.surface)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.title) step")
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                    .help("\(item.title) (⌘\(item.rawValue + 1))")
                }
            }
            .padding(3)
            .background(idleStyle.surface, in: .capsule)

            Spacer()

            Button(action: onComplete) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(idleStyle.foreground)
                    .frame(width: 24, height: 24)
                    .background(idleStyle.surface, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Welcome Guide")
            .help("Skip & Finish Setup")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
        }
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(accentStyle.surface)
                        .frame(width: 96, height: 90)
                    PixelCompanionView(look: CGPoint(x: 0.2, y: 0.05))
                        .frame(width: 82, height: 74)
                }
                .notchCard(accentStyle, cornerRadius: 16, edge: 2)

                VStack(alignment: .leading, spacing: 5) {
                    Text("WELCOME TO SUMBUL")
                        .font(NotchFont.pixel(17, weight: 700))
                        .foregroundStyle(NotchTheme.Palette.cream)

                    Text("Your dynamic macOS notch dashboard — music, calendar, sticky notes, clipboard, timer, monitor, AI agents and a pixel cat companion.")
                        .font(.system(size: 11))
                        .foregroundStyle(NotchTheme.Palette.creamDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 8) {
                featureHighlightRow(
                    icon: "rectangle.topthird.inset.filled",
                    title: "Hover the Notch",
                    detail: "Move your pointer onto the notch (or top pill) to reveal your dashboard."
                )
                featureHighlightRow(
                    icon: "cursorarrow.motionlines",
                    title: "Cursor Companion",
                    detail: "Click the pixel cat on Home so it walks along with your cursor."
                )
                featureHighlightRow(
                    icon: "gearshape.fill",
                    title: "Standalone Settings Island",
                    detail: "Click the gear button in the expanded notch or the top-right menu bar icon → Settings anytime."
                )
            }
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

                if let err = appLocation.lastErrorMessage {
                    Text(err)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .notchCard(idleStyle, cornerRadius: 12, edge: 1.5)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(NotchTheme.Palette.saffron.opacity(0.45), lineWidth: 1)
        )
    }

    private func featureHighlightRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(idleStyle.label)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(idleStyle.foreground)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(idleStyle.foregroundMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .notchCard(idleStyle, cornerRadius: 11, edge: 1.5)
    }

    // MARK: - Step 2: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("SET UP PERMISSIONS ONCE")
                    .font(NotchFont.pixel(15, weight: 700))
                    .foregroundStyle(NotchTheme.Palette.cream)

                Text("Grant optional macOS Calendar access now if you want your Apple Calendar events alongside Sumbul's local reminders.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NotchTheme.Palette.creamDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Optional Permission: Calendars
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    Image(systemName: "calendar")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(idleStyle.label)
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.28)))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("macOS Calendar")
                                .font(NotchFont.pixel(12, weight: 700))
                                .foregroundStyle(idleStyle.foreground)
                            Text("Optional")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(idleStyle.foregroundMuted)
                            Spacer()
                            permissionStatusBadge(
                                text: permissions.isCalendarGranted ? "Granted" : (permissions.isCalendarDenied ? "Denied" : "Optional"),
                                granted: permissions.isCalendarGranted
                            )
                        }
                        Text("Display Apple Calendar events alongside your local reminders inside the Calendar tab and Home card.")
                            .font(.system(size: 10))
                            .foregroundStyle(idleStyle.foregroundMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 8) {
                    if permissions.isCalendarGranted {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 11))
                            Text("Ready — your Apple Calendar events are synced!")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(NotchTheme.Palette.cream)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .notchCard(grantedStyle, cornerRadius: 8, edge: 1.5)
                    } else if permissions.isCalendarDenied {
                        Button {
                            permissions.openCalendarSettings()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Open Calendar Settings")
                                    .font(NotchFont.pixel(10.5, weight: 700))
                            }
                            .foregroundStyle(accentStyle.foreground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .notchCard(accentStyle, cornerRadius: 8, edge: 1.5)
                        }
                        .buttonStyle(.plain)

                        Spacer()
                    } else {
                        Button {
                            permissions.requestCalendarAccess()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "calendar.badge.plus")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Allow Calendar Access")
                                    .font(NotchFont.pixel(10.5, weight: 700))
                            }
                            .foregroundStyle(accentStyle.foreground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .notchCard(accentStyle, cornerRadius: 8, edge: 1.5)
                        }
                        .buttonStyle(.plain)

                        Button {
                            permissions.openCalendarSettings()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Open System Settings")
                                    .font(NotchFont.pixel(10, weight: 600))
                            }
                            .foregroundStyle(idleStyle.foreground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))
                        }
                        .buttonStyle(.plain)

                        Spacer()
                    }
                }
            }
            .padding(12)
            .notchCard(idleStyle, cornerRadius: 12, edge: 1.5)

            // Secondary Info: Automation (Spotify & Apple Music)
            HStack(spacing: 12) {
                Image(systemName: "music.note")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(idleStyle.label)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.28)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Spotify & Apple Music")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(idleStyle.foreground)
                        Text("Auto-Prompt")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(idleStyle.foregroundMuted)
                    }
                    Text("macOS asks automatically the first time you control Spotify or Apple Music from the Music tab.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(idleStyle.foregroundMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)
            }
            .padding(11)
            .notchCard(idleStyle, cornerRadius: 12, edge: 1.5)

            Text("You can skip any permission now and change it later from the menu bar icon → Settings → Permissions.")
                .font(.system(size: 9.5))
                .foregroundStyle(NotchTheme.Palette.creamDim.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func permissionStatusBadge(text: String, granted: Bool) -> some View {
        let style = granted ? grantedStyle : accentStyle
        return HStack(spacing: 4) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 8.5, weight: .semibold))
            Text(text)
                .font(NotchFont.pixel(9.5, weight: 700))
        }
        .foregroundStyle(style.foreground)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(style.surface))
    }

    // MARK: - Step 3: Ready

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(grantedStyle.surface)
                        .frame(width: 44, height: 44)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(grantedStyle.foreground)
                }
                .notchCard(grantedStyle, cornerRadius: 12, edge: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text("YOU'RE ALL SET")
                        .font(NotchFont.pixel(16, weight: 700))
                        .foregroundStyle(NotchTheme.Palette.cream)
                    Text("Sumbul lives quietly in your notch and top-right menu bar.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchTheme.Palette.creamDim)
                }
            }

            HStack(spacing: 8) {
                summaryStatusTile(
                    title: "CURSOR COMPANION",
                    value: "Walks With Cursor",
                    granted: true
                )
                summaryStatusTile(
                    title: "APPLE CALENDAR",
                    value: permissions.isCalendarGranted ? "Synced" : "Local Reminders",
                    granted: permissions.isCalendarGranted
                )
            }

            VStack(spacing: 7) {
                quickTipRow(shortcut: "Hover", text: "Move your cursor to the notch to peek, click to expand; two-finger swipe switches tabs.")
                quickTipRow(shortcut: "Drop Top", text: "Drag files onto the notch to park on Shelf, convert offline, or send via AirDrop.")
                quickTipRow(shortcut: "Menu Bar", text: "Click the top-right Sumbul icon → Settings (⌘,) or Convert File… (⌘K) anytime.")
            }
        }
    }

    private func summaryStatusTile(title: String, value: String, granted: Bool) -> some View {
        let style = granted ? grantedStyle : idleStyle
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(NotchFont.pixel(8.5, weight: 700))
                .foregroundStyle(style.label)
            HStack(spacing: 5) {
                Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                    .font(.system(size: 10, weight: .semibold))
                Text(value)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(style.foreground)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notchCard(style, cornerRadius: 10, edge: 1.5)
    }

    private func quickTipRow(shortcut: String, text: String) -> some View {
        HStack(spacing: 10) {
            Text(shortcut)
                .font(NotchFont.pixel(9.5, weight: 700))
                .foregroundStyle(activeStyle.foreground)
                .frame(width: 68)
                .padding(.vertical, 4)
                .background(Capsule().fill(activeStyle.surface))

            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(NotchTheme.Palette.cream)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .notchCard(idleStyle, cornerRadius: 10, edge: 1.5)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if navigation.step == .welcome {
                Button(action: onComplete) {
                    Text("Skip Setup")
                        .font(NotchFont.pixel(10, weight: 600))
                        .foregroundStyle(NotchTheme.Palette.creamDim)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        navigation.stepBack()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Back")
                            .font(NotchFont.pixel(10.5, weight: 600))
                    }
                    .foregroundStyle(idleStyle.foreground)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .notchCard(idleStyle, cornerRadius: 10, edge: 1.5)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if navigation.step == .ready {
                Button(action: onComplete) {
                    HStack(spacing: 5) {
                        Text("Start Using Sumbul")
                            .font(NotchFont.pixel(11, weight: 700))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(accentStyle.foreground)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .notchCard(accentStyle, cornerRadius: 10, edge: 1.5)
                }
                .buttonStyle(.plain)
                .help("Finish Setup (↩)")
            } else {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        navigation.advanceOrFinish(onFinish: onComplete)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(navigation.step == .welcome ? "Set Up Permissions" : "Continue")
                            .font(NotchFont.pixel(11, weight: 700))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(activeStyle.foreground)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .notchCard(activeStyle, cornerRadius: 10, edge: 1.5)
                }
                .buttonStyle(.plain)
                .help("Next Step (↩)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}
