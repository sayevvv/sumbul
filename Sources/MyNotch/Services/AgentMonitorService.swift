import AppKit
import Combine
import Foundation

/// Knows which AI coding agents are running and what they are doing, for the Agents tab and the collapsed pill.
/// Scans run on a background queue; the main thread only receives a list when it actually changed.
@MainActor
public final class AgentMonitorService: ObservableObject {
    public static let shared = AgentMonitorService()

    public static let scanningEnabledKey = "MyNotch.Agents.isScanningEnabled"

    @Published public private(set) var sessions: [AgentSession] = []
    /// Agent that just finished a turn, shown as "Done" on the collapsed pill for a few seconds
    @Published public private(set) var justFinished: AgentSession?
    /// Master privacy toggle for AI agent process scanning & `~/.sumbul/bin/sumbul-agent` hook installation.
    @Published public var isScanningEnabled: Bool {
        didSet {
            guard !isInitializing else { return }
            defaults.set(isScanningEnabled, forKey: Self.scanningEnabledKey)
            reconcileScanningState()
        }
    }
    /// Reflects whether `~/.sumbul` currently exists on disk (for Settings → Privacy & Storage).
    @Published public private(set) var sumbulDirectoryExists: Bool = false

    public var workingCount: Int { sessions.filter { $0.activity == .working }.count }
    public var waitingCount: Int { sessions.filter { $0.activity == .waiting }.count }

    /// What the pill beside the collapsed notch shows; nil hides it. An agent waiting for the user comes first,
    /// then a few seconds of "done" for one that just finished (even while others keep working), then work.
    public var pillSession: AgentSession? {
        sessions.first(where: { $0.activity == .waiting })
            ?? justFinished
            ?? sessions.first(where: { $0.activity == .working })
    }

    public nonisolated static var defaultSumbulDirectoryURL: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(".sumbul", isDirectory: true)
    }

    public static var hookScriptPath: String {
        defaultSumbulDirectoryURL.appendingPathComponent("bin/sumbul-agent").path
    }

    public let sumbulDirectoryURL: URL
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "com.limraymond.sumbul.agents", qos: .utility)
    private let scanner = AgentScanner()
    private var timer: Timer?
    private var currentInterval: TimeInterval = 0
    private var scanInFlight = false
    private var isModuleEnabled = false
    private var isTabActive = false
    private var isInitializing = true
    private var finishedClearWork: DispatchWorkItem?
    /// Last state change per session id, kept across scans so "Working · 3m" counts from the real start
    private var since: [String: (activity: AgentActivity, date: Date)] = [:]

    public init(
        defaults: UserDefaults = .standard,
        sumbulDirectoryURL: URL = AgentMonitorService.defaultSumbulDirectoryURL
    ) {
        self.defaults = defaults
        self.sumbulDirectoryURL = sumbulDirectoryURL
        self.isScanningEnabled = defaults.object(forKey: Self.scanningEnabledKey) as? Bool ?? true
        self.isInitializing = false
        refreshSumbulDirectoryState()
    }

    // MARK: - Lifecycle

    /// Agents are watched while the module is on and scanning is enabled, also when the notch is closed
    /// (that is what the pill is for); the open tab only scans faster.
    public func applyLifecycleState(isModuleEnabled: Bool, isTabActive: Bool) {
        self.isModuleEnabled = isModuleEnabled
        self.isTabActive = isTabActive
        reconcileScanningState()
    }

    private func reconcileScanningState() {
        guard isModuleEnabled && isScanningEnabled else {
            timer?.invalidate()
            timer = nil
            currentInterval = 0
            if !sessions.isEmpty { sessions = [] }
            justFinished = nil
            finishedClearWork?.cancel()
            finishedClearWork = nil
            since.removeAll()
            let scanner = self.scanner
            queue.async { scanner.reset() }
            return
        }

        let interval: TimeInterval = isTabActive ? 1.5 : 2.5
        guard interval != currentInterval else { return }
        currentInterval = interval
        timer?.invalidate()
        let newTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.requestScan() }
        }
        newTimer.tolerance = interval * 0.25
        timer = newTimer
        installHookScriptIfNeeded()
        requestScan()
    }

    public func requestScan() {
        guard isModuleEnabled, isScanningEnabled, !scanInFlight else { return }
        scanInFlight = true
        let scanner = self.scanner
        queue.async { [weak self] in
            let result = scanner.scan()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scanInFlight = false
                    guard self.isModuleEnabled, self.isScanningEnabled else { return }
                    self.apply(result)
                }
            }
        }
    }

    public func refreshSumbulDirectoryState() {
        let exists = FileManager.default.fileExists(atPath: sumbulDirectoryURL.path)
        if sumbulDirectoryExists != exists {
            sumbulDirectoryExists = exists
        }
    }

    /// Removes `~/.sumbul` (hook helper + agent status files) and disables agent scanning
    /// so the folder is not immediately recreated behind the user's back.
    @discardableResult
    public func removeSumbulDirectory() throws -> Bool {
        if isScanningEnabled {
            isScanningEnabled = false
        }
        let fm = FileManager.default
        let existed = fm.fileExists(atPath: sumbulDirectoryURL.path)
        if existed {
            try fm.removeItem(at: sumbulDirectoryURL)
        }
        refreshSumbulDirectoryState()
        return existed
    }

    private func apply(_ scanned: [AgentSession]) {
        let now = Date()
        var stamped: [AgentSession] = []
        var nextSince: [String: (activity: AgentActivity, date: Date)] = [:]
        for var session in scanned {
            if let previous = since[session.id], previous.activity == session.activity {
                session.since = previous.date
            }
            nextSince[session.id] = (session.activity, session.since)
            stamped.append(session)
        }

        // A session that went from working to idle (or quit) after a real stretch of work has just finished
        let previousByID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nextByID = Dictionary(stamped.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, old) in previousByID where old.activity == .working && now.timeIntervalSince(old.since) >= 3 {
            let next = nextByID[id]
            if next == nil || next?.activity == .idle {
                flashFinished(next ?? old)
                break
            }
        }

        since = nextSince
        if stamped != sessions {
            sessions = stamped
        }
    }

    private func flashFinished(_ session: AgentSession) {
        var done = session
        done.activity = .idle
        justFinished = done
        finishedClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.justFinished = nil }
        }
        finishedClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    #if DEBUG
    /// Test-only: shows a fixed list without scanning, so views can be rendered with known data
    func injectForTesting(_ sessions: [AgentSession], finished: AgentSession? = nil) {
        isModuleEnabled = false
        self.sessions = sessions
        justFinished = finished
    }
    #endif

    // MARK: - Actions

    /// Brings the app hosting the agent forward (VS Code window, Terminal, the Claude app …)
    public func focusHost(of session: AgentSession) {
        let apps = NSWorkspace.shared.runningApplications
        if let bundlePath = session.hostBundlePath,
           let app = apps.first(where: { $0.bundleURL?.path == bundlePath }) {
            app.activate()
            return
        }
        if let host = session.host,
           let app = apps.first(where: { $0.localizedName == host || $0.bundleURL?.deletingPathExtension().lastPathComponent == host }) {
            app.activate()
        }
    }

    // MARK: - Hook helper

    /// `~/.sumbul/bin/sumbul-agent`: the one command any tool's hooks call to report what its agent is doing
    public func installHookScriptIfNeeded() {
        guard isScanningEnabled else { return }
        let baseDir = sumbulDirectoryURL
        let path = baseDir.appendingPathComponent("bin/sumbul-agent").path
        let agentsDir = baseDir.appendingPathComponent("agents").path
        let script = Self.hookScript
        queue.async { [weak self] in
            let fileManager = FileManager.default
            if let existing = fileManager.contents(atPath: path), existing == Data(script.utf8) {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.refreshSumbulDirectoryState() }
                }
                return
            }
            let folder = (path as NSString).deletingLastPathComponent
            try? fileManager.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? fileManager.createDirectory(atPath: agentsDir, withIntermediateDirectories: true)
            guard fileManager.createFile(atPath: path, contents: Data(script.utf8)) else { return }
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.refreshSumbulDirectoryState() }
            }
        }
    }

    /// Plain POSIX sh so it runs from any hook runner; it never blocks the tool for more than a second
    nonisolated static let hookScript = #"""
    #!/bin/sh
    # sumbul-agent: tells Sumbul what an AI agent is doing. Installed and updated by Sumbul.
    #   sumbul-agent <working|waiting|idle|end|auto> [--agent NAME] [--title TEXT] [--session ID] [--pid PID]
    # "auto" reads the hook event from the JSON a tool passes on stdin or as the last argument
    # (Claude Code, Codex notify, Gemini CLI, Cursor, Copilot, Windsurf, Kiro, Cline …).
    # Hooks must stay silent: a tool may show anything written to stderr to the user
    exec 2>/dev/null
    status="${1:-auto}"
    [ $# -gt 0 ] && shift
    agent="${SUMBUL_AGENT:-}"; title=""; session=""; payload=""; pid=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --agent) agent="$2"; shift 2 ;;
        --agent=*) agent="${1#*=}"; shift ;;
        --title) title="$2"; shift 2 ;;
        --title=*) title="${1#*=}"; shift ;;
        --session) session="$2"; shift 2 ;;
        --session=*) session="${1#*=}"; shift ;;
        --pid) pid="$2"; shift 2 ;;
        --pid=*) pid="${1#*=}"; shift ;;
        \{*) payload="$1"; shift ;;
        *) shift ;;
      esac
    done
    dir="$HOME/.sumbul/agents"
    mkdir -p "$dir" 2>/dev/null || exit 0
    if [ -z "$payload" ] && [ ! -t 0 ]; then
      tmp="$dir/.in.$$"
      head -c 65536 <&0 >"$tmp" 2>/dev/null &
      reader=$!
      ( sleep 1; kill "$reader" 2>/dev/null ) >/dev/null 2>&1 &
      killer=$!
      wait "$reader" 2>/dev/null
      kill "$killer" 2>/dev/null
      payload="$(cat "$tmp" 2>/dev/null)"
      rm -f "$tmp"
    fi
    field() {
      printf '%s' "$payload" | tr '\n' ' ' | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
    }
    if [ -n "$payload" ]; then
      [ -z "$session" ] && session="$(field session_id)"
      [ -z "$session" ] && session="$(field sessionId)"
      [ -z "$session" ] && session="$(field conversation_id)"
      [ -z "$session" ] && session="$(field thread-id)"
      [ -z "$session" ] && session="$(field thread_id)"
      cwd="$(field cwd)"
      [ -z "$cwd" ] && cwd="$(field workspace_root)"
      event="$(field hook_event_name)"
      [ -z "$event" ] && event="$(field hookEventName)"
      [ -z "$event" ] && event="$(field type)"
    fi
    [ -z "$cwd" ] && cwd="$PWD"
    if [ "$status" = "auto" ]; then
      case "$event" in
        UserPromptSubmit|PreToolUse|PostToolUse|SubagentStart|BeforeAgent|BeforeTool|AfterTool|BeforeModel|beforeSubmitPrompt|beforeShellExecution|beforeMCPExecution|beforeReadFile|afterFileEdit|pre_user_prompt|pre_run_command|pre_write_code|userPromptSubmitted|preToolUse|postToolUse) status=working ;;
        Notification|PermissionRequest|permission_request) status=waiting ;;
        SessionEnd|sessionEnd) status=end ;;
        Stop|SubagentStop|AfterAgent|stop|agent-turn-complete|post_cascade_response|SessionStart|sessionStart) status=idle ;;
        *) status=working ;;
      esac
    fi
    # The tool that ran this hook: the first parent that is not a shell (unless --pid names it)
    explicit_pid="$pid"
    [ -z "$pid" ] && pid=$PPID
    i=0
    [ -n "$explicit_pid" ] && i=6
    while [ "$i" -lt 6 ] && [ "$pid" -gt 1 ] 2>/dev/null; do
      name="$(ps -o comm= -p "$pid" 2>/dev/null)"
      name="${name##*/}"
      case "$name" in
        sh|bash|zsh|dash|fish|env|-sh|-bash|-zsh|timeout|xargs) pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"; i=$((i + 1)) ;;
        *) break ;;
      esac
    done
    [ -z "$agent" ] && agent="$(ps -o comm= -p "$pid" 2>/dev/null)" && agent="${agent##*/}"
    [ -z "$agent" ] && agent="agent"
    key="$(printf '%s-%s' "$agent" "${session:-$pid}" | tr -c 'A-Za-z0-9._-' '_' | cut -c1-120)"
    file="$dir/$key.json"
    if [ "$status" = "end" ]; then
      rm -f "$file"
      exit 0
    fi
    esc() { printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g'; }
    printf '{"agent":"%s","status":"%s","pid":%s,"session":"%s","cwd":"%s","title":"%s","updatedAt":%s}\n' \
      "$(esc "$agent")" "$(esc "$status")" "${pid:-0}" "$(esc "$session")" "$(esc "$cwd")" "$(esc "$title")" "$(date +%s)" >"$file.tmp" \
      && mv -f "$file.tmp" "$file"
    exit 0
    """#

    // MARK: - Diagnostics

    /// `Sumbul --dump-agents [--home DIR]`: prints what the scanner sees and exits, for bug reports and tests.
    /// `--home` reads the agents' files from another folder.
    nonisolated public static func dumpToStandardOutput(samples: Int = 3) {
        let arguments = CommandLine.arguments
        let home = arguments.firstIndex(of: "--home").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        let scanner = AgentScanner(home: home ?? NSHomeDirectory())
        var last: [AgentSession] = []
        for index in 0..<max(1, samples) {
            last = scanner.scan()
            if index < samples - 1 { Thread.sleep(forTimeInterval: 1.2) }
        }
        if last.isEmpty {
            print("No AI agents detected.")
        }
        for session in last {
            let parts = [
                session.activity.label.uppercased(),
                session.name,
                session.title.map { "“\($0)”" },
                session.workspace.map { "in \($0)" },
                session.host.map { "via \($0)" },
                session.pid.map { "pid \($0)" },
                "[\(session.source.rawValue)]"
            ].compactMap { $0 }
            print(parts.joined(separator: "  "))
        }
    }
}
