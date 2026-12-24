import Darwin
import Foundation
import SQLite3

/// Reads and caches live token usage across Antigravity, Claude Code, Codex, OpenCode, and CommandCode.
final class AgentUsageReader {
    private struct FileCacheEntry {
        let mtime: Date
        let size: UInt64
        let snapshot: AgentSessionSnapshot
    }

    private struct AntigravityQuotaCache {
        let fetchedAt: Date
        let gemini5hUsed: Double?
        let geminiWeeklyUsed: Double?
        let thirdParty5hUsed: Double?
        let thirdPartyWeeklyUsed: Double?
    }

    private var fileCache: [String: FileCacheEntry] = [:]
    private var agyQuotaCache: AntigravityQuotaCache?
    private var agyQuotaFetching = false
    private let agyQuotaLock = NSLock()
    private let fm = FileManager.default
    private let home: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    func readAll(presence: RuntimeAgentPresence) -> [AgentSessionSnapshot] {
        var snapshots: [AgentSessionSnapshot] = []

        if let s = readAntigravity(presence: presence) { snapshots.append(s) }
        if let s = readClaude(presence: presence) { snapshots.append(s) }
        if let s = readCodex(presence: presence) { snapshots.append(s) }
        if let s = readOpenCode(presence: presence) { snapshots.append(s) }
        if let s = readCommandCode(presence: presence) { snapshots.append(s) }

        // Sort: running in Rex first, then any running, then most recently updated
        snapshots.sort { lhs, rhs in
            if lhs.isInRex != rhs.isInRex { return lhs.isInRex }
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return lhs.lastUpdated > rhs.lastUpdated
        }
        return snapshots
    }

    /// Additional live-state directories/files beyond session transcripts that should trigger fast refreshes.
    func extraWatchPaths() -> [String] {
        var paths: [String] = []
        let commandCodeRegistry = home.appendingPathComponent(".commandcode/session-messages").path
        if fm.fileExists(atPath: commandCodeRegistry) {
            paths.append(commandCodeRegistry)
        } else {
            let commandCodeRoot = home.appendingPathComponent(".commandcode").path
            if fm.fileExists(atPath: commandCodeRoot) {
                paths.append(commandCodeRoot)
            }
        }
        let openCodeDir = home.appendingPathComponent(".local/share/opencode").path
        if fm.fileExists(atPath: openCodeDir) {
            paths.append(openCodeDir)
        }
        return paths
    }

    // MARK: - 1. Antigravity (CLI & Desktop)

    private func readAntigravity(presence: RuntimeAgentPresence) -> AgentSessionSnapshot? {
        let cliBrain = home.appendingPathComponent(".gemini/antigravity-cli/brain")
        let desktopBrain = home.appendingPathComponent(".gemini/antigravity/brain")

        let cliLatest = newestAntigravityTranscript(in: cliBrain)
        let desktopLatest = newestAntigravityTranscript(in: desktopBrain)

        let chosen: (url: URL, mtime: Date, size: UInt64)?
        if presence.isAntigravityFrontmost, let d = desktopLatest {
            // Prefer desktop transcript if Antigravity.app is focused and updated within 12 hours
            if let c = cliLatest, c.mtime.timeIntervalSince(d.mtime) > 120 && presence.agentsInRex.contains(.antigravity) {
                chosen = c
            } else {
                chosen = d
            }
        } else {
            switch (cliLatest, desktopLatest) {
            case let (c?, d?): chosen = c.mtime >= d.mtime ? c : d
            case let (c?, nil): chosen = c
            case let (nil, d?): chosen = d
            case (nil, nil): chosen = nil
            }
        }

        guard let file = chosen else { return nil }
        let isRunning = presence.runningAgents.contains(.antigravity) || Date().timeIntervalSince(file.mtime) < 12
        let isInRex = presence.agentsInRex.contains(.antigravity)

        if let cached = fileCache[file.url.path], cached.mtime == file.mtime, cached.size == file.size {
            let refreshed = applyAntigravityQuota(to: cached.snapshot)
            return withLiveFlags(refreshed, isRunning: isRunning, isInRex: isInRex)
        }

        guard let data = try? Data(contentsOf: file.url),
              let content = String(data: data, encoding: .utf8) else {
            return nil
        }

        var usage = TokenUsage()
        var model = ""
        let convID = file.url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)

        for line in lines {
            guard line.contains("\"PLANNER_RESPONSE\""),
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let m = obj["model"] as? String, !m.isEmpty {
                model = m
            }
            let inp = obj["input_tokens"] as? Int ?? 0
            let cacheRead = obj["cache_read_tokens"] as? Int ?? 0
            let out = obj["output_tokens"] as? Int ?? 0

            // Antigravity logs uncached input_tokens and cache_read_tokens separately
            usage.inputTokens += max(0, inp)
            usage.cacheReadTokens += max(0, cacheRead)
            usage.outputTokens += max(0, out)
            if inp > 0 || cacheRead > 0 {
                usage.lastContextTokens = max(0, inp) + max(0, cacheRead)
            }
        }

        let logIndicatesThinking = Self.detectAntigravityThinking(lastLine: lines.last)
        let isThinking = isRunning && logIndicatesThinking && Date().timeIntervalSince(file.mtime) < 300

        usage.contextWindow = inferContextWindow(model: model, defaultWindow: 1_000_000)

        let baseSnap = AgentSessionSnapshot(
            agent: .antigravity,
            sessionId: convID,
            title: "Antigravity",
            model: model.isEmpty ? "gemini" : model,
            effort: nil,
            cwd: nil,
            usage: usage,
            isRunning: isRunning,
            isThinking: isThinking,
            isInRex: isInRex,
            lastUpdated: file.mtime,
            sourcePath: file.url.path
        )
        fileCache[file.url.path] = FileCacheEntry(mtime: file.mtime, size: file.size, snapshot: baseSnap)
        return applyAntigravityQuota(to: baseSnap)
    }

    /// Fetches Antigravity's official `agy usage --json` quota (5h & weekly) with caching.
    /// Runs synchronously once on first call (so `--dump` & startup get data immediately),
    /// then refreshes asynchronously in the background at most once every 30 seconds.
    private func applyAntigravityQuota(to snap: AgentSessionSnapshot) -> AgentSessionSnapshot {
        agyQuotaLock.lock()
        let currentCache = agyQuotaCache
        let isFetching = agyQuotaFetching
        agyQuotaLock.unlock()

        if currentCache == nil && !isFetching {
            if let fresh = fetchAntigravityQuotaSync() {
                agyQuotaLock.lock()
                agyQuotaCache = fresh
                agyQuotaLock.unlock()
            }
        } else if let cache = currentCache, !isFetching, Date().timeIntervalSince(cache.fetchedAt) >= 30 {
            agyQuotaLock.lock()
            agyQuotaFetching = true
            agyQuotaLock.unlock()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self = self else { return }
                let fresh = self.fetchAntigravityQuotaSync()
                self.agyQuotaLock.lock()
                if let fresh = fresh {
                    self.agyQuotaCache = fresh
                }
                self.agyQuotaFetching = false
                self.agyQuotaLock.unlock()
            }
        }

        agyQuotaLock.lock()
        let quota = agyQuotaCache
        agyQuotaLock.unlock()

        guard let quota = quota else { return snap }
        var usage = snap.usage
        let lowerModel = snap.model.lowercased()
        let isThirdParty = lowerModel.contains("claude") || lowerModel.contains("gpt") || lowerModel.contains("sonnet") || lowerModel.contains("opus")
        usage.rateLimitPrimaryPercent = isThirdParty ? (quota.thirdParty5hUsed ?? quota.gemini5hUsed) : quota.gemini5hUsed
        usage.rateLimitSecondaryPercent = isThirdParty ? (quota.thirdPartyWeeklyUsed ?? quota.geminiWeeklyUsed) : quota.geminiWeeklyUsed

        return AgentSessionSnapshot(
            agent: snap.agent,
            sessionId: snap.sessionId,
            title: snap.title,
            model: snap.model,
            effort: snap.effort,
            cwd: snap.cwd,
            usage: usage,
            isRunning: snap.isRunning,
            isThinking: snap.isThinking,
            isInRex: snap.isInRex,
            lastUpdated: snap.lastUpdated,
            sourcePath: snap.sourcePath
        )
    }

    private func resolveAgyExecutable() -> String? {
        let candidates = [
            home.appendingPathComponent(".local/bin/agy").path,
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func fetchAntigravityQuotaSync() -> AntigravityQuotaCache? {
        guard let agyPath = resolveAgyExecutable() else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: agyPath)
        process.arguments = ["usage", "--json"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        var g5h: Double?
        var gWeekly: Double?
        var tp5h: Double?
        var tpWeekly: Double?

        for group in groups {
            let groupName = (group["name"] as? String ?? "").lowercased()
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            for bucket in buckets {
                let id = (bucket["id"] as? String ?? "").lowercased()
                let window = (bucket["window"] as? String ?? "").lowercased()
                guard let remainingFrac = bucket["remaining_fraction"] as? Double else { continue }
                let remainingPct = max(0.0, min(100.0, remainingFrac * 100.0))

                if id.hasPrefix("gemini") || groupName.contains("gemini") {
                    if window == "5h" || id.contains("5h") {
                        g5h = remainingPct
                    } else if window == "weekly" || id.contains("weekly") {
                        gWeekly = remainingPct
                    }
                } else {
                    if window == "5h" || id.contains("5h") {
                        tp5h = remainingPct
                    } else if window == "weekly" || id.contains("weekly") {
                        tpWeekly = remainingPct
                    }
                }
            }
        }

        return AntigravityQuotaCache(
            fetchedAt: Date(),
            gemini5hUsed: g5h,
            geminiWeeklyUsed: gWeekly,
            thirdParty5hUsed: tp5h,
            thirdPartyWeeklyUsed: tpWeekly
        )
    }

    private func newestAntigravityTranscript(in brainDir: URL) -> (url: URL, mtime: Date, size: UInt64)? {
        guard let entries = try? fm.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var best: (url: URL, mtime: Date, size: UInt64)?
        for dir in entries {
            let transcript = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            guard let info = fileStat(transcript) else { continue }
            if best == nil || info.mtime > best!.mtime {
                best = (transcript, info.mtime, info.size)
            }
        }
        return best
    }

    // MARK: - 2. Claude Code (~/.claude/projects/*/*.jsonl)

    private func readClaude(presence: RuntimeAgentPresence) -> AgentSessionSnapshot? {
        let projectsDir = home.appendingPathComponent(".claude/projects")
        guard let candidates = recentJSONLFiles(in: projectsDir, maxDepth: 2, excludeSuffix: nil, limit: 8) else {
            return nil
        }

        let isRunning = presence.runningAgents.contains(.claude)
        let isInRex = presence.agentsInRex.contains(.claude)

        for file in candidates {
            let liveRunning = isRunning || Date().timeIntervalSince(file.mtime) < 15
            if let cached = fileCache[file.url.path], cached.mtime == file.mtime, cached.size == file.size {
                if cached.snapshot.usage.totalTokens > 0 {
                    return withLiveFlags(cached.snapshot, isRunning: liveRunning, isInRex: isInRex)
                }
                continue
            }

            guard let parsed = parseClaudeJSONL(file: file, isRunning: liveRunning, isInRex: isInRex) else {
                continue
            }
            fileCache[file.url.path] = FileCacheEntry(mtime: file.mtime, size: file.size, snapshot: parsed)
            if parsed.usage.totalTokens > 0 {
                return parsed
            }
        }
        return nil
    }

    private func parseClaudeJSONL(file: (url: URL, mtime: Date, size: UInt64), isRunning: Bool, isInRex: Bool) -> AgentSessionSnapshot? {
        guard let data = try? Data(contentsOf: file.url),
              let content = String(data: data, encoding: .utf8) else {
            return nil
        }

        struct TurnTokens {
            let input: Int
            let output: Int
            let cacheRead: Int
            let cacheWrite: Int
        }

        var byMessageID: [String: TurnTokens] = [:]
        var messageOrder: [String] = []
        var anonymousCounter = 0
        var model = ""
        var cwd: String?
        var sessionId = file.url.deletingPathExtension().lastPathComponent
        var logIndicatesThinking = false

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            let needsState = line.contains("\"usage\"") ||
                line.contains("\"api-request\"") ||
                line.contains("\"last-prompt\"") ||
                line.contains("\"cost-state\"") ||
                line.contains("\"type\":\"user\"") ||
                line.contains("\"type\": \"user\"") ||
                line.contains("\"type\":\"result\"")
            guard needsState,
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let sid = obj["sessionId"] as? String, !sid.isEmpty { sessionId = sid }
            if let dir = obj["cwd"] as? String, !dir.isEmpty { cwd = dir }

            let entryType = (obj["type"] as? String ?? "").lowercased()
            switch entryType {
            case "user", "api-request":
                logIndicatesThinking = true
            case "last-prompt", "cost-state", "result":
                logIndicatesThinking = false
            case "assistant":
                if let msg = obj["message"] as? [String: Any] {
                    let stopReason = (msg["stop_reason"] as? String ?? "").lowercased()
                    logIndicatesThinking = stopReason.isEmpty || stopReason == "tool_use"
                }
            default:
                break
            }

            guard let msg = obj["message"] as? [String: Any],
                  let usageObj = msg["usage"] as? [String: Any] else {
                continue
            }
            let m = msg["model"] as? String ?? ""
            if m == "<synthetic>" { continue }
            if !m.isEmpty { model = m }

            let inp = usageObj["input_tokens"] as? Int ?? 0
            let out = usageObj["output_tokens"] as? Int ?? 0
            let cacheRead = usageObj["cache_read_input_tokens"] as? Int ?? 0
            let cacheWrite = usageObj["cache_creation_input_tokens"] as? Int ?? 0

            let key: String
            if let mid = msg["id"] as? String, !mid.isEmpty {
                key = mid
            } else {
                anonymousCounter += 1
                key = "_anon_\(anonymousCounter)"
            }
            if byMessageID[key] == nil {
                messageOrder.append(key)
            }
            byMessageID[key] = TurnTokens(input: inp, output: out, cacheRead: cacheRead, cacheWrite: cacheWrite)
        }

        var usage = TokenUsage()
        for key in messageOrder {
            guard let t = byMessageID[key] else { continue }
            usage.inputTokens += t.input
            usage.outputTokens += t.output
            usage.cacheReadTokens += t.cacheRead
            usage.cacheWriteTokens += t.cacheWrite
            usage.lastContextTokens = t.input + t.cacheRead + t.cacheWrite
        }
        usage.contextWindow = inferContextWindow(model: model, defaultWindow: 200_000)

        let isThinking = isRunning && logIndicatesThinking && Date().timeIntervalSince(file.mtime) < 300

        return AgentSessionSnapshot(
            agent: .claude,
            sessionId: sessionId,
            title: cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code",
            model: model.isEmpty ? "claude" : model,
            effort: nil,
            cwd: cwd,
            usage: usage,
            isRunning: isRunning,
            isThinking: isThinking,
            isInRex: isInRex,
            lastUpdated: file.mtime,
            sourcePath: file.url.path
        )
    }

    // MARK: - 3. Codex (~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl)

    private func readCodex(presence: RuntimeAgentPresence) -> AgentSessionSnapshot? {
        let sessionsDir = home.appendingPathComponent(".codex/sessions")
        guard let candidates = recentCodexRollouts(in: sessionsDir, limit: 5) else {
            return nil
        }

        let isRunning = presence.runningAgents.contains(.codex)
        let isInRex = presence.agentsInRex.contains(.codex)

        for file in candidates {
            let liveRunning = isRunning || Date().timeIntervalSince(file.mtime) < 15
            if let cached = fileCache[file.url.path], cached.mtime == file.mtime, cached.size == file.size {
                if cached.snapshot.usage.totalTokens > 0 {
                    return withLiveFlags(cached.snapshot, isRunning: liveRunning, isInRex: isInRex)
                }
                continue
            }

            guard let parsed = parseCodexJSONL(file: file, isRunning: liveRunning, isInRex: isInRex) else {
                continue
            }
            fileCache[file.url.path] = FileCacheEntry(mtime: file.mtime, size: file.size, snapshot: parsed)
            if parsed.usage.totalTokens > 0 {
                return parsed
            }
        }
        return nil
    }

    private func recentCodexRollouts(in root: URL, limit: Int) -> [(url: URL, mtime: Date, size: UInt64)]? {
        guard fm.fileExists(atPath: root.path) else { return nil }
        var found: [(url: URL, mtime: Date, size: UInt64)] = []
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            guard let info = fileStat(url) else { continue }
            found.append((url, info.mtime, info.size))
        }
        found.sort { $0.mtime > $1.mtime }
        return Array(found.prefix(limit))
    }

    private func parseCodexJSONL(file: (url: URL, mtime: Date, size: UInt64), isRunning: Bool, isInRex: Bool) -> AgentSessionSnapshot? {
        guard let data = try? Data(contentsOf: file.url),
              let content = String(data: data, encoding: .utf8) else {
            return nil
        }

        var usage = TokenUsage()
        var model = ""
        var effort: String?
        var cwd: String?
        var sessionId = file.url.deletingPathExtension().lastPathComponent
        var logIndicatesThinking = false

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            let needsParse = line.contains("\"token_count\"") ||
                line.contains("\"turn_context\"") ||
                line.contains("\"session_meta\"") ||
                line.contains("\"task_started\"") ||
                line.contains("\"task_complete\"") ||
                line.contains("\"turn_aborted\"") ||
                line.contains("\"user_message\"") ||
                line.contains("\"agent_reasoning\"") ||
                line.contains("\"function_call\"") ||
                line.contains("\"custom_tool_call\"")
            guard needsParse,
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String,
                  let payload = obj["payload"] as? [String: Any] else {
                continue
            }

            switch type {
            case "session_meta":
                if let sid = payload["session_id"] as? String ?? payload["id"] as? String { sessionId = sid }
                if let dir = payload["cwd"] as? String { cwd = dir }
            case "turn_context":
                if let m = payload["model"] as? String, !m.isEmpty { model = m }
                if let e = payload["effort"] as? String, !e.isEmpty { effort = e }
                if let dir = payload["cwd"] as? String, !dir.isEmpty { cwd = dir }
            case "response_item":
                let pType = payload["type"] as? String ?? ""
                if pType == "function_call" || pType == "function_call_output" || pType == "custom_tool_call" || pType == "custom_tool_call_output" || pType == "reasoning" {
                    logIndicatesThinking = true
                }
            case "event_msg":
                let pType = payload["type"] as? String ?? ""
                if pType == "task_complete" || pType == "turn_aborted" {
                    logIndicatesThinking = false
                    continue
                }
                if pType == "task_started" || pType == "user_message" || pType == "agent_reasoning" || pType == "agent_reasoning_delta" {
                    logIndicatesThinking = true
                    continue
                }
                guard pType == "token_count" else { continue }
                logIndicatesThinking = true
                if let info = payload["info"] as? [String: Any] {
                    if let total = info["total_token_usage"] as? [String: Any] {
                        let rawInput = total["input_tokens"] as? Int ?? 0
                        let cached = total["cached_input_tokens"] as? Int ?? 0
                        let cacheWrite = total["cache_write_input_tokens"] as? Int ?? 0
                        let output = total["output_tokens"] as? Int ?? 0
                        let reasoning = total["reasoning_output_tokens"] as? Int ?? 0

                        // Codex total_token_usage.input_tokens includes cached_input_tokens
                        usage.inputTokens = max(0, rawInput - cached)
                        usage.cacheReadTokens = max(0, cached)
                        usage.cacheWriteTokens = max(0, cacheWrite)
                        usage.outputTokens = max(0, output)
                        usage.reasoningTokens = max(0, reasoning)
                    }
                    if let last = info["last_token_usage"] as? [String: Any] {
                        usage.lastContextTokens = last["input_tokens"] as? Int ?? 0
                    }
                    if let ctxWin = info["model_context_window"] as? Int, ctxWin > 0 {
                        usage.contextWindow = ctxWin
                    }
                }
                if let limits = payload["rate_limits"] as? [String: Any] {
                    if let primary = limits["primary"] as? [String: Any],
                       let usedPct = primary["used_percent"] as? Double {
                        usage.rateLimitPrimaryPercent = max(0.0, min(100.0, 100.0 - usedPct))
                    }
                    if let secondary = limits["secondary"] as? [String: Any],
                       let usedPct = secondary["used_percent"] as? Double {
                        usage.rateLimitSecondaryPercent = max(0.0, min(100.0, 100.0 - usedPct))
                    }
                }
            default:
                break
            }
        }

        if usage.contextWindow == 0 {
            usage.contextWindow = inferContextWindow(model: model, defaultWindow: 258_400)
        }

        let isThinking = isRunning && logIndicatesThinking && Date().timeIntervalSince(file.mtime) < 300

        return AgentSessionSnapshot(
            agent: .codex,
            sessionId: sessionId,
            title: cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Codex",
            model: model.isEmpty ? "codex" : model,
            effort: effort,
            cwd: cwd,
            usage: usage,
            isRunning: isRunning,
            isThinking: isThinking,
            isInRex: isInRex,
            lastUpdated: file.mtime,
            sourcePath: file.url.path
        )
    }

    // MARK: - 4. OpenCode (~/.local/share/opencode/opencode.db)

    private func readOpenCode(presence: RuntimeAgentPresence) -> AgentSessionSnapshot? {
        let dbURL = home.appendingPathComponent(".local/share/opencode/opencode.db")
        guard fm.fileExists(atPath: dbURL.path) else { return nil }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbURL.path, &db, flags, nil) == SQLITE_OK, let db = db else {
            if let db = db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)

        let v2Columns = sqliteTableColumns(db: db, table: "session_v2")
        if !v2Columns.isEmpty,
           let v2Snap = readOpenCodeV2(db: db, columns: v2Columns, presence: presence, dbURL: dbURL) {
            return v2Snap
        }

        return readOpenCodeV1(db: db, presence: presence, dbURL: dbURL)
    }

    private func readOpenCodeV2(
        db: OpaquePointer,
        columns: Set<String>,
        presence: RuntimeAgentPresence,
        dbURL: URL
    ) -> AgentSessionSnapshot? {
        let hasArchived = columns.contains("time_archived")
        let hasParent = columns.contains("parent_id")
        let archivedFilter = hasArchived ? "AND time_archived IS NULL" : ""
        let parentFilter = hasParent ? "AND parent_id IS NULL" : ""

        let sql = """
        SELECT id, title, directory, model,
               tokens_input, tokens_output, tokens_reasoning,
               tokens_cache_read, tokens_cache_write, cost,
               time_updated
        FROM session_v2
        WHERE (tokens_input + tokens_output + tokens_cache_read) > 0
          \(parentFilter)
          \(archivedFilter)
        ORDER BY time_updated DESC
        LIMIT 1;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let sessionId = sqliteText(stmt, 0) ?? "opencode"
        let title = sqliteText(stmt, 1).flatMap { $0.isEmpty ? nil : $0 } ?? "OpenCode"
        let directory = sqliteText(stmt, 2)
        let rawModel = sqliteText(stmt, 3) ?? ""

        var usage = TokenUsage()
        usage.inputTokens = Int(sqlite3_column_int64(stmt, 4))
        usage.outputTokens = Int(sqlite3_column_int64(stmt, 5))
        usage.reasoningTokens = Int(sqlite3_column_int64(stmt, 6))
        usage.cacheReadTokens = Int(sqlite3_column_int64(stmt, 7))
        usage.cacheWriteTokens = Int(sqlite3_column_int64(stmt, 8))
        usage.costUsd = sqlite3_column_double(stmt, 9)
        let updatedMs = sqlite3_column_int64(stmt, 10)
        let updatedDate = Date(timeIntervalSince1970: Double(updatedMs) / 1000.0)

        var (model, effort) = parseOpenCodeModelField(rawModel)

        // Inspect recent assistant messages in session_message for last-turn context tokens & fallback model
        let msgSQL = """
        SELECT data FROM session_message
        WHERE session_id = ? AND type = 'assistant'
        ORDER BY seq DESC
        LIMIT 8;
        """
        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var msgStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, msgSQL, -1, &msgStmt, nil) == SQLITE_OK, let msgStmt = msgStmt {
            defer { sqlite3_finalize(msgStmt) }
            sqlite3_bind_text(msgStmt, 1, sessionId, -1, sqliteTransient)
            while sqlite3_step(msgStmt) == SQLITE_ROW {
                guard let jsonStr = sqliteText(msgStmt, 0),
                      let jsonData = jsonStr.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                    continue
                }
                if model.isEmpty {
                    if let modelObj = obj["model"] as? [String: Any] {
                        if let mid = modelObj["id"] as? String, !mid.isEmpty {
                            model = mid
                        }
                        if effort == nil,
                           let variant = modelObj["variant"] as? String,
                           !variant.isEmpty, variant.lowercased() != "default" {
                            effort = variant
                        }
                    } else if let mid = obj["modelID"] as? String, !mid.isEmpty {
                        model = mid
                    }
                }
                if usage.lastContextTokens == 0, let tokens = obj["tokens"] as? [String: Any] {
                    let inp = tokens["input"] as? Int ?? 0
                    let cacheObj = tokens["cache"] as? [String: Any]
                    let cacheRead = cacheObj?["read"] as? Int ?? 0
                    let cacheWrite = cacheObj?["write"] as? Int ?? 0
                    if inp + cacheRead + cacheWrite > 0 {
                        usage.lastContextTokens = inp + cacheRead + cacheWrite
                    }
                }
                if !model.isEmpty && usage.lastContextTokens > 0 {
                    break
                }
            }
        }

        usage.contextWindow = inferContextWindow(model: model, defaultWindow: 128_000)

        let isRunning = presence.runningAgents.contains(.opencode) || Date().timeIntervalSince(updatedDate) < 15
        let isInRex = presence.agentsInRex.contains(.opencode)

        return AgentSessionSnapshot(
            agent: .opencode,
            sessionId: sessionId,
            title: title,
            model: model.isEmpty ? "opencode" : model,
            effort: effort,
            cwd: directory,
            usage: usage,
            isRunning: isRunning,
            isThinking: false,
            isInRex: isInRex,
            lastUpdated: updatedDate,
            sourcePath: dbURL.path
        )
    }

    private func readOpenCodeV1(db: OpaquePointer, presence: RuntimeAgentPresence, dbURL: URL) -> AgentSessionSnapshot? {
        let sql = """
        SELECT id, title, directory, model,
               tokens_input, tokens_output, tokens_reasoning,
               tokens_cache_read, tokens_cache_write, cost, time_updated
        FROM session
        WHERE (tokens_input + tokens_output + tokens_cache_read) > 0
        ORDER BY time_updated DESC
        LIMIT 1;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let sessionId = sqliteText(stmt, 0) ?? "opencode"
        let title = sqliteText(stmt, 1).flatMap { $0.isEmpty ? nil : $0 } ?? "OpenCode"
        let directory = sqliteText(stmt, 2)
        let rawModel = sqliteText(stmt, 3) ?? ""

        var usage = TokenUsage()
        usage.inputTokens = Int(sqlite3_column_int64(stmt, 4))
        usage.outputTokens = Int(sqlite3_column_int64(stmt, 5))
        usage.reasoningTokens = Int(sqlite3_column_int64(stmt, 6))
        usage.cacheReadTokens = Int(sqlite3_column_int64(stmt, 7))
        usage.cacheWriteTokens = Int(sqlite3_column_int64(stmt, 8))
        usage.costUsd = sqlite3_column_double(stmt, 9)
        let updatedMs = sqlite3_column_int64(stmt, 10)
        let updatedDate = Date(timeIntervalSince1970: Double(updatedMs) / 1000.0)

        var (model, effort) = parseOpenCodeModelField(rawModel)

        // Query recent assistant messages with tokens for last-turn context estimate (skipping aborted 0-token messages)
        let msgSQL = "SELECT data FROM message WHERE session_id = ? AND data LIKE '%\"tokens\"%' ORDER BY time_updated DESC LIMIT 8;"
        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var msgStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, msgSQL, -1, &msgStmt, nil) == SQLITE_OK, let msgStmt = msgStmt {
            defer { sqlite3_finalize(msgStmt) }
            sqlite3_bind_text(msgStmt, 1, sessionId, -1, sqliteTransient)
            while sqlite3_step(msgStmt) == SQLITE_ROW {
                guard let jsonStr = sqliteText(msgStmt, 0),
                      let jsonData = jsonStr.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                    continue
                }
                if model.isEmpty, let mid = obj["modelID"] as? String {
                    model = mid
                }
                if let tokens = obj["tokens"] as? [String: Any] {
                    let inp = tokens["input"] as? Int ?? 0
                    let cacheObj = tokens["cache"] as? [String: Any]
                    let cacheRead = cacheObj?["read"] as? Int ?? 0
                    let cacheWrite = cacheObj?["write"] as? Int ?? 0
                    if inp + cacheRead + cacheWrite > 0 {
                        usage.lastContextTokens = inp + cacheRead + cacheWrite
                        break
                    }
                }
            }
        }

        usage.contextWindow = inferContextWindow(model: model, defaultWindow: 128_000)
        let isRunning = presence.runningAgents.contains(.opencode) || Date().timeIntervalSince(updatedDate) < 15
        let isInRex = presence.agentsInRex.contains(.opencode)

        return AgentSessionSnapshot(
            agent: .opencode,
            sessionId: sessionId,
            title: title,
            model: model.isEmpty ? "opencode" : model,
            effort: effort,
            cwd: directory,
            usage: usage,
            isRunning: isRunning,
            isThinking: false,
            isInRex: isInRex,
            lastUpdated: updatedDate,
            sourcePath: dbURL.path
        )
    }

    private func parseOpenCodeModelField(_ rawModel: String) -> (model: String, effort: String?) {
        var model = rawModel
        var effort: String?
        if let mData = rawModel.data(using: .utf8),
           let mObj = try? JSONSerialization.jsonObject(with: mData) as? [String: Any] {
            if let mid = mObj["id"] as? String {
                model = mid
            }
            if let variant = mObj["variant"] as? String, !variant.isEmpty, variant.lowercased() != "default" {
                effort = variant
            }
        }
        return (model, effort)
    }

    private func sqliteTableColumns(db: OpaquePointer, table: String) -> Set<String> {
        var cols = Set<String>()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else {
            return cols
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = sqliteText(stmt, 1) {
                cols.insert(name)
            }
        }
        return cols
    }

    private func sqliteText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    // MARK: - 5. CommandCode (~/.commandcode/projects/*/*.jsonl + ~/.commandcode/session-messages/*.json)

    private struct CommandCodeLiveSession {
        let endpointId: String
        let sessionId: String
        let pid: Int32
        let name: String?
        let model: String?
        let cwd: String?
        let state: String
        let stateSince: Date
        let updatedAt: Date
        let filePath: String

        var isThinking: Bool {
            state == "working" || state == "compacting"
        }
    }

    private func readCommandCode(presence: RuntimeAgentPresence) -> AgentSessionSnapshot? {
        let projectsDir = home.appendingPathComponent(".commandcode/projects")
        let candidates = recentJSONLFiles(in: projectsDir, maxDepth: 2, excludeSuffix: ".checkpoints.jsonl", limit: 12) ?? []
        let liveSessions = readCommandCodeLiveSessions()

        let isRunning = presence.runningAgents.contains(.commandcode) || !liveSessions.isEmpty
        let isInRex = presence.agentsInRex.contains(.commandcode)

        // Live sessions are sorted with active working/compacting first, then most recent state transition
        let primaryLive = liveSessions.first
        var liveBySessionId: [String: CommandCodeLiveSession] = [:]
        for session in liveSessions where !session.sessionId.isEmpty {
            if liveBySessionId[session.sessionId] == nil {
                liveBySessionId[session.sessionId] = session
            }
        }

        // 1. Prefer the exact transcript matching the active live CommandCode session
        if let live = primaryLive, !live.sessionId.isEmpty {
            let matchedFile = candidates.first(where: { $0.url.deletingPathExtension().lastPathComponent == live.sessionId })
                ?? findCommandCodeJSONL(sessionId: live.sessionId, in: projectsDir)
            if let file = matchedFile,
               let snap = loadCommandCodeSnapshot(file: file, isRunning: true, isInRex: isInRex) {
                if snap.usage.totalTokens > 0 || live.isThinking {
                    return applyCommandCodeLiveSession(live, to: snap)
                }
            } else if live.isThinking {
                // Turn 1 of a brand-new session: CommandCode only creates <sessionId>.jsonl on first turn commit
                return makeLiveOnlyCommandCodeSnapshot(live: live, isInRex: isInRex)
            }
        }

        // 2. Fall back to most recently updated JSONL transcripts with token usage
        for file in candidates {
            let liveRunning = isRunning || Date().timeIntervalSince(file.mtime) < 15
            guard let snap = loadCommandCodeSnapshot(file: file, isRunning: liveRunning, isInRex: isInRex) else {
                continue
            }
            if snap.usage.totalTokens > 0 {
                if let matchingLive = liveBySessionId[snap.sessionId] {
                    return applyCommandCodeLiveSession(matchingLive, to: snap)
                }
                if let anyLive = primaryLive {
                    return applyCommandCodeLiveState(anyLive.isThinking, to: snap, isRunning: true, isInRex: isInRex)
                }
                return snap
            }
        }

        // 3. No JSONL with usage yet, but a live CommandCode session exists
        if let live = primaryLive {
            return makeLiveOnlyCommandCodeSnapshot(live: live, isInRex: isInRex)
        }

        return nil
    }

    private func readCommandCodeLiveSessions() -> [CommandCodeLiveSession] {
        let registryDir = home.appendingPathComponent(".commandcode/session-messages")
        guard let files = try? fm.contentsOfDirectory(
            at: registryDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let now = Date()
        var live: [CommandCodeLiveSession] = []

        for url in files {
            let filename = url.lastPathComponent
            guard filename.hasSuffix(".json"),
                  !filename.hasPrefix(".tmp-"),
                  !filename.hasPrefix(".retired-") else {
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if (obj["closing"] as? Bool) == true { continue }

            let pid = Int32((obj["pid"] as? NSNumber)?.intValue ?? 0)
            guard pid > 0, isProcessAlive(pid) else { continue }

            let updatedMs = (obj["updatedAt"] as? NSNumber)?.doubleValue ?? 0
            let updatedAt = Date(timeIntervalSince1970: updatedMs / 1000.0)
            // Matches CommandCode's own 120s liveness threshold (heartbeat is every 5s)
            guard now.timeIntervalSince(updatedAt) < 120 else { continue }

            let stateSinceMs = (obj["stateSince"] as? NSNumber)?.doubleValue ?? updatedMs
            let stateSince = Date(timeIntervalSince1970: stateSinceMs / 1000.0)
            let endpointId = (obj["endpointId"] as? String) ?? url.deletingPathExtension().lastPathComponent
            let sessionId = (obj["sessionId"] as? String) ?? ""
            let state = ((obj["state"] as? String) ?? "idle").lowercased()
            let name = (obj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let model = (obj["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let cwd = (obj["cwd"] as? String).flatMap { $0.isEmpty ? nil : $0 }

            live.append(CommandCodeLiveSession(
                endpointId: endpointId,
                sessionId: sessionId,
                pid: pid,
                name: name,
                model: model,
                cwd: cwd,
                state: state,
                stateSince: stateSince,
                updatedAt: updatedAt,
                filePath: url.path
            ))
        }

        live.sort { lhs, rhs in
            if lhs.isThinking != rhs.isThinking { return lhs.isThinking }
            if lhs.stateSince != rhs.stateSince { return lhs.stateSince > rhs.stateSince }
            return lhs.updatedAt > rhs.updatedAt
        }
        return live
    }

    private func isProcessAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    private func findCommandCodeJSONL(sessionId: String, in projectsDir: URL) -> (url: URL, mtime: Date, size: UInt64)? {
        guard !sessionId.isEmpty,
              let dirs = try? fm.contentsOfDirectory(
                at: projectsDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return nil
        }
        let filename = "\(sessionId).jsonl"
        for dir in dirs {
            let candidate = dir.appendingPathComponent(filename)
            if let info = fileStat(candidate), info.size > 0 {
                return (candidate, info.mtime, info.size)
            }
        }
        return nil
    }

    private func loadCommandCodeSnapshot(
        file: (url: URL, mtime: Date, size: UInt64),
        isRunning: Bool,
        isInRex: Bool
    ) -> AgentSessionSnapshot? {
        if let cached = fileCache[file.url.path], cached.mtime == file.mtime, cached.size == file.size {
            return withLiveFlags(cached.snapshot, isRunning: isRunning, isInRex: isInRex)
        }
        guard let parsed = parseCommandCodeJSONL(file: file, isRunning: isRunning, isInRex: isInRex) else {
            return nil
        }
        fileCache[file.url.path] = FileCacheEntry(mtime: file.mtime, size: file.size, snapshot: parsed)
        return parsed
    }

    private func applyCommandCodeLiveSession(_ live: CommandCodeLiveSession, to snap: AgentSessionSnapshot) -> AgentSessionSnapshot {
        let resolvedModel = live.model ?? snap.model
        var usage = snap.usage
        if resolvedModel != snap.model {
            usage.contextWindow = inferContextWindow(model: resolvedModel, defaultWindow: 128_000)
        }
        let resolvedTitle = (snap.title == "CommandCode" && live.name != nil) ? live.name! : snap.title
        let resolvedCwd = snap.cwd ?? live.cwd
        let resolvedUpdated = live.isThinking ? max(snap.lastUpdated, live.stateSince) : snap.lastUpdated

        return AgentSessionSnapshot(
            agent: snap.agent,
            sessionId: snap.sessionId,
            title: resolvedTitle,
            model: resolvedModel,
            effort: snap.effort,
            cwd: resolvedCwd,
            usage: usage,
            isRunning: true,
            isThinking: live.isThinking,
            isInRex: snap.isInRex,
            lastUpdated: resolvedUpdated,
            sourcePath: snap.sourcePath
        )
    }

    private func applyCommandCodeLiveState(
        _ isThinking: Bool,
        to snap: AgentSessionSnapshot,
        isRunning: Bool,
        isInRex: Bool
    ) -> AgentSessionSnapshot {
        AgentSessionSnapshot(
            agent: snap.agent,
            sessionId: snap.sessionId,
            title: snap.title,
            model: snap.model,
            effort: snap.effort,
            cwd: snap.cwd,
            usage: snap.usage,
            isRunning: isRunning,
            isThinking: isThinking,
            isInRex: isInRex,
            lastUpdated: snap.lastUpdated,
            sourcePath: snap.sourcePath
        )
    }

    private func makeLiveOnlyCommandCodeSnapshot(live: CommandCodeLiveSession, isInRex: Bool) -> AgentSessionSnapshot {
        let model = live.model ?? "commandcode"
        var usage = TokenUsage()
        usage.contextWindow = inferContextWindow(model: model, defaultWindow: 128_000)
        return AgentSessionSnapshot(
            agent: .commandcode,
            sessionId: live.sessionId.isEmpty ? live.endpointId : live.sessionId,
            title: live.name ?? "CommandCode",
            model: model,
            effort: nil,
            cwd: live.cwd,
            usage: usage,
            isRunning: true,
            isThinking: live.isThinking,
            isInRex: isInRex,
            lastUpdated: live.stateSince,
            sourcePath: live.filePath
        )
    }

    private func parseCommandCodeJSONL(file: (url: URL, mtime: Date, size: UInt64), isRunning: Bool, isInRex: Bool) -> AgentSessionSnapshot? {
        guard let data = try? Data(contentsOf: file.url),
              let content = String(data: data, encoding: .utf8) else {
            return nil
        }

        var usage = TokenUsage()
        var model = ""
        var effort: String?
        var cwd: String?
        let sessionId = file.url.deletingPathExtension().lastPathComponent
        var title = "CommandCode"

        // Optional sibling .meta.json for human-readable title
        let metaURL = file.url.deletingPathExtension().appendingPathExtension("meta.json")
        if let metaData = try? Data(contentsOf: metaURL),
           let metaObj = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
           let metaTitle = metaObj["title"] as? String, !metaTitle.isEmpty {
            title = metaTitle
        }

        var logIndicatesThinking = false

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            let needsState = line.contains("\"usage\"") ||
                line.contains("\"type\":\"message\"") ||
                line.contains("\"type\": \"message\"") ||
                line.contains("\"type\":\"session\"") ||
                line.contains("\"type\": \"session\"")
            guard needsState,
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            if (obj["type"] as? String) == "session",
               let dir = obj["cwd"] as? String, !dir.isEmpty {
                cwd = dir
            }

            if (obj["type"] as? String) == "message",
               let msg = obj["message"] as? [String: Any] {
                let role = (msg["role"] as? String ?? "").lowercased()
                if role == "user" || role == "tool" || role == "toolresult" {
                    logIndicatesThinking = true
                } else if role == "assistant" {
                    let stopReason = ((msg["stopReason"] as? String) ?? (msg["stop_reason"] as? String) ?? "").lowercased()
                    let hasToolUseBlock: Bool
                    if let blocks = msg["content"] as? [[String: Any]] {
                        hasToolUseBlock = blocks.contains { block in
                            let bType = (block["type"] as? String ?? "").lowercased()
                            return bType == "tool_use" || bType == "tooluse"
                        }
                    } else {
                        hasToolUseBlock = false
                    }
                    logIndicatesThinking = (stopReason == "tooluse" || stopReason == "tool_use" || hasToolUseBlock)
                }
            }

            guard let usageObj = obj["usage"] as? [String: Any] else {
                continue
            }
            if let m = obj["model"] as? String, !m.isEmpty {
                model = m
            }
            if let e = (obj["reasoningEffort"] as? String) ?? (obj["effort"] as? String), !e.isEmpty {
                effort = e
            }
            let rawInput = usageObj["inputTokens"] as? Int ?? 0
            let output = usageObj["outputTokens"] as? Int ?? 0
            let cacheRead = usageObj["cacheReadTokens"] as? Int ?? 0
            let cacheWrite = usageObj["cacheWriteTokens"] as? Int ?? 0
            let cost = usageObj["costUsd"] as? Double ?? 0

            // CommandCode inputTokens includes cacheReadTokens on cached turns
            let nonCachedInput = (cacheRead > 0 && rawInput >= cacheRead) ? (rawInput - cacheRead) : rawInput
            usage.inputTokens += max(0, nonCachedInput)
            usage.cacheReadTokens += max(0, cacheRead)
            usage.cacheWriteTokens += max(0, cacheWrite)
            usage.outputTokens += max(0, output)
            usage.costUsd += cost

            if rawInput > 0 {
                usage.lastContextTokens = rawInput
            }
        }

        usage.contextWindow = inferContextWindow(model: model, defaultWindow: 128_000)

        let isThinking = isRunning && logIndicatesThinking && Date().timeIntervalSince(file.mtime) < 300

        return AgentSessionSnapshot(
            agent: .commandcode,
            sessionId: sessionId,
            title: title,
            model: model.isEmpty ? "commandcode" : model,
            effort: effort,
            cwd: cwd,
            usage: usage,
            isRunning: isRunning,
            isThinking: isThinking,
            isInRex: isInRex,
            lastUpdated: file.mtime,
            sourcePath: file.url.path
        )
    }

    // MARK: - Helpers

    private func recentJSONLFiles(
        in root: URL,
        maxDepth: Int,
        excludeSuffix: String?,
        limit: Int
    ) -> [(url: URL, mtime: Date, size: UInt64)]? {
        guard fm.fileExists(atPath: root.path) else { return nil }
        var found: [(url: URL, mtime: Date, size: UInt64)] = []
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        // Sort project directories by most recent modification first so we inspect hot projects immediately
        let sortedDirs = projectDirs.sorted { a, b in
            let ma = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let mb = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return ma > mb
        }

        for dir in sortedDirs.prefix(15) {
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for url in files {
                guard url.pathExtension == "jsonl" else { continue }
                if let excl = excludeSuffix, url.lastPathComponent.hasSuffix(excl) { continue }
                guard let info = fileStat(url), info.size > 0 else { continue }
                found.append((url, info.mtime, info.size))
            }
        }
        found.sort { $0.mtime > $1.mtime }
        return Array(found.prefix(limit))
    }

    private func fileStat(_ url: URL) -> (mtime: Date, size: UInt64)? {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        return (mtime, size)
    }

    private static func detectAntigravityThinking(lastLine: Substring?) -> Bool {
        guard let lastLine = lastLine,
              let data = lastLine.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        let type = (obj["type"] as? String ?? "").uppercased()
        let status = (obj["status"] as? String ?? "").uppercased()
        if status == "RUNNING" || status == "PENDING" || status == "IN_PROGRESS" {
            return true
        }
        if type == "PLANNER_RESPONSE" {
            let toolCalls = obj["tool_calls"] as? [[String: Any]]
            return toolCalls?.isEmpty == false
        }
        if type == "USER_INPUT" || type == "GENERIC" || type == "SYSTEM_MESSAGE" {
            return status != "CANCELLED" && status != "CANCELED" && status != "ERROR"
        }
        return false
    }

    private func withLiveFlags(_ s: AgentSessionSnapshot, isRunning: Bool, isInRex: Bool) -> AgentSessionSnapshot {
        let liveThinking = isRunning && s.isThinking && Date().timeIntervalSince(s.lastUpdated) < 300
        return AgentSessionSnapshot(
            agent: s.agent,
            sessionId: s.sessionId,
            title: s.title,
            model: s.model,
            effort: s.effort,
            cwd: s.cwd,
            usage: s.usage,
            isRunning: isRunning,
            isThinking: liveThinking,
            isInRex: isInRex,
            lastUpdated: s.lastUpdated,
            sourcePath: s.sourcePath
        )
    }

    private func inferContextWindow(model: String, defaultWindow: Int) -> Int {
        let m = model.lowercased()
        if m.contains("gemini") { return 1_000_000 }
        if m.contains("claude") || m.contains("sonnet") || m.contains("opus") || m.contains("haiku") { return 200_000 }
        if m.contains("gpt-5") || m.contains("gpt-6") || m.contains("o3") || m.contains("o4") { return 258_400 }
        if m.contains("deepseek") { return 128_000 }
        return defaultWindow
    }
}
