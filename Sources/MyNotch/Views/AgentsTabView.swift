import AppKit
import SwiftUI

/// AI coding agents running on this Mac: Claude Code, Codex, Gemini CLI, Antigravity, Copilot and the rest.
/// The hero card counts them; working and waiting agents are cards, idle ones plain rows on the glass.
public struct AgentsTabView: View {
    @ObservedObject var agents = AgentMonitorService.shared
    @State private var showsHookHelp = false
    @State private var copiedCommand = false
    @State private var copiedResetTask: Task<Void, Never>?

    private let heroStyle = NotchCardStyle.saffron
    private let workingStyle = NotchCardStyle.cream
    private let waitingStyle = NotchCardStyle.red
    private let rowStyle = NotchCardStyle.graphite

    static let hookCommand = "~/.sumbul/bin/sumbul-agent auto --agent <name>"

    public init() {}

    public var body: some View {
        VStack(spacing: 6) {
            heroCard

            if showsHookHelp {
                hookHelp
            } else if agents.sessions.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 3) {
                        ForEach(agents.sessions) { session in
                            Button {
                                agents.focusHost(of: session)
                            } label: {
                                AgentRow(session: session, style: rowCardStyle(for: session), plainStyle: rowStyle)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(session.host.map { "Show in \($0)" } ?? session.name)
                        }
                    }
                    .padding(.bottom, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
        .onDisappear {
            copiedResetTask?.cancel()
            copiedResetTask = nil
        }
    }

    private func rowCardStyle(for session: AgentSession) -> NotchCardStyle? {
        switch session.activity {
        case .waiting: return waitingStyle
        case .working: return workingStyle
        case .idle: return nil
        }
    }

    // MARK: - Hero

    private var heroCard: some View {
        let style = heroStyle
        let working = agents.workingCount
        let waiting = agents.waitingCount
        let running = agents.sessions.count

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 8.5, weight: .medium))
                    Text("AGENTS")
                        .font(NotchFont.pixel(9, weight: 700))
                }
                .foregroundStyle(style.label)

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(working)")
                        .font(NotchFont.pixel(28, weight: 700))
                        .foregroundStyle(style.foreground)
                    Text("working")
                        .font(NotchFont.pixel(11, weight: 600))
                        .foregroundStyle(style.foreground)
                    Text(summaryLine(running: running, waiting: waiting))
                        .font(.system(size: 9.5))
                        .foregroundStyle(style.foregroundMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            VStack {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showsHookHelp.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: showsHookHelp ? "list.bullet" : "link")
                            .font(.system(size: 8, weight: .semibold))
                        Text(showsHookHelp ? "Agents" : "Connect")
                            .font(NotchFont.pixel(9.5, weight: 700))
                    }
                    .foregroundStyle(style.onChip)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(style.chip))
                }
                .buttonStyle(.plain)
                .help("How agents are detected, and how to connect any other tool")

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottomTrailing) {
            NotchPixelIcon(.agent, cell: 4)
                .foregroundStyle(style.edge.opacity(0.8))
                .offset(x: 8, y: 16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .notchCard(style)
        // The hero keeps its natural height; the list below takes the rest of the notch
        .fixedSize(horizontal: false, vertical: true)
    }

    private func summaryLine(running: Int, waiting: Int) -> String {
        if running == 0 { return "· none running" }
        var parts = ["· \(running) running"]
        if waiting > 0 { parts.append("\(waiting) need\(waiting == 1 ? "s" : "") you") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Empty and help states

    private var emptyState: some View {
        VStack(spacing: 5) {
            Spacer(minLength: 0)
            if !agents.isScanningEnabled {
                Text("Agent scanning is off")
                    .font(NotchFont.pixel(12, weight: 600))
                    .foregroundStyle(NotchTheme.Palette.cream)
                Text("Process scanning & ~/.sumbul hooks are paused in Settings → Privacy.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(NotchTheme.Palette.creamDim)
                    .multilineTextAlignment(.center)
                Button {
                    agents.isScanningEnabled = true
                } label: {
                    Text("Enable Scanning")
                        .font(NotchFont.pixel(9.5, weight: 700))
                        .foregroundStyle(NotchCardStyle.saffron.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(NotchCardStyle.saffron.surface))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            } else {
                Text("No AI agents running")
                    .font(NotchFont.pixel(12, weight: 600))
                    .foregroundStyle(NotchTheme.Palette.cream)
                Text("Claude Code, Codex, Gemini, Antigravity, Copilot and more show up here on their own.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(NotchTheme.Palette.creamDim)
                    .multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hookHelp: some View {
        let style = rowStyle
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 5) {
                Text("DETECTED ON THEIR OWN")
                    .font(NotchFont.pixel(9, weight: 700))
                    .foregroundStyle(style.label)
                Text("Claude Code (CLI, VS Code, Claude app) · Codex · Gemini CLI · Antigravity · Copilot Chat in VS Code · Copilot CLI · Cursor Agent · OpenCode · Aider · Goose · Amp · Qwen · Cline · Kiro · Droid · Crush · Auggie")
                    .font(.system(size: 9.5))
                    .foregroundStyle(NotchTheme.Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)

                NotchHairline()

                Text("ANY OTHER TOOL")
                    .font(NotchFont.pixel(9, weight: 700))
                    .foregroundStyle(style.label)
                Text("Call this from its hooks (prompt submit, tool use, stop). \"auto\" reads the hook event; you can also pass working, waiting, idle or end.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(NotchTheme.Palette.creamDim)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Text(Self.hookCommand)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(style.foreground)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 2)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.hookCommand, forType: .string)
                        copiedCommand = true
                        copiedResetTask?.cancel()
                        copiedResetTask = Task {
                            try? await Task.sleep(for: .milliseconds(1200))
                            guard !Task.isCancelled else { return }
                            copiedCommand = false
                        }
                    } label: {
                        Text(copiedCommand ? "Copied" : "Copy")
                            .font(NotchFont.pixel(9.5, weight: 700))
                            .foregroundStyle(copiedCommand ? NotchCardStyle.saffron.foreground : NotchCardStyle.cream.foreground)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(copiedCommand ? NotchCardStyle.saffron.surface : NotchCardStyle.cream.surface, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .notchCard(style, cornerRadius: 8, edge: 0)
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 2)
        }
        .scrollIndicators(.hidden)
    }
}

/// One agent: a card while it works or waits, a plain row on the glass while idle
private struct AgentRow: View {
    let session: AgentSession
    /// nil for idle agents, which are plain text divided by a hairline
    let style: NotchCardStyle?
    let plainStyle: NotchCardStyle

    var body: some View {
        let colors = style ?? plainStyle
        let foreground = style?.foreground ?? NotchTheme.Palette.cream
        let muted = style?.foregroundMuted ?? NotchTheme.Palette.creamDim

        HStack(spacing: 8) {
            Image(systemName: session.kind.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(style == nil ? muted : colors.label)
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(session.name)
                        .font(NotchFont.pixel(11, weight: 700))
                        .foregroundStyle(foreground)
                        .lineLimit(1)
                        .fixedSize()
                    if let title = session.title {
                        Text(title)
                            .font(.system(size: 10))
                            .foregroundStyle(muted)
                            .lineLimit(1)
                    }
                }
                if let detail = detailLine {
                    Text(detail)
                        .font(.system(size: 9))
                        .foregroundStyle(muted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            statusBadge(foreground: foreground, muted: muted)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            if let style {
                Color.clear.notchCard(style, cornerRadius: 9, edge: 1.5)
            }
        }
        .overlay(alignment: .bottom) {
            if style == nil {
                NotchHairline()
            }
        }
    }

    private var detailLine: String? {
        let parts = [session.workspace, session.host].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func statusBadge(foreground: Color, muted: Color) -> some View {
        switch session.activity {
        case .working:
            HStack(spacing: 4) {
                // Static on purpose: a repeating symbol effect redraws the glass every frame (~20 % CPU);
                // the ticking clock already shows the agent is alive
                Image(systemName: "ellipsis")
                    .font(.system(size: 9, weight: .bold))
                Text(timerInterval: session.since...Date.distantFuture, countsDown: false)
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .frame(minWidth: 30, alignment: .trailing)
            }
            .foregroundStyle(foreground)
        case .waiting:
            HStack(spacing: 3) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("Needs you")
                    .font(NotchFont.pixel(9.5, weight: 700))
            }
            .foregroundStyle(foreground)
        case .idle:
            Text("Idle")
                .font(NotchFont.pixel(9.5, weight: 500))
                .foregroundStyle(muted)
        }
    }
}

/// Beside the collapsed notch while an agent works, waits for you, or has just finished.
/// It never animates on its own: it can stay up for hours and any loop would redraw the glass every frame.
public struct AgentNotchPill: View {
    @ObservedObject var agents = AgentMonitorService.shared
    public static let width: CGFloat = 92

    public init() {}

    public var body: some View {
        let session = agents.pillSession
        let working = agents.workingCount
        let waiting = agents.waitingCount

        HStack(spacing: 5) {
            if let session {
                let label = label(session: session, working: working, waiting: waiting)
                icon(for: session)
                HStack(spacing: 3) {
                    // Pixelify Sans' small "2" reads as "8", so counts use the system face
                    if let count = label.count {
                        Text("\(count)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                    Text(label.text)
                        .font(NotchFont.pixel(10.5, weight: 700))
                }
                .foregroundStyle(NotchTheme.Palette.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 9)
        .frame(width: Self.width, height: 24)
    }

    @ViewBuilder
    private func icon(for session: AgentSession) -> some View {
        switch session.activity {
        case .waiting:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(NotchTheme.Palette.saffron)
        case .working:
            Image(systemName: "sparkles")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(NotchTheme.Palette.saffron)
        case .idle:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(NotchTheme.Palette.saffron)
                .transition(.scale.combined(with: .opacity))
        }
    }

    private func label(session: AgentSession, working: Int, waiting: Int) -> (count: Int?, text: String) {
        switch session.activity {
        case .waiting:
            return waiting > 1 ? (waiting, "waiting") : (nil, session.kind.shortName)
        case .working:
            return working > 1 ? (working, "agents") : (nil, session.kind.shortName)
        case .idle:
            return (nil, session.kind == .custom ? "Done" : session.kind.shortName)
        }
    }
}
