import Foundation
import Testing
@testable import MyNotch

@Suite("Agent process matching")
struct AgentMatchingTests {
    @Test("Claude Code CLI, VS Code and Claude app builds are agents; the Claude desktop app is not")
    func claude() {
        #expect(AgentCatalog.match(path: "/Users/me/Library/Application Support/Claude/claude-code/2.1.321/abc/claude.app/Contents/MacOS/claude", argv: [])?.kind == .claudeCode)
        #expect(AgentCatalog.match(path: "/Users/me/.vscode/extensions/anthropic.claude-code-2.1.314-darwin-arm64/resources/native-binary/claude", argv: [])?.kind == .claudeCode)
        #expect(AgentCatalog.match(path: "/Users/me/.local/bin/claude", argv: ["claude"])?.kind == .claudeCode)
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/node", argv: ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"])?.kind == .claudeCode)
        #expect(AgentCatalog.match(path: "/Applications/Claude.app/Contents/MacOS/Claude", argv: []) == nil)
        #expect(AgentCatalog.match(path: "/Applications/Claude.app/Contents/Helpers/disclaimer", argv: []) == nil)
    }

    @Test("Codex CLI and the Codex app's agent binary match; the Codex app shell does not")
    func codex() {
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/codex", argv: ["codex"])?.kind == .codex)
        #expect(AgentCatalog.match(path: "/x/node_modules/@openai/codex/vendor/aarch64-apple-darwin/codex/codex-aarch64-apple-darwin", argv: [])?.kind == .codex)
        #expect(AgentCatalog.match(path: "/usr/local/bin/node", argv: ["node", "/usr/local/lib/node_modules/@openai/codex/bin/codex.js"])?.kind == .codex)
        #expect(AgentCatalog.match(path: "/Applications/Codex.app/Contents/Resources/codex", argv: ["codex", "app-server"])?.kind == .codex)
        #expect(AgentCatalog.match(path: "/Applications/Codex.app/Contents/MacOS/Codex", argv: []) == nil)
    }

    @Test("Antigravity agents carry their workspace from --add-dir and resolve isolated ACP dirs")
    func antigravity() {
        let argv = ["/Users/me/.gemini/bin/agy", "--hub", "--hub-port=56159", "--app_data_dir=antigravity", "--add-dir=/Users/me/DEV/SQUAD"]
        let match = AgentCatalog.match(path: "/Users/me/.gemini/bin/agy", argv: argv)
        #expect(match?.kind == .antigravity)
        #expect(match?.workspaceHint == "/Users/me/DEV/SQUAD")
        #expect(AgentCatalog.antigravityDataDir(argv: argv) == "antigravity")
        #expect(AgentCatalog.antigravityConversationsDir(argv: argv, home: "/Users/me") == "/Users/me/.gemini/antigravity/conversations")

        // T3 Code / ACP harness invocation with isolated --gemini-dir and hyphenated --app-data-dir
        let acpArgv = [
            "/Users/me/.local/bin/agy", "acp",
            "--gemini-dir", "/Users/me/.t3/userdata/providers/antigravity/abc123",
            "--app-data-dir", "antigravity-acp"
        ]
        #expect(AgentCatalog.match(path: "/Users/me/.local/bin/agy", argv: acpArgv)?.kind == .antigravity)
        #expect(AgentCatalog.antigravityGeminiDir(argv: acpArgv) == "/Users/me/.t3/userdata/providers/antigravity/abc123")
        #expect(AgentCatalog.antigravityDataDir(argv: acpArgv) == "antigravity-acp")
        #expect(
            AgentCatalog.antigravityConversationsDir(argv: acpArgv, home: "/Users/me")
                == "/Users/me/.t3/userdata/providers/antigravity/abc123/antigravity-acp/conversations"
        )

        // Equals-separated ACP flags and trailing slashes
        let acpEquals = ["/Users/me/.local/bin/agy", "acp", "--gemini-dir=/tmp/g/", "--app-data-dir=custom"]
        #expect(AgentCatalog.antigravityConversationsDir(argv: acpEquals, home: "/Users/me") == "/tmp/g/custom/conversations")

        #expect(AgentCatalog.match(path: "/Applications/Antigravity.app/Contents/Resources/app/extensions/antigravity/bin/language_server_macos_arm", argv: [])?.kind == .antigravity)
        #expect(AgentCatalog.match(path: "/Applications/Antigravity IDE.app/Contents/MacOS/Electron", argv: []) == nil)
    }

    @Test("Gemini CLI matches through node, the Gemini app does not")
    func gemini() {
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/node", argv: ["node", "/opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js"])?.kind == .gemini)
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/node", argv: ["node", "/opt/homebrew/bin/gemini"])?.kind == .gemini)
        #expect(AgentCatalog.match(path: "/Applications/Gemini.app/Contents/MacOS/Gemini", argv: []) == nil)
    }

    @Test("Copilot, Cursor Agent, OpenCode and other CLIs")
    func others() {
        #expect(AgentCatalog.match(path: "/Applications/Visual Studio Code.app/Contents/Resources/app/node_modules.asar.unpacked/@github/copilot-sdk-darwin-arm64/prebuilds/darwin-arm64/copilot-runtime", argv: [])?.kind == .copilot)
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/node", argv: ["node", "/opt/homebrew/lib/node_modules/@github/copilot/index.js"])?.kind == .copilot)
        #expect(AgentCatalog.match(path: "/Users/me/.local/bin/cursor-agent", argv: [])?.kind == .cursor)
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/opencode", argv: [])?.kind == .opencode)
        #expect(AgentCatalog.match(path: "/Applications/OpenCode.app/Contents/MacOS/OpenCode", argv: []) == nil)
        #expect(AgentCatalog.match(path: "/Users/me/.local/bin/python3.12", argv: ["python3", "/Users/me/.local/bin/aider"])?.kind == .aider)
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/node", argv: ["node", "/x/@sourcegraph/amp/dist/main.js"])?.kind == .amp)
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/goose", argv: [])?.kind == .goose)
        #expect(AgentCatalog.match(path: "/Users/me/.factory/bin/droid", argv: [])?.kind == .droid)
    }

    @Test("Ordinary processes are never agents")
    func ordinary() {
        #expect(AgentCatalog.match(path: "/opt/homebrew/bin/node", argv: ["node", "server.js"]) == nil)
        #expect(AgentCatalog.match(path: "/usr/bin/python3", argv: ["python3", "-m", "http.server"]) == nil)
        #expect(AgentCatalog.match(path: "/bin/zsh", argv: ["-zsh"]) == nil)
        #expect(AgentCatalog.match(path: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron", argv: []) == nil)
    }
}

@Suite("Host apps")
struct AgentHostTests {
    @Test func hostFromAncestorPath() {
        #expect(AgentCatalog.hostName(forAncestorPath: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)") == "VS Code")
        #expect(AgentCatalog.hostName(forAncestorPath: "/Applications/Antigravity IDE.app/Contents/Frameworks/Antigravity IDE Helper (Plugin).app/Contents/MacOS/Antigravity IDE Helper (Plugin)") == "Antigravity")
        #expect(AgentCatalog.hostName(forAncestorPath: "/Applications/Claude.app/Contents/Helpers/disclaimer") == "Claude app")
        #expect(AgentCatalog.hostName(forAncestorPath: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal") == "Terminal")
        #expect(AgentCatalog.hostName(forAncestorPath: "/Applications/Ghostty.app/Contents/MacOS/ghostty") == "Ghostty")
        #expect(AgentCatalog.hostName(forAncestorPath: "/bin/zsh") == nil)
        #expect(AgentCatalog.hostName(forAncestorPath: "/Users/me/Library/Application Support/Claude/claude-code/2.1/x/claude.app/Contents/MacOS/claude") == nil)
    }

    @Test func claudeEntrypoints() {
        #expect(AgentCatalog.hostName(forClaudeEntrypoint: "claude-vscode") == "VS Code")
        #expect(AgentCatalog.hostName(forClaudeEntrypoint: "claude-desktop") == "Claude app")
        #expect(AgentCatalog.hostName(forClaudeEntrypoint: "cli") == "Terminal")
        #expect(AgentCatalog.hostName(forClaudeEntrypoint: nil) == nil)
    }

    @Test func workspaceNames() {
        #expect(AgentCatalog.workspaceName("/Users/me/DEV/mynotch") == "mynotch")
        #expect(AgentCatalog.workspaceName("/Users/me/DEV/mynotch/") == "mynotch")
        #expect(AgentCatalog.workspaceName(NSHomeDirectory()) == "~")
        #expect(AgentCatalog.workspaceName("file:///Users/me/DEV/SUPERAPP") == "SUPERAPP")
        #expect(AgentCatalog.workspaceName("/") == nil)
        #expect(AgentCatalog.workspaceName(nil) == nil)
    }
}

@Suite("Status files and hook reports")
struct AgentStatusTests {
    @Test("Claude Code session file: busy, idle and unknown states")
    func claudeSessionFile() throws {
        let busy = Data(#"{"pid":4039,"sessionId":"x","cwd":"/Users/me/DEV/mynotch","status":"busy","name":"Agent detection","entrypoint":"claude-desktop","statusUpdatedAt":1794543322225}"#.utf8)
        let parsed = try #require(AgentCatalog.parseClaudeSession(busy))
        #expect(parsed.pid == 4039)
        #expect(parsed.activity == .working)
        #expect(parsed.name == "Agent detection")
        #expect(parsed.cwd == "/Users/me/DEV/mynotch")
        #expect(parsed.entrypoint == "claude-desktop")

        let idle = Data(#"{"pid":12,"status":"idle"}"#.utf8)
        #expect(AgentCatalog.parseClaudeSession(idle)?.activity == .idle)

        let waiting = Data(#"{"pid":12,"status":"requires_action"}"#.utf8)
        #expect(AgentCatalog.parseClaudeSession(waiting)?.activity == .waiting)

        // Older versions without a status still identify the session; activity then comes from CPU
        let legacy = Data(#"{"pid":12,"name":""}"#.utf8)
        #expect(AgentCatalog.parseClaudeSession(legacy)?.activity == nil)
        #expect(AgentCatalog.parseClaudeSession(legacy)?.name == nil)
        #expect(AgentCatalog.parseClaudeSession(Data("not json".utf8)) == nil)
    }

    @Test("Hook reports name the agent, its state and when it was written")
    func hookReport() throws {
        let data = Data(#"{"agent":"cursor","status":"working","pid":321,"session":"s1","cwd":"/Users/me/app","title":"Fix login","updatedAt":1794543322}"#.utf8)
        let report = try #require(AgentCatalog.parseHookReport(data, id: "cursor-s1"))
        #expect(report.kind == .cursor)
        #expect(report.agentName == "Cursor")
        #expect(report.activity == .working)
        #expect(report.pid == 321)
        #expect(report.title == "Fix login")
        #expect(report.updatedAt == Date(timeIntervalSince1970: 1794543322))

        let custom = try #require(AgentCatalog.parseHookReport(Data(#"{"agent":"my-bot","status":"waiting","pid":0}"#.utf8), id: "b"))
        #expect(custom.kind == .custom)
        #expect(custom.agentName == "my-bot")
        #expect(custom.pid == nil)

        #expect(AgentCatalog.parseHookReport(Data(#"{"agent":"x","status":"dancing"}"#.utf8), id: "c") == nil)
        #expect(AgentCatalog.parseHookReport(Data(#"{"status":"working"}"#.utf8), id: "d") == nil)
    }

    @Test("Stale hook reports fall back to idle, then expire")
    func hookStaleness() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func report(_ activity: AgentActivity, age: TimeInterval) -> AgentCatalog.HookReport {
            AgentCatalog.HookReport(id: "a", kind: .codex, agentName: "Codex", activity: activity, pid: nil, cwd: nil, title: nil, updatedAt: now.addingTimeInterval(-age))
        }
        #expect(AgentCatalog.effectiveActivity(of: report(.working, age: 30), now: now) == .working)
        #expect(AgentCatalog.effectiveActivity(of: report(.waiting, age: 60), now: now) == .waiting)
        #expect(AgentCatalog.effectiveActivity(of: report(.working, age: 20 * 60), now: now) == .idle)
        #expect(AgentCatalog.effectiveActivity(of: report(.working, age: 40 * 60), now: now) == nil)
        #expect(AgentCatalog.effectiveActivity(of: report(.idle, age: 29 * 60), now: now) == .idle)
        #expect(AgentCatalog.effectiveActivity(of: report(.idle, age: 31 * 60), now: now) == nil)
    }

    @Test func statusWordsAndAliases() {
        #expect(AgentActivity.parse("BUSY") == .working)
        #expect(AgentActivity.parse("permission") == .waiting)
        #expect(AgentActivity.parse("done") == .idle)
        #expect(AgentActivity.parse("?") == nil)
        #expect(AgentKind.fromAlias("Claude-Code") == .claudeCode)
        #expect(AgentKind.fromAlias("cascade") == .windsurf)
        #expect(AgentKind.fromAlias("roo-code") == .cline)
        #expect(AgentKind.fromAlias("something") == .custom)
    }

    @Test("CPU: one quiet blip is idle, sustained or burst use is busy")
    func cpuHeuristic() {
        #expect(!AgentCatalog.cpuMeansBusy(cpu: 2.8, previousSampleWasAbove: true))
        #expect(!AgentCatalog.cpuMeansBusy(cpu: 3.5, previousSampleWasAbove: false))
        #expect(AgentCatalog.cpuMeansBusy(cpu: 3.5, previousSampleWasAbove: true))
        #expect(AgentCatalog.cpuMeansBusy(cpu: 12, previousSampleWasAbove: false))
        // Log-backed agents need twice the CPU before it counts
        #expect(!AgentCatalog.cpuMeansBusy(cpu: 8, previousSampleWasAbove: false, hasLogSignal: true))
        #expect(AgentCatalog.cpuMeansBusy(cpu: 13, previousSampleWasAbove: false, hasLogSignal: true))
        #expect(AgentCatalog.hasLogSignal(.antigravity))
        #expect(!AgentCatalog.hasLogSignal(.aider))
    }

    @Test("Harness env dirs and Claude project path encoding")
    func harnessDirsAndClaudeEncoding() {
        #expect(AgentCatalog.claudeProjectDirName(for: "/Users/mac/DEV/PERSONAL/mynotch") == "-Users-mac-DEV-PERSONAL-mynotch")
        #expect(AgentCatalog.claudeProjectDirName(for: "/Users/mac/DEV/SAMPINGAN.IO/") == "-Users-mac-DEV-SAMPINGAN-IO")
        #expect(AgentCatalog.claudeProjectDirName(for: "/Users/mac/.t3/worktrees/a_b") == "-Users-mac--t3-worktrees-a-b")
        #expect(AgentCatalog.claudeProjectDirName(for: "") == nil)

        #expect(AgentCatalog.claudeConfigDir(env: [:], home: "/Users/me") == "/Users/me/.claude")
        #expect(AgentCatalog.claudeConfigDir(env: ["CLAUDE_CONFIG_DIR": "/tmp/claude-custom/"], home: "/Users/me") == "/tmp/claude-custom")
        #expect(AgentCatalog.codexHomeDir(env: [:], home: "/Users/me") == "/Users/me/.codex")
        #expect(AgentCatalog.codexHomeDir(env: ["CODEX_HOME": "/tmp/codex-custom/"], home: "/Users/me") == "/tmp/codex-custom")
    }

    @Test("Log file filtering skips SQLite -shm files and collapses .db + .db-wal into one conversation")
    func logFileFilteringAndNormalization() {
        #expect(AgentCatalog.isTrackableLogFile("4f187215.db-wal"))
        #expect(AgentCatalog.isTrackableLogFile("4f187215.db"))
        #expect(AgentCatalog.isTrackableLogFile("rollout-2026.jsonl"))
        #expect(AgentCatalog.isTrackableLogFile("session.json"))
        #expect(!AgentCatalog.isTrackableLogFile("4f187215.db-shm"))
        #expect(!AgentCatalog.isTrackableLogFile(".DS_Store"))
        #expect(!AgentCatalog.isTrackableLogFile("state.lock"))
        #expect(!AgentCatalog.isTrackableLogFile("write.tmp"))

        let dbKey = AgentCatalog.logConversationKey(forPath: "/tmp/conversations/4f18.db")
        let walKey = AgentCatalog.logConversationKey(forPath: "/tmp/conversations/4f18.db-wal")
        let otherKey = AgentCatalog.logConversationKey(forPath: "/tmp/conversations/9a00.db-wal")
        #expect(dbKey == walKey)
        #expect(dbKey != otherKey)
    }

    @Test("Multi-agent log attribution handles isolated buckets, concurrent shared writes, and sticky single holders")
    func multiAgentLogAttribution() {
        // Isolated T3 Code agent wins even at 0% CPU
        let isolated = [AgentCatalog.LogBusyCandidate(index: 0, cpu: 0.0, wasHolding: false)]
        #expect(AgentCatalog.selectLogBusyIndices(candidates: isolated, activeConversations: 1) == [0])
        #expect(AgentCatalog.selectLogBusyIndices(candidates: isolated, activeConversations: 0).isEmpty)

        // Two concurrent agents in a shared folder both win when 2 distinct conversations are active
        let pair = [
            AgentCatalog.LogBusyCandidate(index: 0, cpu: 0.4, wasHolding: true),
            AgentCatalog.LogBusyCandidate(index: 1, cpu: 2.1, wasHolding: false)
        ]
        #expect(AgentCatalog.selectLogBusyIndices(candidates: pair, activeConversations: 2) == [0, 1])

        // Three agents sharing a folder with 2 active conversations: top 2 busiest win
        let trio = [
            AgentCatalog.LogBusyCandidate(index: 0, cpu: 0.2, wasHolding: false),
            AgentCatalog.LogBusyCandidate(index: 1, cpu: 1.8, wasHolding: true),
            AgentCatalog.LogBusyCandidate(index: 2, cpu: 4.5, wasHolding: false)
        ]
        #expect(AgentCatalog.selectLogBusyIndices(candidates: trio, activeConversations: 2) == [1, 2])

        // Single active conversation in a shared folder preserves sticky holder when CPU is within 50% of busiest
        let sticky = [
            AgentCatalog.LogBusyCandidate(index: 0, cpu: 0.8, wasHolding: true),
            AgentCatalog.LogBusyCandidate(index: 1, cpu: 1.2, wasHolding: false)
        ]
        #expect(AgentCatalog.selectLogBusyIndices(candidates: sticky, activeConversations: 1) == [0])

        // Single active conversation moves to the clearly busier window
        let moved = [
            AgentCatalog.LogBusyCandidate(index: 0, cpu: 0.2, wasHolding: true),
            AgentCatalog.LogBusyCandidate(index: 1, cpu: 3.0, wasHolding: false)
        ]
        #expect(AgentCatalog.selectLogBusyIndices(candidates: moved, activeConversations: 1) == [1])
    }
}

/// Runs the real `sumbul-agent` script against a throwaway HOME, the way a tool's hook would
@Suite("sumbul-agent hook script")
struct HookScriptTests {
    private func run(_ arguments: [String], stdin: String? = nil, home: URL) throws -> Int32 {
        let script = home.appendingPathComponent("sumbul-agent")
        if !FileManager.default.fileExists(atPath: script.path) {
            try AgentMonitorService.hookScript.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "\"$0\" \"$@\"", script.path] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        process.environment = environment
        process.currentDirectoryURL = home
        let input = Pipe()
        process.standardInput = input
        try process.run()
        if let stdin { input.fileHandleForWriting.write(Data(stdin.utf8)) }
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func reports(in home: URL) throws -> [String: AgentCatalog.HookReport] {
        let folder = home.appendingPathComponent(".sumbul/agents")
        var result: [String: AgentCatalog.HookReport] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".json") {
            let id = String(name.dropLast(5))
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            result[id] = AgentCatalog.parseHookReport(data, id: id)
        }
        return result
    }

    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("sumbul-hook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    @Test("Explicit states write, update and remove one report")
    func explicitStates() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        #expect(try run(["working", "--agent", "cursor", "--session", "abc", "--title", "Fix \"login\""], home: home) == 0)
        var all = try reports(in: home)
        let report = try #require(all["cursor-abc"])
        #expect(report.activity == .working)
        #expect(report.kind == .cursor)
        #expect(report.title == "Fix \"login\"")
        #expect(abs(report.updatedAt.timeIntervalSinceNow) < 30)

        #expect(try run(["waiting", "--agent", "cursor", "--session", "abc"], home: home) == 0)
        #expect(try reports(in: home)["cursor-abc"]?.activity == .waiting)

        #expect(try run(["end", "--agent", "cursor", "--session", "abc"], home: home) == 0)
        all = try reports(in: home)
        #expect(all.isEmpty)
    }

    @Test("auto reads Claude Code style hook JSON from stdin")
    func autoFromStdin() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let prompt = #"{"session_id":"s-42","cwd":"/Users/me/proj","hook_event_name":"UserPromptSubmit","prompt":"secret"}"#
        #expect(try run(["auto", "--agent", "claude"], stdin: prompt, home: home) == 0)
        let working = try #require(try reports(in: home)["claude-s-42"])
        #expect(working.activity == .working)
        #expect(working.cwd == "/Users/me/proj")

        let permission = #"{"session_id":"s-42","hook_event_name":"Notification","message":"Claude needs your permission"}"#
        #expect(try run(["auto", "--agent", "claude"], stdin: permission, home: home) == 0)
        #expect(try reports(in: home)["claude-s-42"]?.activity == .waiting)

        let stop = #"{"session_id":"s-42","hook_event_name":"Stop"}"#
        #expect(try run(["auto", "--agent", "claude"], stdin: stop, home: home) == 0)
        #expect(try reports(in: home)["claude-s-42"]?.activity == .idle)

        // The prompt text is never stored
        let raw = try String(contentsOf: home.appendingPathComponent(".sumbul/agents/claude-s-42.json"), encoding: .utf8)
        #expect(!raw.contains("secret"))
    }

    @Test("auto reads Codex notify JSON passed as the last argument")
    func autoFromCodexNotify() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let notify = #"{"type":"agent-turn-complete","thread-id":"t-9","turn-id":"1","cwd":"/Users/me/api"}"#
        #expect(try run(["auto", "--agent", "codex", notify], home: home) == 0)
        let report = try #require(try reports(in: home)["codex-t-9"])
        #expect(report.activity == .idle)
        #expect(report.kind == .codex)
        #expect(report.cwd == "/Users/me/api")
    }
}
