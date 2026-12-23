import AppKit
import Foundation

struct RuntimeAgentPresence: Equatable {
    var runningAgents: Set<AgentKind> = []
    var agentsInRex: Set<AgentKind> = []
    var frontmostBundleID: String?
    var frontmostAppName: String?
    var frontmostDesktopAgent: AgentKind?

    var isAntigravityFrontmost: Bool {
        frontmostDesktopAgent == .antigravity
    }
    var isRexFrontmost: Bool {
        frontmostBundleID == "com.superlogical.rex"
    }
    var isOtherTerminalFrontmost: Bool {
        guard let bid = frontmostBundleID else { return false }
        return Self.otherTerminalBundleIDs.contains(bid)
    }
    var hasAnyRunningAgent: Bool {
        !runningAgents.isEmpty
    }
    var hasRunningAgentInRex: Bool {
        !agentsInRex.isEmpty
    }

    static let otherTerminalBundleIDs: Set<String> = [
        "com.mitchellh.ghostty",
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
    ]
}

final class ProcessAndRexMonitor {
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    static func desktopAgent(forBundleID bundleID: String?, appName: String? = nil) -> AgentKind? {
        let bid = (bundleID ?? "").lowercased()
        let name = (appName ?? "").lowercased()

        // Never classify ourselves or terminals as a desktop agent app
        if bid == "com.tokubar.app" || bid == "com.agentbar.app" || bid == "com.superlogical.rex" {
            return nil
        }

        // Antigravity Desktop
        if bid == "com.google.antigravity" || bid.contains("antigravity") || name == "antigravity" {
            return .antigravity
        }

        // Codex Desktop (ChatGPT / Codex app)
        if bid == "com.openai.codex" || bid.contains(".codex") || name == "codex" {
            return .codex
        }

        // Claude Desktop
        if bid == "com.anthropic.claudefordesktop" ||
            bid.hasPrefix("com.anthropic.claude") ||
            name == "claude" {
            return .claude
        }

        // OpenCode Desktop
        if bid.contains("opencode") || name == "opencode" {
            return .opencode
        }

        // CommandCode Desktop
        if bid.contains("commandcode") || bid.contains("command-code") || name == "commandcode" || name == "command code" {
            return .commandcode
        }

        return nil
    }

    func snapshot(frontmostBundleID: String?, frontmostAppName: String? = nil) -> RuntimeAgentPresence {
        var result = RuntimeAgentPresence()
        result.frontmostBundleID = frontmostBundleID
        result.frontmostAppName = frontmostAppName
        result.frontmostDesktopAgent = Self.desktopAgent(forBundleID: frontmostBundleID, appName: frontmostAppName)

        let procTable = readProcessTable()
        var parentByPID: [Int32: Int32] = [:]
        var rexPIDs: Set<Int32> = []

        for entry in procTable {
            parentByPID[entry.pid] = entry.ppid
            let lower = entry.args.lowercased()
            if lower.contains("/rex.app/") ||
                lower.contains("rex server.app") ||
                lower.contains("/rex server") ||
                lower.hasSuffix("/rex") ||
                lower.contains("/rex ") {
                rexPIDs.insert(entry.pid)
            }
        }

        func isDescendantOfRex(_ pid: Int32) -> Bool {
            var cur = pid
            var depth = 0
            while depth < 24 {
                if rexPIDs.contains(cur) { return true }
                guard let parent = parentByPID[cur], parent > 1, parent != cur else { break }
                cur = parent
                depth += 1
            }
            return false
        }

        for entry in procTable {
            if entry.pid == ownPID { continue }
            guard let kind = classifyAgent(args: entry.args) else { continue }
            result.runningAgents.insert(kind)
            if isDescendantOfRex(entry.pid) {
                result.agentsInRex.insert(kind)
            }
        }

        // If a supported desktop agent app is currently focused, mark it running
        if let frontAgent = result.frontmostDesktopAgent {
            result.runningAgents.insert(frontAgent)
        }

        return result
    }

    private struct ProcEntry {
        let pid: Int32
        let ppid: Int32
        let args: String
    }

    private func readProcessTable() -> [ProcEntry] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,ppid=,args="]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var entries: [ProcEntry] = []
        entries.reserveCapacity(256)

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 3,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else {
                continue
            }
            entries.append(ProcEntry(pid: pid, ppid: ppid, args: String(parts[2])))
        }
        return entries
    }

    private func classifyAgent(args: String) -> AgentKind? {
        let lower = args.lowercased()

        // Skip shell wrappers, permanent background daemons, inspection tools, and ourselves
        if lower.contains("tokubar") ||
            lower.contains("agentbar") ||
            lower.hasPrefix("/bin/ps ") ||
            lower.hasPrefix("grep ") ||
            lower.hasPrefix("pgrep ") ||
            lower.contains("app-server") ||
            lower.contains("--managed-daemon") ||
            lower.contains("pid-update-loop") ||
            lower.contains("serve --service") {
            return nil
        }

        let tokens = args.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard let first = tokens.first else { return nil }
        let execName = URL(fileURLWithPath: String(first)).lastPathComponent.lowercased()
        let secondPath = tokens.count > 1 ? String(tokens[1]).lowercased() : ""
        let secondName = tokens.count > 1 ? URL(fileURLWithPath: String(tokens[1])).lastPathComponent.lowercased() : ""

        // Antigravity CLI (`agy`) or Desktop (`Antigravity.app`)
        if execName == "agy" ||
            execName == "antigravity" ||
            lower.contains("/antigravity.app/contents/macos/antigravity") ||
            (lower.contains("antigravity") && lower.contains("language_server")) {
            return .antigravity
        }

        // Claude CLI (`claude`) or Desktop (`Claude.app`)
        if execName == "claude" ||
            secondName == "claude" ||
            lower.contains("/claude.app/contents/macos/claude") ||
            secondPath.contains("@anthropic-ai/claude-code") ||
            secondPath.contains("/claude-code/") {
            return .claude
        }

        // Codex CLI (`codex`) or Desktop (`Codex.app` / `ChatGPT.app`)
        if execName == "codex" ||
            secondName == "codex" ||
            lower.contains("/codex.app/contents/macos/codex") ||
            secondPath.contains("@openai/codex") ||
            lower.contains("/codex/codex") {
            return .codex
        }

        // OpenCode CLI (`opencode`) or Desktop (`OpenCode.app`)
        if execName == "opencode" ||
            secondName == "opencode" ||
            lower.contains("/opencode.app/contents/macos/opencode") ||
            lower.contains("/.opencode/bin/opencode") {
            return .opencode
        }

        // CommandCode CLI (`commandcode` / `command-code`) or Desktop (`CommandCode.app`)
        if execName == "commandcode" ||
            execName == "command-code" ||
            secondName == "commandcode" ||
            secondName == "command-code" ||
            lower.contains("/commandcode.app/contents/macos/") ||
            secondPath.contains("/command-code/") {
            return .commandcode
        }

        return nil
    }
}
