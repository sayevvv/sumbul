import Darwin
import Foundation

/// One agent the notch shows: a process, a chat log or a hook report, already merged
public struct AgentSession: Identifiable, Equatable, Sendable {
    public enum Source: String, Sendable {
        /// The agent's own status file (Claude Code)
        case statusFile
        /// A report from `sumbul-agent` in the tool's hooks
        case hook
        /// Writes to the agent's conversation log (Codex, Gemini CLI, Antigravity, Copilot Chat)
        case log
        /// Only the process and its CPU use
        case process
    }

    public let id: String
    public let kind: AgentKind
    public let name: String
    public let title: String?
    public let workspace: String?
    public let host: String?
    /// Bundle of the app hosting the agent, so a click can bring that window forward
    public let hostBundlePath: String?
    public let pid: Int32?
    public var activity: AgentActivity
    public let source: Source
    /// When `activity` last changed; set by the service, which remembers it between scans
    public var since: Date
}

/// Reads the process table and the agents' own files. Not thread safe: it lives on one serial queue.
final class AgentScanner: @unchecked Sendable {
    private struct ProcessEntry {
        let pid: pid_t
        let ppid: pid_t
        let path: String
        let startTime: UInt64
    }

    private struct ProcessKey: Hashable {
        let pid: pid_t
        let startTime: UInt64
    }

    private struct ClassifiedProcess {
        let match: AgentProcessMatch?
        let argv: [String]
        let env: [String: String]
    }

    private struct LogActivity {
        let exists: Bool
        let activeConversations: Int
    }

    private struct LogBucket {
        var activeConversations: Int
        var candidates: [(index: Int, cpu: Double)]
    }

    /// Only config-directory env vars needed to follow harness-isolated agent logs; secrets are never read or stored
    private static let trackedEnvKeys: Set<String> = ["CLAUDE_CONFIG_DIR", "CODEX_HOME"]

    /// The few most recently written files of a log folder. Only these are stat'ed on each scan; the full
    /// folder is listed again when it gains or loses a file, and every 30 s in case an old chat resumed.
    private struct RecentFiles {
        var folderModified: Date?
        var listedAt: Date
        var hot: [String]
    }

    private struct CachedFile<Value> {
        let modified: Date
        let value: Value
    }

    /// VS Code family apps that keep Copilot Chat / agent sessions in `workspaceStorage/*/chatSessions`
    private struct ChatHost {
        let supportFolder: String
        let bundleName: String
        let host: String
    }

    private static let chatHosts: [ChatHost] = [
        ChatHost(supportFolder: "Code", bundleName: "Visual Studio Code.app", host: "VS Code"),
        ChatHost(supportFolder: "Code - Insiders", bundleName: "Visual Studio Code - Insiders.app", host: "VS Code Insiders"),
        ChatHost(supportFolder: "VSCodium", bundleName: "VSCodium.app", host: "VSCodium"),
        ChatHost(supportFolder: "Cursor", bundleName: "Cursor.app", host: "Cursor"),
        ChatHost(supportFolder: "Windsurf", bundleName: "Windsurf.app", host: "Windsurf"),
        ChatHost(supportFolder: "Kiro", bundleName: "Kiro.app", host: "Kiro"),
        ChatHost(supportFolder: "Trae", bundleName: "Trae.app", host: "Trae")
    ]

    private let fileManager = FileManager.default
    private let home: String
    private let ticksToNanos: Double

    private var classified: [ProcessKey: ClassifiedProcess] = [:]
    private var processPaths: [ProcessKey: String] = [:]
    private var recentFiles: [String: RecentFiles] = [:]
    private var runningChatHosts: [ChatHost] = []
    private var runningChatHostsCheckedAt: Date = .distantPast
    private var previousCPU: [ProcessKey: UInt64] = [:]
    private var previousSampleNanos: UInt64 = 0
    private var busyUntil: [String: Date] = [:]
    /// Processes whose CPU was above the threshold in the previous scan; one sample alone can be a timer firing
    private var aboveThreshold = Set<String>()
    private var nextAboveThreshold = Set<String>()
    private var claudeFiles: [String: CachedFile<AgentCatalog.ClaudeSessionFile?>] = [:]
    private var workspaceNames: [String: String?] = [:]
    private var chatFileList: [String: [String]] = [:]
    private var chatFileListRefreshedAt: Date = .distantPast

    /// `home` is where the agents keep their files; only diagnostics pass another folder
    init(home: String = NSHomeDirectory()) {
        self.home = home
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        ticksToNanos = timebase.denom == 0 ? 1 : Double(timebase.numer) / Double(timebase.denom)
    }

    /// Drops every cache, used when the module is turned off
    func reset() {
        classified.removeAll()
        processPaths.removeAll()
        recentFiles.removeAll()
        runningChatHosts.removeAll()
        runningChatHostsCheckedAt = .distantPast
        previousCPU.removeAll()
        busyUntil.removeAll()
        aboveThreshold.removeAll()
        claudeFiles.removeAll()
        workspaceNames.removeAll()
        chatFileList.removeAll()
        chatFileListRefreshedAt = .distantPast
        previousSampleNanos = 0
    }

    // MARK: - Scan

    func scan(now: Date = Date()) -> [AgentSession] {
        let processes = readProcessTable()
        var byPID: [pid_t: ProcessEntry] = [:]
        var children: [pid_t: [pid_t]] = [:]
        for entry in processes {
            byPID[entry.pid] = entry
            children[entry.ppid, default: []].append(entry.pid)
        }

        // 1. Which processes are agents (classification is cached per pid + start time)
        var liveKeys = Set<ProcessKey>()
        var agentPIDs: [(entry: ProcessEntry, match: AgentProcessMatch, argv: [String], env: [String: String])] = []
        for entry in processes {
            let key = ProcessKey(pid: entry.pid, startTime: entry.startTime)
            liveKeys.insert(key)
            let result: ClassifiedProcess
            if let cached = classified[key] {
                result = cached
            } else {
                result = classify(entry)
                classified[key] = result
            }
            if let match = result.match {
                agentPIDs.append((entry, match, result.argv, result.env))
            }
        }
        classified = classified.filter { liveKeys.contains($0.key) }

        // A launcher and the agent it starts are one agent (npx → node → codex): keep the outermost
        let agentKinds = Dictionary(agentPIDs.map { ($0.entry.pid, $0.match.kind) }, uniquingKeysWith: { first, _ in first })
        agentPIDs.removeAll { candidate in
            var parent = candidate.entry.ppid
            var depth = 0
            while parent > 1, depth < 8, let parentEntry = byPID[parent] {
                if agentKinds[parent] == candidate.match.kind { return true }
                parent = parentEntry.ppid
                depth += 1
            }
            return false
        }

        // 2. CPU share of each agent's process tree since the last scan
        let sampleNanos = DispatchTime.now().uptimeNanoseconds
        let interval = previousSampleNanos == 0 ? 0 : Double(sampleNanos - previousSampleNanos)
        var nextCPU: [ProcessKey: UInt64] = [:]
        var treeCPU: [pid_t: Double] = [:]
        for agent in agentPIDs {
            var total: UInt64 = 0
            var stack = [agent.entry.pid]
            var visited = 0
            while let pid = stack.popLast(), visited < 256 {
                visited += 1
                guard let entry = byPID[pid] else { continue }
                let key = ProcessKey(pid: pid, startTime: entry.startTime)
                if let nanos = cpuNanos(pid) {
                    nextCPU[key] = nanos
                    if let previous = previousCPU[key] {
                        total += nanos &- min(previous, nanos)
                    } else if previousSampleNanos != 0 {
                        // Started since the last scan (a tool call, a build): all its time is new
                        total += nanos
                    }
                }
                stack.append(contentsOf: children[pid] ?? [])
            }
            treeCPU[agent.entry.pid] = interval > 0 ? Double(total) / interval * 100 : 0
        }
        previousCPU = nextCPU
        previousSampleNanos = sampleNanos

        // 3. Conversation logs that show an agent writing right now
        var claudeConfigDirs: Set<String> = ["\(home)/.claude"]
        for agent in agentPIDs where agent.match.kind == .claudeCode {
            claudeConfigDirs.insert(AgentCatalog.claudeConfigDir(env: agent.env, home: home))
        }
        let claudeSessions = readClaudeSessions(configDirs: claudeConfigDirs)
        var cachedLogActivity: [String: LogActivity] = [:]

        func logActivity(for key: String, compute: () -> LogActivity) -> LogActivity {
            if let cached = cachedLogActivity[key] { return cached }
            let value = compute()
            cachedLogActivity[key] = value
            return value
        }

        var sessions: [AgentSession] = []
        var sessionIndexByPID: [pid_t: Int] = [:]
        var logBuckets: [String: LogBucket] = [:]

        for agent in agentPIDs {
            let pid = agent.entry.pid
            let cpu = treeCPU[pid] ?? 0
            let host = hostOf(pid: pid, byPID: byPID)
            let key = "proc:\(pid):\(agent.entry.startTime)"

            var title: String?
            var reportedSince: Date?
            var cwd: String? = agent.match.workspaceHint
            var hostName = host.name
            var explicitStatus: AgentActivity?

            if agent.match.kind == .claudeCode, let file = claudeSessions[pid] {
                if let reported = file.activity {
                    explicitStatus = reported
                    reportedSince = file.statusChangedAt.map { min($0, now) }
                }
                title = file.name
                cwd = file.cwd ?? cwd
                if hostName == nil { hostName = AgentCatalog.hostName(forClaudeEntrypoint: file.entrypoint) }
            }

            if cwd == nil { cwd = workingDirectory(pid) }

            // Resolve the log directory for this specific agent process (isolated per --gemini-dir / project / CODEX_HOME)
            var bucketKey: String?
            var bucketActivity: LogActivity?
            switch agent.match.kind {
            case .claudeCode:
                if explicitStatus == nil, let cwd, let encoded = AgentCatalog.claudeProjectDirName(for: cwd) {
                    let projectDir = "\(AgentCatalog.claudeConfigDir(env: agent.env, home: home))/projects/\(encoded)"
                    let resolved = logActivity(for: projectDir) { recentLogActivity(in: projectDir, now: now) }
                    if resolved.exists {
                        bucketKey = projectDir
                        bucketActivity = resolved
                    }
                }
            case .antigravity:
                let conversationsDir = AgentCatalog.antigravityConversationsDir(argv: agent.argv, home: home)
                let resolved = logActivity(for: conversationsDir) { recentLogActivity(in: conversationsDir, now: now) }
                if resolved.exists {
                    bucketKey = conversationsDir
                    bucketActivity = resolved
                }
            case .codex:
                let codexRoot = AgentCatalog.codexHomeDir(env: agent.env, home: home) + "/sessions"
                let resolved = logActivity(for: codexRoot) { recentDailyLogActivity(in: codexRoot, now: now) }
                if resolved.exists {
                    bucketKey = codexRoot
                    bucketActivity = resolved
                }
            case .gemini:
                let geminiRoot = "\(home)/.gemini/tmp"
                let resolved = logActivity(for: geminiRoot) { recentGeminiLogActivity(now: now) }
                if resolved.exists {
                    bucketKey = geminiRoot
                    bucketActivity = resolved
                }
            default:
                break
            }

            // Only apply the stricter 2x CPU bar when this process actually has a readable log directory
            let hasLogSignal = bucketActivity?.exists == true
            var activity: AgentActivity
            var source: AgentSession.Source
            if let explicitStatus {
                activity = explicitStatus
                source = .statusFile
            } else {
                activity = cpuActivity(key: key, cpu: cpu, now: now, hasLogSignal: hasLogSignal)
                source = .process
            }

            if let bucketKey, let bucketActivity {
                var bucket = logBuckets[bucketKey] ?? LogBucket(activeConversations: bucketActivity.activeConversations, candidates: [])
                bucket.candidates.append((index: sessions.count, cpu: cpu))
                logBuckets[bucketKey] = bucket
            }

            sessionIndexByPID[pid] = sessions.count
            sessions.append(AgentSession(
                id: key,
                kind: agent.match.kind,
                name: agent.match.kind.displayName,
                title: title,
                workspace: AgentCatalog.workspaceName(cwd),
                host: hostName,
                hostBundlePath: host.bundlePath,
                pid: pid,
                activity: activity,
                source: source,
                since: reportedSince ?? now
            ))
        }

        // Attribute fresh writes per log directory: isolated directories (e.g. T3 Code `agy acp --gemini-dir`)
        // mark their own process directly, while shared directories allow up to N concurrent busy processes
        // for N distinct active conversations.
        for (_, bucket) in logBuckets {
            if bucket.activeConversations > 0 {
                let candidates = bucket.candidates.map { candidate in
                    AgentCatalog.LogBusyCandidate(
                        index: candidate.index,
                        cpu: candidate.cpu,
                        wasHolding: busyUntil["log:" + sessions[candidate.index].id] != nil
                    )
                }
                let winners = AgentCatalog.selectLogBusyIndices(
                    candidates: candidates,
                    activeConversations: bucket.activeConversations
                )
                for candidate in bucket.candidates {
                    let logKey = "log:" + sessions[candidate.index].id
                    if winners.contains(candidate.index) {
                        busyUntil[logKey] = now.addingTimeInterval(AgentCatalog.busyHoldSeconds)
                    } else {
                        busyUntil[logKey] = nil
                    }
                }
            }
            for candidate in bucket.candidates {
                let index = candidate.index
                guard let until = busyUntil["log:" + sessions[index].id], until > now else { continue }
                sessions[index].activity = max(sessions[index].activity, .working)
                sessions[index] = sessions[index].with(source: .log)
            }
        }
        if recentFiles.count > 128 {
            recentFiles = recentFiles.filter { now.timeIntervalSince($0.value.listedAt) < 300 }
        }

        // 4. Copilot Chat and other VS Code family chats, attributed to the editor that is running
        sessions.append(contentsOf: chatSessions(processes: processes, now: now))

        // 5. Hook reports override guesses for the process they name, or stand alone
        for report in readHookReports(now: now) {
            guard let activity = AgentCatalog.effectiveActivity(of: report, now: now) else { continue }
            if let reportPID = report.pid,
               let index = matchingSessionIndex(for: reportPID, kind: report.kind, in: sessionIndexByPID, sessions: sessions, byPID: byPID) {
                let current = sessions[index]
                sessions[index] = AgentSession(
                    id: current.id,
                    kind: current.kind,
                    name: current.name,
                    title: report.title ?? current.title,
                    workspace: current.workspace ?? AgentCatalog.workspaceName(report.cwd),
                    host: current.host,
                    hostBundlePath: current.hostBundlePath,
                    pid: current.pid,
                    activity: current.source == .statusFile ? max(current.activity, activity) : activity,
                    source: current.source == .statusFile ? .statusFile : .hook,
                    since: current.since
                )
                continue
            }
            if let reportPID = report.pid, byPID[reportPID] == nil {
                // The tool that wrote it has quit
                try? fileManager.removeItem(atPath: hookDirectory + "/" + report.id + ".json")
                continue
            }
            let host = report.pid.map { hostOf(pid: $0, byPID: byPID, includeSelf: true) }
            sessions.append(AgentSession(
                id: "hook:\(report.id)",
                kind: report.kind,
                name: report.agentName,
                title: report.title,
                workspace: AgentCatalog.workspaceName(report.cwd),
                host: host?.name,
                hostBundlePath: host?.bundlePath,
                pid: report.pid,
                activity: activity,
                source: .hook,
                since: now
            ))
        }

        busyUntil = busyUntil.filter { $0.value > now }
        aboveThreshold = nextAboveThreshold
        nextAboveThreshold.removeAll()
        return sessions.sorted { lhs, rhs in
            if lhs.activity != rhs.activity { return lhs.activity > rhs.activity }
            if lhs.kind.displayName != rhs.kind.displayName { return lhs.kind.displayName < rhs.kind.displayName }
            return lhs.id < rhs.id
        }
    }

    private func cpuActivity(key: String, cpu: Double, now: Date, hasLogSignal: Bool) -> AgentActivity {
        let wasAbove = aboveThreshold.contains(key)
        if AgentCatalog.cpuMeansBusy(cpu: cpu, previousSampleWasAbove: wasAbove, hasLogSignal: hasLogSignal) {
            busyUntil[key] = now.addingTimeInterval(AgentCatalog.busyHoldSeconds)
        }
        if cpu >= AgentCatalog.busyCPUThreshold * (hasLogSignal ? 2 : 1) {
            nextAboveThreshold.insert(key)
        }
        if let until = busyUntil[key], until > now { return .working }
        return .idle
    }

    /// The agent session a hook's pid belongs to: the agent process itself, or the closest agent of the same
    /// kind above it. A different agent higher up (Cursor started from a Claude terminal) is not the same session.
    private func matchingSessionIndex(for pid: pid_t, kind: AgentKind, in indexByPID: [pid_t: Int],
                                      sessions: [AgentSession], byPID: [pid_t: ProcessEntry]) -> Int? {
        if let index = indexByPID[pid] { return index }
        guard var current = byPID[pid]?.ppid else { return nil }
        var depth = 0
        while current > 1, depth < 10 {
            if let index = indexByPID[current], sessions[index].kind == kind { return index }
            guard let entry = byPID[current] else { return nil }
            current = entry.ppid
            depth += 1
        }
        return nil
    }

    // MARK: - Process table

    private func readProcessTable() -> [ProcessEntry] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }

        let myUID = getuid()
        var entries: [ProcessEntry] = []
        entries.reserveCapacity(Int(count))
        var nextPaths: [ProcessKey: String] = [:]
        nextPaths.reserveCapacity(Int(count))
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(Int(count)) where pid > 1 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == myUID else { continue }
            let key = ProcessKey(pid: pid, startTime: info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec)
            // A process keeps its executable for life (exec starts a new start time), so the path is read once
            let path: String
            if let known = processPaths[key] {
                path = known
            } else {
                guard proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 else { continue }
                path = String(cString: pathBuffer)
            }
            nextPaths[key] = path
            entries.append(ProcessEntry(pid: pid, ppid: pid_t(info.pbi_ppid), path: path, startTime: key.startTime))
        }
        processPaths = nextPaths
        return entries
    }

    private func classify(_ entry: ProcessEntry) -> ClassifiedProcess {
        let base = (entry.path as NSString).lastPathComponent.lowercased()
        // Only interpreters and possible agent binaries need their command line read
        let mightBeAgent = AgentCatalog.interpreters.contains(base) || base.hasPrefix("python3.")
            || AgentCatalog.match(path: entry.path, argv: []) != nil
        guard mightBeAgent else { return ClassifiedProcess(match: nil, argv: [], env: [:]) }
        let (argv, env) = processArgsAndEnv(of: entry.pid)
        let match = AgentCatalog.match(path: entry.path, argv: argv)
        return ClassifiedProcess(match: match, argv: argv, env: match == nil ? [:] : env)
    }

    /// Full command line and whitelisted config-dir env vars via KERN_PROCARGS2
    /// (only works for the user's own processes, which is all we look at)
    private func processArgsAndEnv(of pid: pid_t) -> (argv: [String], env: [String: String]) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ([], [:]) }
        size = min(size, 256 * 1024)
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ([], [:]) }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        // Skip the executable path and the NUL padding after it
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }

        var args: [String] = []
        var start = index
        while index < size, args.count < Int(argc) {
            if buffer[index] == 0 {
                args.append(String(decoding: buffer[start..<index], as: UTF8.self))
                start = index + 1
            }
            index += 1
        }

        var env: [String: String] = [:]
        while index < size {
            while index < size, buffer[index] == 0 { index += 1 }
            if index >= size { break }
            let entryStart = index
            while index < size, buffer[index] != 0 { index += 1 }
            let raw = String(decoding: buffer[entryStart..<index], as: UTF8.self)
            if let eq = raw.firstIndex(of: "=") {
                let key = String(raw[..<eq])
                if Self.trackedEnvKeys.contains(key) {
                    env[key] = String(raw[raw.index(after: eq)...])
                }
            }
        }
        return (args, env)
    }

    private func cpuNanos(_ pid: pid_t) -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        // On Apple silicon these are Mach ticks, not nanoseconds
        return UInt64(Double(info.pti_total_user &+ info.pti_total_system) * ticksToNanos)
    }

    private func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return path.isEmpty ? nil : path
    }

    /// The first ancestor that is an app the user knows (VS Code, Terminal, Ghostty, Claude …)
    private func hostOf(pid: pid_t, byPID: [pid_t: ProcessEntry], includeSelf: Bool = false) -> (name: String?, bundlePath: String?) {
        var current: pid_t? = includeSelf ? pid : byPID[pid]?.ppid
        var depth = 0
        while let candidate = current, candidate > 1, depth < 14, let entry = byPID[candidate] {
            if let name = AgentCatalog.hostName(forAncestorPath: entry.path) {
                let bundlePath = entry.path.range(of: ".app/").map { String(entry.path[..<$0.lowerBound]) + ".app" }
                return (name, bundlePath)
            }
            current = entry.ppid
            depth += 1
        }
        return (nil, nil)
    }

    // MARK: - Agent files

    private func readClaudeSessions(configDirs: Set<String>) -> [pid_t: AgentCatalog.ClaudeSessionFile] {
        var result: [pid_t: AgentCatalog.ClaudeSessionFile] = [:]
        var seen = Set<String>()
        for configDir in configDirs {
            let directory = "\(configDir)/sessions"
            guard let names = try? fileManager.contentsOfDirectory(atPath: directory) else { continue }
            for name in names where name.hasSuffix(".json") {
                let path = directory + "/" + name
                seen.insert(path)
                guard let modified = modificationDate(path) else { continue }
                let parsed: AgentCatalog.ClaudeSessionFile?
                if let cached = claudeFiles[path], cached.modified == modified {
                    parsed = cached.value
                } else {
                    parsed = fileManager.contents(atPath: path).flatMap(AgentCatalog.parseClaudeSession)
                    claudeFiles[path] = CachedFile(modified: modified, value: parsed)
                }
                if let parsed { result[parsed.pid] = parsed }
            }
        }
        claudeFiles = claudeFiles.filter { seen.contains($0.key) }
        return result
    }

    /// Codex keeps rollouts in `sessions/YYYY/MM/DD`; only today's and yesterday's folders can be live
    private func recentDailyLogActivity(in root: String, now: Date) -> LogActivity {
        guard modificationDate(root) != nil else { return LogActivity(exists: false, activeConversations: 0) }
        let calendar = Calendar.current
        var active = 0
        for offset in [0, -1] {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let folder = String(format: "%@/%04d/%02d/%02d", root, parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            active += recentLogActivity(in: folder, now: now).activeConversations
        }
        return LogActivity(exists: true, activeConversations: active)
    }

    /// Gemini CLI writes chats to `~/.gemini/tmp/<project hash>/chats/*.json`
    private func recentGeminiLogActivity(now: Date) -> LogActivity {
        let root = "\(home)/.gemini/tmp"
        guard let projects = try? fileManager.contentsOfDirectory(atPath: root) else {
            return LogActivity(exists: false, activeConversations: 0)
        }
        var active = 0
        for project in projects.prefix(64) {
            active += recentLogActivity(in: "\(root)/\(project)/chats", now: now).activeConversations
        }
        return LogActivity(exists: true, activeConversations: active)
    }

    private func recentLogActivity(in directory: String, now: Date) -> LogActivity {
        let folderModified = modificationDate(directory)
        guard folderModified != nil else {
            recentFiles[directory] = nil
            return LogActivity(exists: false, activeConversations: 0)
        }
        var entry = recentFiles[directory]
        if entry == nil || entry?.folderModified != folderModified || now.timeIntervalSince(entry!.listedAt) > 30 {
            let names = (try? fileManager.contentsOfDirectory(atPath: directory)) ?? []
            let dated = names.prefix(2000).filter(AgentCatalog.isTrackableLogFile).compactMap { name -> (String, Date)? in
                let path = directory + "/" + name
                return modificationDate(path).map { (path, $0) }
            }
            let hot = dated.sorted { $0.1 > $1.1 }.prefix(12).map(\.0)
            entry = RecentFiles(folderModified: folderModified, listedAt: now, hot: Array(hot))
            recentFiles[directory] = entry
        }
        var activeKeys = Set<String>()
        for path in entry?.hot ?? [] {
            guard let date = modificationDate(path), now.timeIntervalSince(date) < 6 else { continue }
            activeKeys.insert(AgentCatalog.logConversationKey(forPath: path))
        }
        return LogActivity(exists: true, activeConversations: activeKeys.count)
    }

    private func modificationDate(_ path: String) -> Date? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9)
    }

    // MARK: - Editor chats

    private func chatSessions(processes: [ProcessEntry], now: Date) -> [AgentSession] {
        // Which editors run changes rarely; checking every 10 s keeps 600 path lookups out of each scan
        if now.timeIntervalSince(runningChatHostsCheckedAt) > 10 {
            let runningBundles = Set(processes.compactMap { entry -> String? in
                guard let range = entry.path.range(of: ".app/Contents/MacOS/") else { return nil }
                return (String(entry.path[..<range.lowerBound]) as NSString).lastPathComponent + ".app"
            })
            runningChatHosts = Self.chatHosts.filter { runningBundles.contains($0.bundleName) }
            runningChatHostsCheckedAt = now
        }
        let running = runningChatHosts
        guard !running.isEmpty else {
            chatFileList.removeAll()
            return []
        }

        // The file list changes only when a chat is created, so it is refreshed every 30 s
        if now.timeIntervalSince(chatFileListRefreshedAt) > 30 {
            chatFileList.removeAll()
            for host in running {
                chatFileList[host.supportFolder] = listChatFiles(supportFolder: host.supportFolder)
            }
            chatFileListRefreshedAt = now
        }

        var sessions: [AgentSession] = []
        for host in running {
            guard let files = chatFileList[host.supportFolder] else { continue }
            var newestByStorage: [String: Date] = [:]
            for file in files {
                guard let date = modificationDate(file) else { continue }
                let storage = ((file as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                newestByStorage[storage] = max(newestByStorage[storage] ?? date, date)
            }
            for (storage, date) in newestByStorage where now.timeIntervalSince(date) < 10 * 60 {
                let id = "chat:\(host.supportFolder):\((storage as NSString).lastPathComponent)"
                var activity: AgentActivity = .idle
                if now.timeIntervalSince(date) < 6 {
                    busyUntil[id] = now.addingTimeInterval(AgentCatalog.busyHoldSeconds)
                    activity = .working
                } else if let until = busyUntil[id], until > now {
                    activity = .working
                }
                sessions.append(AgentSession(
                    id: id,
                    kind: .copilot,
                    name: host.host == "Cursor" || host.host == "Windsurf" || host.host == "Kiro" || host.host == "Trae" ? "\(host.host) Chat" : "Copilot Chat",
                    title: nil,
                    workspace: workspaceOfStorage(storage),
                    host: host.host,
                    hostBundlePath: nil,
                    pid: nil,
                    activity: activity,
                    source: .log,
                    since: now
                ))
            }
        }
        return sessions
    }

    private func listChatFiles(supportFolder: String) -> [String] {
        let user = "\(home)/Library/Application Support/\(supportFolder)/User"
        var files: [String] = []
        let storageRoot = user + "/workspaceStorage"
        if let storages = try? fileManager.contentsOfDirectory(atPath: storageRoot) {
            for storage in storages.prefix(500) {
                let folder = "\(storageRoot)/\(storage)/chatSessions"
                guard let names = try? fileManager.contentsOfDirectory(atPath: folder) else { continue }
                files.append(contentsOf: names.filter { $0.hasSuffix(".json") || $0.hasSuffix(".jsonl") }.map { folder + "/" + $0 })
            }
        }
        let emptyWindow = user + "/globalStorage/emptyWindowChatSessions"
        if let names = try? fileManager.contentsOfDirectory(atPath: emptyWindow) {
            files.append(contentsOf: names.filter { $0.hasSuffix(".json") || $0.hasSuffix(".jsonl") }.map { emptyWindow + "/" + $0 })
        }
        return files
    }

    private func workspaceOfStorage(_ storage: String) -> String? {
        if let cached = workspaceNames[storage] { return cached }
        var name: String?
        if let data = fileManager.contents(atPath: storage + "/workspace.json"),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let folder = (object["folder"] as? String) ?? (object["workspace"] as? String) {
            name = AgentCatalog.workspaceName(folder.removingPercentEncoding ?? folder)
        }
        workspaceNames[storage] = name
        return name
    }

    // MARK: - Hook reports

    var hookDirectory: String { "\(home)/.sumbul/agents" }

    private func readHookReports(now: Date) -> [AgentCatalog.HookReport] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: hookDirectory) else { return [] }
        var reports: [AgentCatalog.HookReport] = []
        for name in names.prefix(200) where name.hasSuffix(".json") {
            let path = hookDirectory + "/" + name
            let id = String(name.dropLast(5))
            guard let data = fileManager.contents(atPath: path),
                  let report = AgentCatalog.parseHookReport(data, id: id) else { continue }
            if AgentCatalog.effectiveActivity(of: report, now: now) == nil {
                try? fileManager.removeItem(atPath: path)
                continue
            }
            reports.append(report)
        }
        return reports
    }
}

extension AgentSession {
    func with(source: Source) -> AgentSession {
        AgentSession(id: id, kind: kind, name: name, title: title, workspace: workspace, host: host,
                     hostBundlePath: hostBundlePath, pid: pid, activity: activity, source: source, since: since)
    }
}
