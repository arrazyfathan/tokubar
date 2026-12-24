import AppKit
import Foundation

if CommandLine.arguments.contains("--check-update") {
    print(AppUpdater.shared.checkSyncForCLI())
    exit(0)
}

if CommandLine.arguments.contains("--dump") {
    let frontApp = NSWorkspace.shared.frontmostApplication
    let frontBundle = frontApp?.bundleIdentifier
    let frontName = frontApp?.localizedName
    let monitor = ProcessAndRexMonitor()
    let reader = AgentUsageReader()
    let presence = monitor.snapshot(frontmostBundleID: frontBundle, frontmostAppName: frontName)
    let snapshots = reader.readAll(presence: presence)

    print("DFR Touch Bar Bridge Available: \(DFRBridge.shared.isAvailable)")
    print("Frontmost App: \(frontBundle ?? "none") (\(frontName ?? "none")) -> desktopAgent=\(presence.frontmostDesktopAgent?.rawValue ?? "none")")
    print("Running Agents: \(presence.runningAgents.map(\.rawValue).sorted())")
    print("Agents In Rex: \(presence.agentsInRex.map(\.rawValue).sorted())")
    print("--- Agent Snapshots (\(snapshots.count)) ---")
    let df = ISO8601DateFormatter()
    for s in snapshots {
        let pct = s.usage.contextPercent.map { "\(Int(($0 * 100).rounded()))%" } ?? "n/a"
        let cost = TokenUsage.formatCost(s.usage.costUsd) ?? "-"
        var rl = ""
        if let p = s.usage.rateLimitPrimaryPercent { rl += " 5h=\(Int(p.rounded()))%" }
        if let w = s.usage.rateLimitSecondaryPercent { rl += " 7d=\(Int(w.rounded()))%" }
        print("[\(s.agent.shortName)] running=\(s.isRunning) thinking=\(s.isThinking) inRex=\(s.isInRex) model=\"\(s.formattedModel)\" in=\(TokenUsage.formatCount(s.usage.inputTokens)) out=\(TokenUsage.formatCount(s.usage.outputTokens)) cache=\(TokenUsage.formatCount(s.usage.cacheReadTokens)) tot=\(TokenUsage.formatCount(s.usage.totalTokens)) ctx=\(pct)\(rl) cost=\(cost) updated=\(df.string(from: s.lastUpdated))")
    }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
