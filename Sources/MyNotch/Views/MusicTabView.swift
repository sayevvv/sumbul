import AppKit
import SwiftUI

public struct MusicTabView: View {
    @ObservedObject var music = MusicPlayerService.shared
    private let autoRefreshOnAppear: Bool

    // The player is the red card of Home carried over; the lyrics stay open on the glass
    private let playerStyle = NotchCardStyle.red

    public init(autoRefreshOnAppear: Bool = true) {
        self.autoRefreshOnAppear = autoRefreshOnAppear
    }

    public var body: some View {
        GeometryReader { geo in
            let halfWidth = max(120, (geo.size.width - 10) / 2.0)

            HStack(spacing: 10) {
                // LEFT 50%: Song Info, Scrubber, Transport & Volume on a solid card
                leftSongControlColumn
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(width: halfWidth, height: geo.size.height)
                    .notchCard(playerStyle)

                // RIGHT 50%: Synchronized Live Lyrics (No Card Background)
                rightLyricsColumn
                    .frame(width: halfWidth, height: geo.size.height)
            }
        }
        .onAppear {
            if autoRefreshOnAppear {
                music.refreshState()
            }
        }
    }

    private var subtitleLine: String {
        if music.trackArtist.isEmpty || music.trackArtist.caseInsensitiveCompare(music.activeSourceLabel) == .orderedSame {
            return music.activeSourceLabel
        }
        return "\(music.trackArtist) · \(music.activeSourceLabel)"
    }

    // MARK: - Left 50%: Song & Controls

    private var leftSongControlColumn: some View {
        let style = playerStyle

        return VStack(alignment: .leading, spacing: 8) {
            // Top: Cover Art + Title/Artist/Source Badge + Source Menu
            HStack(spacing: 10) {
                Button {
                    music.activateSourceApp()
                } label: {
                    ZStack {
                        if let art = music.artworkImage {
                            Image(nsImage: art)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 40, height: 40)
                                .clipShape(.rect(cornerRadius: 9, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(style.edge, lineWidth: 1)
                                }
                        } else {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(style.edge)

                            Image(systemName: music.isPlaying ? music.activeSourceSymbol : "music.note")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(style.foreground)
                        }
                    }
                    .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .help(music.activeSourceBundleID != nil ? "Switch to \(music.activeSourceLabel)" : music.activeSourceLabel)

                VStack(alignment: .leading, spacing: 2) {
                    Text(music.trackTitle)
                        .font(NotchFont.pixel(12, weight: 700))
                        .foregroundStyle(style.foreground)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Image(systemName: music.activeSourceSymbol)
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(style.foregroundMuted)
                        Text(subtitleLine)
                            .font(.system(size: 9.5))
                            .foregroundStyle(style.foregroundMuted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Menu {
                    ForEach(MusicSource.allCases) { source in
                        Button {
                            music.selectedSource = source
                        } label: {
                            HStack {
                                Text(source.rawValue)
                                if music.selectedSource == source {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if music.activeSourceBundleID != nil {
                        Divider()
                        Button("Open \(music.activeSourceLabel)") {
                            music.activateSourceApp()
                        }
                    }
                    Divider()
                    Button("Reload Synced Lyrics") {
                        music.reloadLyrics()
                    }
                    Button("Load Audio File…") {
                        music.openLocalAudioFile()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(style.foreground)
                        .frame(width: 20, height: 20)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20)
                .accessibilityLabel("Music Options")
            }

            Spacer(minLength: 0)

            // Middle: Scrubber + Timestamps (or Live Source bar for browser streams without JS timing)
            VStack(spacing: 3) {
                if music.hasDurationInfo && music.duration > 0 {
                    GeometryReader { barGeo in
                        let progress = min(1, max(0, music.currentTime / music.duration))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(style.edge)
                                .frame(height: 3)

                            Capsule()
                                .fill(style.chip)
                                .frame(width: max(3, barGeo.size.width * progress), height: 3)
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onEnded { value in
                                    let ratio = max(0, min(1, value.location.x / max(1, barGeo.size.width)))
                                    music.seek(to: ratio * music.duration)
                                }
                        )
                    }
                    .frame(height: 4)

                    HStack {
                        Text(formatTime(music.currentTime))
                        Spacer()
                        Text("-\(formatTime(max(0, music.duration - music.currentTime)))")
                    }
                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                    .foregroundStyle(style.foregroundMuted)
                } else {
                    HStack(spacing: 6) {
                        MusicWaveformBarsView(isAnimating: music.isPlaying)
                            .scaleEffect(0.78, anchor: .leading)
                        Text(music.isPlaying ? "Playing in \(music.activeSourceLabel)" : "Paused · \(music.activeSourceLabel)")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(style.foregroundMuted)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 16)
                }
            }

            Spacer(minLength: 0)

            // Bottom: Transport & Volume
            HStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        music.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(style.foreground)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Previous Track")

                    Button {
                        music.togglePlayPause()
                    } label: {
                        Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(style.onChip)
                            .frame(width: 26, height: 26)
                            .background(style.chip, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(music.isPlaying ? "Pause" : "Play")

                    Button {
                        music.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(style.foreground)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next Track")
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: music.volume < 0.05 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(style.foregroundMuted)
                    Slider(
                        value: Binding(
                            get: { Double(music.volume) },
                            set: { music.volume = Float($0) }
                        ),
                        in: 0...1
                    )
                    .frame(width: 54)
                    .tint(style.chip)
                }
            }
        }
    }

    // MARK: - Right 50%: Synchronized Live Lyrics

    private var rightLyricsColumn: some View {
        let style = NotchCardStyle.graphite

        return ZStack {
            if music.isLoadingLyrics {
                VStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading lyrics…")
                        .font(.system(size: 10))
                        .foregroundStyle(style.foregroundMuted)
                }
            } else if music.lyrics.isEmpty {
                let isPrivateLocalSource = music.activeSourceLabel == "Local Audio" || music.activeSourceLabel == "Focus Synth"
                VStack(spacing: 6) {
                    Text(
                        isPrivateLocalSource
                            ? "Offline audio — lyrics kept private"
                            : (music.onlineLyricsEnabled ? "No lyrics available" : "Online lyrics are off")
                    )
                        .font(.system(size: 10.5))
                        .foregroundStyle(style.foregroundMuted)
                        .multilineTextAlignment(.center)
                    if !isPrivateLocalSource && !music.onlineLyricsEnabled {
                        Button {
                            SettingsWindowController.shared.show(section: .privacy)
                        } label: {
                            Text("Enable in Settings")
                                .font(NotchFont.pixel(9.5, weight: 700))
                                .foregroundStyle(NotchCardStyle.cream.foreground)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(NotchCardStyle.cream.surface))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 7) {
                            Spacer().frame(height: 18)

                            ForEach(music.lyrics) { line in
                                let isCurrent = line.id == music.currentLyricIndex
                                let distance = abs(line.id - music.currentLyricIndex)
                                let lineOpacity: Double = isCurrent ? 1.0 : (distance == 1 ? 0.50 : (distance == 2 ? 0.30 : 0.18))

                                Button {
                                    music.seek(to: line.time)
                                } label: {
                                    Text(line.text)
                                        .font(.system(size: isCurrent ? 11.5 : 10.5, weight: isCurrent ? .semibold : .medium))
                                        .foregroundStyle(style.foreground.opacity(lineOpacity))
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .scaleEffect(isCurrent ? 1.0 : 0.96, anchor: .leading)
                                }
                                .buttonStyle(.plain)
                                .id(line.id)
                                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: music.currentLyricIndex)
                            }

                            Spacer().frame(height: 24)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .onAppear {
                        proxy.scrollTo(music.currentLyricIndex, anchor: .center)
                    }
                    .onChange(of: music.lyrics) { _, _ in
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            proxy.scrollTo(music.currentLyricIndex, anchor: .center)
                        }
                    }
                    .onChange(of: music.currentLyricIndex) { _, newIdx in
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
