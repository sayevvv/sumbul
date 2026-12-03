import Foundation

// Pure detection logic for AI coding agents: which processes are agents, what their own status files
// say, and how hook reports are read. Nothing here touches the process table or the UI, so it is unit tested.

/// What an agent is doing right now. Ordered by how much it wants the user's attention.
public enum AgentActivity: Int, Comparable, Codable, Sendable {
    case idle = 0
    case working = 1
    /// Stopped and waiting for the user: a permission prompt, a question, a plan to approve
    case waiting = 2

    public static func < (lhs: AgentActivity, rhs: AgentActivity) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .idle: return "Idle"
        case .working: return "Working"
        case .waiting: return "Needs you"
        }
    }

    /// Reads the status words used by Claude Code's session files and by `sumbul-agent` hook reports
    public static func parse(_ raw: String) -> AgentActivity? {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "busy", "working", "running", "start", "started", "thinking", "active", "prompt", "submit", "tool":
            return .working
        case "waiting", "wait", "input", "permission", "needs_input", "needs-input", "requires_action",
             "requires-action", "blocked", "approval", "ask", "question", "notification":
            return .waiting
        case "idle", "done", "stop", "stopped", "finished", "complete", "completed", "ready", "end_turn":
            return .idle
        default:
            return nil
        }
    }
}

public enum AgentKind: String, CaseIterable, Codable, Sendable {
    case claudeCode
    case codex
    case gemini
    case antigravity
    case copilot
    case cursor
    case windsurf
    case opencode
    case aider
    case goose
    case amp
    case qwen
    case cline
    case kiro
    case droid
    case crush
    case auggie
    case kimi
    case continueDev
    case openhands
    case plandex
    case custom

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        case .antigravity: return "Antigravity"
        case .copilot: return "Copilot"
        case .cursor: return "Cursor"
        case .windsurf: return "Windsurf"
        case .opencode: return "OpenCode"
        case .aider: return "Aider"
        case .goose: return "Goose"
        case .amp: return "Amp"
        case .qwen: return "Qwen Code"
        case .cline: return "Cline"
        case .kiro: return "Kiro"
        case .droid: return "Droid"
        case .crush: return "Crush"
        case .auggie: return "Auggie"
        case .kimi: return "Kimi"
        case .continueDev: return "Continue"
        case .openhands: return "OpenHands"
        case .plandex: return "Plandex"
        case .custom: return "Agent"
        }
    }

    /// Short name for the collapsed pill
    public var shortName: String {
        switch self {
        case .claudeCode: return "Claude"
        case .gemini: return "Gemini"
        case .antigravity: return "Antigrav"
        case .qwen: return "Qwen"
        default: return displayName
        }
    }

    public var symbol: String {
        switch self {
        case .claudeCode: return "asterisk"
        case .codex: return "terminal"
        case .gemini: return "sparkle"
        case .antigravity: return "arrow.up.circle"
        case .copilot: return "airplane"
        case .cursor: return "cursorarrow.rays"
        case .windsurf: return "wind"
        case .opencode: return "chevron.left.forwardslash.chevron.right"
        case .aider: return "person.2.wave.2"
        case .goose: return "bird"
        case .amp: return "bolt"
        case .qwen: return "circle.hexagongrid"
        case .cline: return "point.topleft.down.to.point.bottomright.curvepath"
        case .kiro: return "ghost"
        case .droid: return "cpu"
        case .crush: return "heart"
        case .auggie: return "a.circle"
        case .kimi: return "moon"
        case .continueDev: return "arrow.forward.circle"
        case .openhands: return "hand.raised"
        case .plandex: return "list.bullet.rectangle"
        case .custom: return "sparkles"
        }
    }

    /// Whether this agent publishes its own busy/idle state, so CPU guessing is never needed
    public var reportsOwnStatus: Bool { self == .claudeCode }

    /// Maps the `--agent` name a hook passes to a known kind ("claude", "claude-code", "Cursor" …)
    public static func fromAlias(_ raw: String) -> AgentKind {
        let key = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        switch key {
        case "claude", "claudecode", "cc": return .claudeCode
        case "codex", "openaicodex": return .codex
        case "gemini", "geminicli": return .gemini
        case "antigravity", "agy", "jetski": return .antigravity
        case "copilot", "githubcopilot", "copilotchat", "vscode", "vscodeagent": return .copilot
        case "cursor", "cursoragent": return .cursor
        case "windsurf", "cascade", "devin": return .windsurf
        case "opencode": return .opencode
        case "aider": return .aider
        case "goose": return .goose
        case "amp", "ampcode": return .amp
        case "qwen", "qwencode": return .qwen
        case "cline", "roo", "roocode", "kilocode", "kilo": return .cline
        case "kiro", "kirocli", "amazonq", "q": return .kiro
        case "droid", "factory": return .droid
        case "crush": return .crush
        case "auggie", "augment": return .auggie
        case "kimi", "kimicli": return .kimi
        case "continue", "cn": return .continueDev
        case "openhands": return .openhands
        case "plandex", "pdx": return .plandex
        default: return .custom
        }
    }
}

/// One process recognised as an agent
public struct AgentProcessMatch: Equatable, Sendable {
    public let kind: AgentKind
    /// Workspace the process names on its command line (Antigravity's `--add-dir`), when it has one
    public let workspaceHint: String?
}

public enum AgentCatalog {
    /// Executables that run an agent as a script; their command line says which agent it is
    static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby", "uv", "uvx", "npx", "pipx"]

    /// Native executable names (exact, lowercased basename) and the agent they belong to
    private static let nativeNames: [String: AgentKind] = [
        "codex": .codex,
        "gemini": .gemini,
        "agy": .antigravity,
        "copilot": .copilot,
        "copilot-runtime": .copilot,
        "copilot-agent": .copilot,
        "cursor-agent": .cursor,
        "opencode": .opencode,
        "aider": .aider,
        "goose": .goose,
        "goosed": .goose,
        "amp": .amp,
        "qwen": .qwen,
        "cline": .cline,
        "kiro-cli": .kiro,
        "droid": .droid,
        "crush": .crush,
        "auggie": .auggie,
        "kimi": .kimi,
        "openhands": .openhands,
        "plandex": .plandex,
        "pdx": .plandex
    ]

    /// Package or script fragments that identify an agent run through an interpreter
    private static let scriptMarkers: [(fragment: String, kind: AgentKind)] = [
        ("@anthropic-ai/claude-code", .claudeCode),
        ("/claude-code/cli", .claudeCode),
        ("@openai/codex", .codex),
        ("@google/gemini-cli", .gemini),
        ("/gemini-cli/", .gemini),
        ("@github/copilot", .copilot),
        ("@sourcegraph/amp", .amp),
        ("@qwen-code/", .qwen),
        ("@augmentcode/auggie", .auggie),
        ("@continuedev/cli", .continueDev),
        ("cline/cli", .cline),
        ("@kilocode/cli", .cline),
        ("opencode-ai", .opencode),
        ("@factory/cli", .droid),
        ("/bin/aider", .aider),
        ("aider.main", .aider),
        ("/bin/kimi", .kimi),
        ("kimi_cli", .kimi),
        ("openhands", .openhands),
        ("goose-ai", .goose)
    ]

    /// Decides whether one process is an agent. `path` is the executable path, `argv` its full command line.
    public static func match(path: String, argv: [String]) -> AgentProcessMatch? {
        let base = (path as NSString).lastPathComponent
        let lower = base.lowercased()

        // Claude Code's native binary is lowercase `claude`; the desktop app's own executable is `Claude`
        if base == "claude" {
            return AgentProcessMatch(kind: .claudeCode, workspaceHint: nil)
        }

        if let kind = nativeNames[lower] ?? nativeNames[nativePrefixName(lower)] {
            // Gemini.app and the Codex/OpenCode desktop apps capitalise their executable; only CLIs count
            if base != lower, path.contains(".app/Contents/MacOS/\(base)") { return nil }
            return AgentProcessMatch(kind: kind, workspaceHint: workspaceHint(kind: kind, argv: argv))
        }

        // Antigravity's older agent backend
        if lower.hasPrefix("language_server_macos"), path.contains("Antigravity") {
            return AgentProcessMatch(kind: .antigravity, workspaceHint: workspaceHint(kind: .antigravity, argv: argv))
        }

        if interpreters.contains(lower) || lower.hasPrefix("python3.") {
            let script = argv.dropFirst().prefix(4).joined(separator: " ")
            for marker in scriptMarkers where script.contains(marker.fragment) {
                return AgentProcessMatch(kind: marker.kind, workspaceHint: nil)
            }
            // `node /usr/local/bin/claude`, `bun …/bin/codex`: a script named after the agent
            if let first = argv.dropFirst().first(where: { !$0.hasPrefix("-") }) {
                let scriptName = (first as NSString).lastPathComponent.lowercased()
                if scriptName == "claude" { return AgentProcessMatch(kind: .claudeCode, workspaceHint: nil) }
                if let kind = nativeNames[scriptName] { return AgentProcessMatch(kind: kind, workspaceHint: nil) }
            }
        }
        return nil
    }

    /// `codex-aarch64-apple-darwin` and similar per-platform builds
    private static func nativePrefixName(_ lower: String) -> String {
        guard let dash = lower.firstIndex(of: "-") else { return lower }
        let head = String(lower[..<dash])
        return ["codex", "opencode", "goose", "crush"].contains(head) ? head : lower
    }

    private static func workspaceHint(kind: AgentKind, argv: [String]) -> String? {
        guard kind == .antigravity else { return nil }
        return flagValue(in: argv, names: ["--add-dir"])
    }

    /// Value of `--app_data_dir` or `--app-data-dir` on Antigravity's command line ("antigravity", "antigravity-acp" …)
    public static func antigravityDataDir(argv: [String]) -> String? {
        flagValue(in: argv, names: ["--app_data_dir", "--app-data-dir"])
    }

    /// Value of `--gemini-dir` on Antigravity's command line (set by ACP harnesses such as T3 Code)
    public static func antigravityGeminiDir(argv: [String]) -> String? {
        flagValue(in: argv, names: ["--gemini-dir", "--gemini_dir"])
    }

    /// Resolves where an Antigravity process stores its conversation databases (`<gemini-dir>/<app-data-dir>/conversations`)
    public static func antigravityConversationsDir(argv: [String], home: String) -> String {
        let dataDir = antigravityDataDir(argv: argv) ?? "antigravity"
        if dataDir.hasPrefix("/") {
            return trimTrailingSlash(dataDir) + "/conversations"
        }
        let geminiRoot = antigravityGeminiDir(argv: argv).map(trimTrailingSlash)
            ?? "\(trimTrailingSlash(home))/.gemini"
        return "\(geminiRoot)/\(dataDir)/conversations"
    }

    /// Encodes a working directory the way Claude Code names `~/.claude/projects/<encoded>`
    public static func claudeProjectDirName(for cwd: String) -> String? {
        let trimmed = trimTrailingSlash(cwd)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.map { ($0.isASCII && ($0.isLetter || $0.isNumber)) ? $0 : "-" })
    }

    /// Claude Code config root for a process, honoring `CLAUDE_CONFIG_DIR` when set by a harness
    public static func claudeConfigDir(env: [String: String], home: String) -> String {
        if let custom = env["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            return trimTrailingSlash(custom)
        }
        return "\(trimTrailingSlash(home))/.claude"
    }

    /// Codex home root for a process, honoring `CODEX_HOME` when set by a harness
    public static func codexHomeDir(env: [String: String], home: String) -> String {
        if let custom = env["CODEX_HOME"], !custom.isEmpty {
            return trimTrailingSlash(custom)
        }
        return "\(trimTrailingSlash(home))/.codex"
    }

    private static func flagValue(in argv: [String], names: [String]) -> String? {
        for (index, arg) in argv.enumerated() {
            for name in names {
                let prefix = name + "="
                if arg.hasPrefix(prefix) {
                    let value = String(arg.dropFirst(prefix.count))
                    if !value.isEmpty { return value }
                }
                if arg == name, index + 1 < argv.count {
                    let next = argv[index + 1]
                    if !next.isEmpty, !next.hasPrefix("-") { return next }
                }
            }
        }
        return nil
    }

    private static func trimTrailingSlash(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    // MARK: - Host apps

    /// Turns the executable path of an ancestor process into the app that hosts the agent, or nil when
    /// the path is not an app the user would recognise (shells, launchd, helpers of the agent itself)
    public static func hostName(forAncestorPath path: String) -> String? {
        guard let range = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app") : nil) else {
            return nil
        }
        let bundlePath = String(path[..<range.lowerBound])
        let bundle = (bundlePath as NSString).lastPathComponent
        switch bundle {
        case "Visual Studio Code": return "VS Code"
        case "Visual Studio Code - Insiders": return "VS Code Insiders"
        case "Antigravity IDE", "Antigravity": return "Antigravity"
        case "Claude": return "Claude app"
        case "claude": return nil // Claude Code's own native bundle
        case "iTerm", "iTerm2": return "iTerm"
        case "Utilities": return nil
        default:
            if bundle.contains("Helper") { return nil }
            return bundle
        }
    }

    /// Claude Code names its host in the session file; this reads that when the process tree does not say
    public static func hostName(forClaudeEntrypoint entrypoint: String?) -> String? {
        guard let entrypoint else { return nil }
        switch entrypoint {
        case "claude-vscode": return "VS Code"
        case "claude-desktop": return "Claude app"
        case "claude-jetbrains", "jetbrains": return "JetBrains"
        case "cli": return "Terminal"
        case "sdk-ts", "sdk-py", "sdk-cli": return "Agent SDK"
        default: return nil
        }
    }

    // MARK: - Status files

    /// What Claude Code writes to `~/.claude/sessions/<pid>.json`
    public struct ClaudeSessionFile: Equatable, Sendable {
        public let pid: Int32
        public let activity: AgentActivity?
        public let name: String?
        public let cwd: String?
        public let entrypoint: String?
        public let statusChangedAt: Date?
    }

    public static func parseClaudeSession(_ data: Data) -> ClaudeSessionFile? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (object["pid"] as? NSNumber)?.int32Value else { return nil }
        let status = object["status"] as? String
        let changedMillis = (object["statusUpdatedAt"] as? NSNumber)?.doubleValue
        return ClaudeSessionFile(
            pid: pid,
            activity: status.flatMap(AgentActivity.parse),
            name: (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            cwd: object["cwd"] as? String,
            entrypoint: object["entrypoint"] as? String,
            statusChangedAt: changedMillis.map { Date(timeIntervalSince1970: $0 / 1000) }
        )
    }

    /// A report written by `sumbul-agent` from any tool's hooks to `~/.sumbul/agents/<id>.json`
    public struct HookReport: Equatable, Sendable {
        public let id: String
        public let kind: AgentKind
        public let agentName: String
        public let activity: AgentActivity
        public let pid: Int32?
        public let cwd: String?
        public let title: String?
        public let updatedAt: Date
    }

    public static func parseHookReport(_ data: Data, id: String) -> HookReport? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let agent = object["agent"] as? String, !agent.isEmpty,
              let status = object["status"] as? String,
              let activity = AgentActivity.parse(status) else { return nil }
        let pid = (object["pid"] as? NSNumber)?.int32Value ?? (object["pid"] as? String).flatMap { Int32($0) }
        let updated = (object["updatedAt"] as? NSNumber)?.doubleValue
            ?? (object["updatedAt"] as? String).flatMap { Double($0) }
        let kind = AgentKind.fromAlias(agent)
        return HookReport(
            id: id,
            kind: kind,
            agentName: kind == .custom ? agent : kind.displayName,
            activity: activity,
            pid: pid.flatMap { $0 > 1 ? $0 : nil },
            cwd: (object["cwd"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            title: (object["title"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            updatedAt: updated.map { Date(timeIntervalSince1970: $0 > 10_000_000_000 ? $0 / 1000 : $0) } ?? .distantPast
        )
    }

    /// How long a hook report is trusted without a fresh write. A "working" report that is never followed
    /// by "idle" (the tool crashed, the hook was skipped) falls back to idle, and an idle one expires.
    public static func effectiveActivity(of report: HookReport, now: Date) -> AgentActivity? {
        let age = now.timeIntervalSince(report.updatedAt)
        switch report.activity {
        case .working, .waiting:
            return age < 15 * 60 ? report.activity : (age < 30 * 60 ? .idle : nil)
        case .idle:
            return age < 30 * 60 ? .idle : nil
        }
    }

    // MARK: - CPU heuristic

    /// CPU share (in percent of one core) of a process tree that counts towards busy. Idle agents measured
    /// on 2026-11-13 sat at 0-2 % with single samples up to ~3 % (timers, file watchers).
    public static let busyCPUThreshold: Double = 3.0
    /// One sample this high is busy on its own: streaming output or a tool call
    public static let burstCPUThreshold: Double = 6.0

    /// Busy when CPU stays above the threshold for two scans in a row, or bursts once. Agents whose
    /// conversation log is watched (Codex, Gemini CLI, Antigravity) only fall back on CPU, at twice the bar,
    /// so their background indexing does not read as work.
    public static func cpuMeansBusy(cpu: Double, previousSampleWasAbove: Bool, hasLogSignal: Bool = false) -> Bool {
        let scale = hasLogSignal ? 2.0 : 1.0
        return cpu >= burstCPUThreshold * scale || (cpu >= busyCPUThreshold * scale && previousSampleWasAbove)
    }

    /// Agents whose own conversation log shows when they write
    public static func hasLogSignal(_ kind: AgentKind) -> Bool {
        kind == .codex || kind == .gemini || kind == .antigravity
    }
    /// How long an agent stays "working" after its CPU drops, so waiting on the model does not flicker to idle
    public static let busyHoldSeconds: TimeInterval = 8

    /// Files whose modification time reflects real agent writes (skips dotfiles and SQLite `-shm` indexes,
    /// which are touched in bulk on open/checkpoint and would crowd out active `.db-wal` / `.db` files)
    public static func isTrackableLogFile(_ name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }
        let lower = name.lowercased()
        return !lower.hasSuffix("-shm") && !lower.hasSuffix(".lock") && !lower.hasSuffix(".tmp")
    }

    /// Normalizes a log path to its conversation stem so `<id>.db` and `<id>.db-wal` count as one active conversation
    public static func logConversationKey(forPath path: String) -> String {
        let lower = path.lowercased()
        for suffix in [".db-wal", ".db-journal", ".db"] where lower.hasSuffix(suffix) {
            return String(path.dropLast(suffix.count))
        }
        return path
    }

    /// One candidate agent process competing for log-activity attribution inside a shared (or isolated) log directory
    public struct LogBusyCandidate: Equatable, Sendable {
        public let index: Int
        public let cpu: Double
        public let wasHolding: Bool

        public init(index: Int, cpu: Double, wasHolding: Bool) {
            self.index = index
            self.cpu = cpu
            self.wasHolding = wasHolding
        }
    }

    /// Picks which candidate sessions in one log bucket should hold the `.log` busy mark when
    /// `activeConversations` distinct conversations in that bucket were written recently.
    public static func selectLogBusyIndices(
        candidates: [LogBusyCandidate],
        activeConversations: Int
    ) -> Set<Int> {
        guard activeConversations > 0, !candidates.isEmpty else { return [] }
        let count = min(activeConversations, candidates.count)
        if count == candidates.count {
            return Set(candidates.map(\.index))
        }
        if count == 1,
           let busiest = candidates.max(by: { lhs, rhs in
               if lhs.cpu != rhs.cpu { return lhs.cpu < rhs.cpu }
               if lhs.wasHolding != rhs.wasHolding { return !lhs.wasHolding && rhs.wasHolding }
               return lhs.index > rhs.index
           }) {
            if !busiest.wasHolding,
               let holder = candidates.first(where: { $0.wasHolding && $0.cpu >= busiest.cpu * 0.5 }) {
                return [holder.index]
            }
            return [busiest.index]
        }
        let ranked = candidates.sorted { lhs, rhs in
            if lhs.cpu != rhs.cpu { return lhs.cpu > rhs.cpu }
            if lhs.wasHolding != rhs.wasHolding { return lhs.wasHolding && !rhs.wasHolding }
            return lhs.index < rhs.index
        }
        return Set(ranked.prefix(count).map(\.index))
    }

    /// Folder name shown for a working directory ("~" for the home folder)
    public static func workspaceName(_ path: String?) -> String? {
        guard let path, !path.isEmpty, path != "/" else { return nil }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        if trimmed == NSHomeDirectory() { return "~" }
        if trimmed.hasPrefix("file://") {
            return URL(string: trimmed).map { $0.lastPathComponent }
        }
        return (trimmed as NSString).lastPathComponent
    }
}
