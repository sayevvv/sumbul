import AppKit
import SwiftUI

public struct DeviceSettingsTabView: View {
    @ObservedObject var device = DeviceNotchManager.shared
    @ObservedObject var music = MusicPlayerService.shared
    private let tabGridColumns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)

    // Options sit on the glass: inactive ones are graphite, the active one is cream
    private let idleStyle = NotchCardStyle.graphite
    private let activeStyle = NotchCardStyle.cream

    public init() {}

    public var body: some View {
        let idle = idleStyle
        let active = activeStyle

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                // 1. Active Tabs / Modules Picker (Disabled modules consume 0 RAM)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("ACTIVE TABS & MODULES")
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(idle.label)
                            .tracking(0.5)
                        Spacer()
                        Text("Inactive / disabled tabs release RAM")
                            .font(.system(size: 8.5))
                            .foregroundStyle(idle.foregroundMuted)
                    }

                    LazyVGrid(columns: tabGridColumns, spacing: 5) {
                        ForEach(NotchTab.primaryTabs) { tab in
                            let enabled = device.isTabEnabled(tab)
                            let style = enabled ? active : idle
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    device.toggleTab(tab)
                                }
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: enabled ? "checkmark.circle.fill" : tab.icon)
                                        .font(.system(size: 8.5, weight: .medium))
                                    Text(tab.rawValue)
                                        .font(.system(size: 8.5, weight: enabled ? .medium : .regular))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(enabled ? style.foreground : style.foregroundMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4.5)
                                .notchCard(style, cornerRadius: 7, edge: 1.5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 2. Surface / Material Style Picker (Liquid Glass, Adaptive Glass, Frosted, Smoked, Matte)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("APPEARANCE STYLE")
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(idle.label)
                            .tracking(0.5)
                        Spacer()
                        Text("\(device.marketingModelName) · \(device.hardwareHasNotch ? "Notch \(Int(device.physicalNotchSize.width))×\(Int(device.physicalNotchSize.height))" : "Pill Mode")")
                            .font(.system(size: 8.5))
                            .foregroundStyle(idle.foregroundMuted)
                    }

                    HStack(spacing: 4) {
                        ForEach(NotchMaterialStyle.allCases) { style in
                            let selected = device.materialStyle == style
                            let chip = selected ? active : idle
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    device.materialStyle = style
                                }
                            } label: {
                                Text(style.rawValue)
                                    .font(.system(size: 9.5, weight: selected ? .medium : .regular))
                                    .foregroundStyle(selected ? chip.foreground : chip.foregroundMuted)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .notchCard(chip, cornerRadius: 7, edge: 1.5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 3. Corner Radius & Display Mode Customization
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("RADIUS \(Int(device.cornerRadius))PT")
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(idle.label)

                        Slider(value: $device.cornerRadius, in: 12...28, step: 2)
                            .frame(width: 72)
                            .tint(idle.chip)
                    }

                    Spacer()

                    VStack(alignment: .leading, spacing: 3) {
                        Text("MODE")
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(idle.label)

                        HStack(spacing: 2) {
                            ForEach(NotchDisplayMode.allCases) { mode in
                                let selected = device.displayMode == mode
                                Button {
                                    device.displayMode = mode
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.system(size: 9.5, weight: selected ? .medium : .regular))
                                        .foregroundStyle(selected ? active.foreground : idle.foregroundMuted)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            Capsule()
                                                .fill(selected ? active.surface : Color.clear)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .background(Capsule().fill(idle.surface))
                    }
                }

                // 4. Online Lyrics: the song title and artist leave the Mac, so the user decides
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("ONLINE LYRICS")
                            .font(NotchFont.pixel(9, weight: 700))
                            .foregroundStyle(idle.label)
                            .tracking(0.5)
                        Spacer()
                        let enabled = music.onlineLyricsEnabled
                        let style = enabled ? active : idle
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                music.onlineLyricsEnabled.toggle()
                            }
                        } label: {
                            HStack(spacing: 3.5) {
                                Image(systemName: enabled ? "checkmark.circle.fill" : "text.quote")
                                    .font(.system(size: 8.5, weight: .medium))
                                Text(enabled ? "On" : "Off")
                                    .font(.system(size: 8.5, weight: enabled ? .medium : .regular))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(enabled ? style.foreground : style.foregroundMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .notchCard(style, cornerRadius: 7, edge: 1.5)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("Sends the song title and artist to LRCLIB, NetEase and LRC.cx to find lyrics")
                        .font(.system(size: 8.5))
                        .foregroundStyle(idle.foregroundMuted)
                }

                // 5. Bottom Row: Hover Zone Below Notch + Quit
                HStack(spacing: 8) {
                    Text("Hover Trigger Below Notch: \(Int(device.hoverTriggerBelowNotch))pt")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(idle.foregroundMuted)

                    Slider(value: $device.hoverTriggerBelowNotch, in: 4...26, step: 2)
                        .frame(width: 80)
                        .tint(idle.chip)

                    Spacer()

                    Button {
                        NSApplication.shared.terminate(nil)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "power")
                            Text("Quit")
                        }
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(NotchCardStyle.red.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .notchCard(NotchCardStyle.red, cornerRadius: 12, edge: 1.5)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 4)
        }
    }
}
