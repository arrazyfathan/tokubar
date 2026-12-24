import AppKit
import Foundation

enum AgentKind: String, CaseIterable, Codable, Hashable {
    case antigravity
    case claude
    case codex
    case opencode
    case commandcode

    var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .opencode: return "OpenCode"
        case .commandcode: return "CommandCode"
        }
    }

    var shortName: String {
        switch self {
        case .antigravity: return "AGY"
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .opencode: return "OpenCode"
        case .commandcode: return "CommandCode"
        }
    }

    var symbolName: String {
        return "sparkles"
    }

    /// OpenCode icon is a white monochrome glyph; others are full self-contained brand marks.
    var isMonochromeIcon: Bool {
        self == .opencode
    }

    func brandIcon(pointSize: CGFloat, forLightBackground: Bool = false) -> NSImage? {
        return AgentIconLoader.shared.icon(for: self, pointSize: pointSize, forLightBackground: forLightBackground)
    }

    var accentColor: NSColor {
        switch self {
        case .antigravity: return NSColor(calibratedRed: 0.34, green: 0.65, blue: 1.00, alpha: 1.0)
        case .claude: return NSColor(calibratedRed: 0.94, green: 0.56, blue: 0.36, alpha: 1.0)
        case .codex: return NSColor(calibratedRed: 0.30, green: 0.85, blue: 0.62, alpha: 1.0)
        case .opencode: return NSColor(calibratedRed: 0.72, green: 0.56, blue: 1.00, alpha: 1.0)
        case .commandcode: return NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.28, alpha: 1.0)
        }
    }
}

final class AgentIconLoader {
    static let shared = AgentIconLoader()
    private var rawImages: [AgentKind: NSImage] = [:]

    func icon(for kind: AgentKind, pointSize: CGFloat, forLightBackground: Bool) -> NSImage? {
        let base: NSImage
        if let cached = rawImages[kind] {
            base = cached
        } else if let url = Bundle.main.url(forResource: kind.rawValue, withExtension: "png", subdirectory: "Icons"),
                  let loaded = NSImage(contentsOf: url) {
            rawImages[kind] = loaded
            base = loaded
        } else if let fallback = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: kind.displayName) {
            return fallback
        } else {
            return nil
        }

        guard let copy = base.copy() as? NSImage else { return base }
        copy.size = NSSize(width: pointSize, height: pointSize)
        // Adapt white monochrome glyphs automatically when rendered on adaptive Light/Dark macOS chrome
        copy.isTemplate = forLightBackground && kind.isMonochromeIcon
        return copy
    }
}

enum TouchBarSection: String, CaseIterable, Codable, Hashable {
    case agentBadge
    case fiveHourLimit
    case weeklyLimit
    case contextWindow
    case cost
    case inputTokens
    case outputTokens
    case cacheTokens
    case totalTokens

    static let defaultOrder: [TouchBarSection] = [
        .agentBadge,
        .fiveHourLimit,
        .weeklyLimit,
        .contextWindow,
        .cost,
        .inputTokens,
        .outputTokens,
        .cacheTokens,
        .totalTokens,
    ]

    var title: String {
        switch self {
        case .agentBadge: return "Agent & Model"
        case .fiveHourLimit: return "5-Hour Limit"
        case .weeklyLimit: return "Weekly Limit"
        case .contextWindow: return "Context Window"
        case .cost: return "Session Cost"
        case .inputTokens: return "Input Tokens"
        case .outputTokens: return "Output Tokens"
        case .cacheTokens: return "Cache Tokens"
        case .totalTokens: return "Total Tokens"
        }
    }

    var shortTag: String {
        switch self {
        case .agentBadge: return "MODEL"
        case .fiveHourLimit: return "5H"
        case .weeklyLimit: return "7D"
        case .contextWindow: return "CTX"
        case .cost: return "$"
        case .inputTokens: return "IN"
        case .outputTokens: return "OUT"
        case .cacheTokens: return "CACHE"
        case .totalTokens: return "TOT"
        }
    }

    var badgeColor: NSColor {
        switch self {
        case .agentBadge: return NSColor(calibratedRed: 0.34, green: 0.65, blue: 1.00, alpha: 1.0)
        case .fiveHourLimit: return NSColor(calibratedRed: 0.25, green: 0.84, blue: 0.50, alpha: 1.0)
        case .weeklyLimit: return NSColor(calibratedRed: 0.22, green: 0.78, blue: 0.62, alpha: 1.0)
        case .contextWindow: return NSColor(calibratedRed: 0.45, green: 0.62, blue: 1.00, alpha: 1.0)
        case .cost: return NSColor(calibratedRed: 0.96, green: 0.72, blue: 0.22, alpha: 1.0)
        case .inputTokens: return NSColor(calibratedRed: 0.62, green: 0.66, blue: 0.74, alpha: 1.0)
        case .outputTokens: return NSColor(calibratedRed: 0.32, green: 0.76, blue: 0.98, alpha: 1.0)
        case .cacheTokens: return NSColor(calibratedRed: 0.38, green: 0.84, blue: 0.56, alpha: 1.0)
        case .totalTokens: return NSColor(calibratedRed: 0.70, green: 0.56, blue: 1.00, alpha: 1.0)
        }
    }

    var defaultEnabled: Bool {
        switch self {
        case .agentBadge, .fiveHourLimit, .weeklyLimit, .contextWindow, .cost:
            return true
        case .inputTokens, .outputTokens, .cacheTokens, .totalTokens:
            return false
        }
    }
}

enum ThemeMode: String, CaseIterable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

struct TokenUsage: Equatable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cacheReadTokens: Int = 0
    var cacheWriteTokens: Int = 0
    var reasoningTokens: Int = 0
    var lastContextTokens: Int = 0
    var contextWindow: Int = 0
    var costUsd: Double = 0
    var rateLimitPrimaryPercent: Double? = nil
    var rateLimitSecondaryPercent: Double? = nil

    var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
    }

    var hasRateLimits: Bool {
        rateLimitPrimaryPercent != nil || rateLimitSecondaryPercent != nil
    }

    var contextPercent: Double? {
        guard contextWindow > 0, lastContextTokens > 0 else { return nil }
        return min(1.0, Double(lastContextTokens) / Double(contextWindow))
    }

    static func formatCount(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.2fM", Double(value) / 1_000_000.0)
        } else if value >= 10_000 {
            return String(format: "%.1fk", Double(value) / 1_000.0)
        } else if value >= 1_000 {
            return String(format: "%.2fk", Double(value) / 1_000.0)
        }
        return "\(value)"
    }

    static func formatCompact(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000.0)
        } else if value >= 1_000 {
            return String(format: "%.0fk", Double(value) / 1_000.0)
        }
        return "\(value)"
    }

    static func formatCost(_ cost: Double) -> String? {
        guard cost > 0.0001 else { return nil }
        if cost >= 1.0 {
            return String(format: "$%.2f", cost)
        }
        return String(format: "$%.3f", cost)
    }
}

enum ModelNameFormatter {
    private static let effortDisplayMap: [String: String] = [
        "minimal": "Minimal",
        "low": "Low",
        "medium": "Medium",
        "med": "Medium",
        "high": "High",
        "xhigh": "XHigh",
        "extra_high": "XHigh",
        "max": "Max",
    ]

    private static let geminiCodenameSet: Set<String> = [
        "neon", "carbon", "hydrogen", "helium", "lithium", "argon", "krypton", "xenon", "orchestrator"
    ]

    private static let specialTokens: [String: String] = [
        "gpt": "GPT",
        "glm": "GLM",
        "deepseek": "DeepSeek",
        "gemini": "Gemini",
        "claude": "Claude",
        "sonnet": "Sonnet",
        "opus": "Opus",
        "haiku": "Haiku",
        "codex": "Codex",
        "flash": "Flash",
        "pro": "Pro",
        "lite": "Lite",
        "fast": "Fast",
        "mini": "Mini",
        "nano": "Nano",
        "ultra": "Ultra",
        "thinking": "Thinking",
        "astra": "Astra",
        "sol": "Sol",
    ]

    static func format(model rawModel: String, effort explicitEffort: String?) -> String {
        var cleaned = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if let slash = cleaned.lastIndex(of: "/") {
            cleaned = String(cleaned[cleaned.index(after: slash)...])
        }
        if cleaned.isEmpty { return "Unknown" }

        var parts = cleaned
            .replacingOccurrences(of: "_", with: "-")
            .split(separator: "-")
            .map(String.init)

        parts.removeAll { tok in
            let lower = tok.lowercased()
            if lower == "tiered" || lower == "preview" || lower == "latest" || lower == "exp" {
                return true
            }
            if (tok.count == 4 || tok.count == 8), tok.allSatisfy(\.isNumber) {
                return true
            }
            return false
        }

        var resolvedEffort = normalizeEffort(explicitEffort)
        if let last = parts.last, let embedded = normalizeEffort(last) {
            if resolvedEffort == nil {
                resolvedEffort = embedded
            }
            parts.removeLast()
        }

        if parts.count >= 3,
           parts[0].lowercased() == "gemini",
           parts[1].allSatisfy({ $0.isNumber || $0 == "." }),
           geminiCodenameSet.contains(parts[2].lowercased()) {
            parts.remove(at: 1)
        }

        var displayTokens: [String] = []
        var i = 0
        while i < parts.count {
            let cur = parts[i]
            let lower = cur.lowercased()

            if lower == "gpt", i + 1 < parts.count, parts[i + 1].first?.isNumber == true {
                displayTokens.append("GPT-\(parts[i + 1])")
                i += 2
                continue
            }

            if lower == "glm", i + 1 < parts.count, parts[i + 1].first?.isNumber == true {
                displayTokens.append("GLM-\(parts[i + 1])")
                i += 2
                continue
            }

            if cur.allSatisfy(\.isNumber),
               i + 1 < parts.count,
               parts[i + 1].allSatisfy(\.isNumber),
               cur.count <= 2, parts[i + 1].count <= 2 {
                displayTokens.append("\(cur).\(parts[i + 1])")
                i += 2
                continue
            }

            if lower.hasPrefix("v"), lower.dropFirst().first?.isNumber == true {
                displayTokens.append("V" + cur.dropFirst())
                i += 1
                continue
            }

            if let mapped = specialTokens[lower] {
                displayTokens.append(mapped)
            } else {
                displayTokens.append(cur.prefix(1).uppercased() + cur.dropFirst().lowercased())
            }
            i += 1
        }

        var name = displayTokens.joined(separator: " ")
        if name.isEmpty { name = cleaned }

        if let eff = resolvedEffort {
            return "\(name) · \(eff)"
        }
        return name
    }

    private static func normalizeEffort(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty,
              raw != "default",
              raw != "none" else {
            return nil
        }
        return effortDisplayMap[raw]
    }
}

struct AgentSessionSnapshot: Equatable {
    let agent: AgentKind
    let sessionId: String
    let title: String
    let model: String
    let effort: String?
    let cwd: String?
    let usage: TokenUsage
    let isRunning: Bool
    let isThinking: Bool
    let isInRex: Bool
    let lastUpdated: Date
    let sourcePath: String

    var formattedModel: String {
        ModelNameFormatter.format(model: model, effort: effort)
    }

    var shortModel: String {
        let pretty = formattedModel
        if pretty.count > 36 {
            return String(pretty.prefix(35)) + "…"
        }
        return pretty
    }
}

enum TouchBarDisplayMode: String, CaseIterable {
    case auto = "auto"
    case always = "always"
    case trayOnly = "trayOnly"

    var label: String {
        switch self {
        case .auto: return "Auto (Desktop Agents & Rex)"
        case .always: return "Always Show on Touch Bar"
        case .trayOnly: return "Control Strip Pill Only"
        }
    }
}

final class Preferences {
    static let shared = Preferences()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let displayMode = "tokubar.displayMode"
        static let themeMode = "tokubar.themeMode"
        static let sectionOrder = "tokubar.sectionOrder"
        static let sectionEnabledPrefix = "tokubar.section.enabled."
        static let showMenuBarIcon = "tokubar.showMenuBarIcon"
        static let showControlStripPill = "tokubar.showControlStripPill"
        static let hideTouchBarCloseButton = "tokubar.hideTouchBarCloseButton"
        static let dynamicBrandGlow = "tokubar.dynamicBrandGlow"
        static let liquidGlassBadge = "tokubar.liquidGlassBadge"
        static let badgeCornerRadius = "tokubar.badgeCornerRadius"
        static let showInRexWhenIdle = "tokubar.showInRexWhenIdle"
        static let showStatusDot = "tokubar.showStatusDot"
        static let showAgentName = "tokubar.showAgentName"
        static let showAgentSwitcher = "tokubar.showAgentSwitcher"
        static let pinnedAgent = "tokubar.pinnedAgent"
    }

    var displayMode: TouchBarDisplayMode {
        get {
            guard let raw = defaults.string(forKey: Keys.displayMode),
                  let mode = TouchBarDisplayMode(rawValue: raw) else {
                return .auto
            }
            return mode
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.displayMode) }
    }

    var themeMode: ThemeMode {
        get {
            guard let raw = defaults.string(forKey: Keys.themeMode),
                  let mode = ThemeMode(rawValue: raw) else {
                return .system
            }
            return mode
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.themeMode) }
    }

    var sectionOrder: [TouchBarSection] {
        get {
            guard let raw = defaults.stringArray(forKey: Keys.sectionOrder) else {
                return TouchBarSection.defaultOrder
            }
            var seen = Set<TouchBarSection>()
            var resolved: [TouchBarSection] = []
            for item in raw {
                if let sec = TouchBarSection(rawValue: item), !seen.contains(sec) {
                    seen.insert(sec)
                    resolved.append(sec)
                }
            }
            for fallback in TouchBarSection.defaultOrder where !seen.contains(fallback) {
                resolved.append(fallback)
            }
            return resolved
        }
        set {
            defaults.set(newValue.map(\.rawValue), forKey: Keys.sectionOrder)
        }
    }

    func isSectionEnabled(_ section: TouchBarSection) -> Bool {
        let key = Keys.sectionEnabledPrefix + section.rawValue
        if defaults.object(forKey: key) == nil {
            return section.defaultEnabled
        }
        return defaults.bool(forKey: key)
    }

    func setSectionEnabled(_ section: TouchBarSection, enabled: Bool) {
        let key = Keys.sectionEnabledPrefix + section.rawValue
        defaults.set(enabled, forKey: key)
    }

    func resetSectionOrder() {
        defaults.removeObject(forKey: Keys.sectionOrder)
    }

    var showMenuBarIcon: Bool {
        get { bool(forKey: Keys.showMenuBarIcon, default: true) }
        set { defaults.set(newValue, forKey: Keys.showMenuBarIcon) }
    }

    var showControlStripPill: Bool {
        get { bool(forKey: Keys.showControlStripPill, default: true) }
        set { defaults.set(newValue, forKey: Keys.showControlStripPill) }
    }

    var hideTouchBarCloseButton: Bool {
        get { bool(forKey: Keys.hideTouchBarCloseButton, default: false) }
        set { defaults.set(newValue, forKey: Keys.hideTouchBarCloseButton) }
    }

    var dynamicBrandGlow: Bool {
        get { bool(forKey: Keys.dynamicBrandGlow, default: false) }
        set { defaults.set(newValue, forKey: Keys.dynamicBrandGlow) }
    }

    var liquidGlassBadge: Bool {
        get { bool(forKey: Keys.liquidGlassBadge, default: false) }
        set { defaults.set(newValue, forKey: Keys.liquidGlassBadge) }
    }

    /// Model badge corner radius in points (`0` = square, `6.5` = default squircle, `12` = full pill).
    var badgeCornerRadius: Double {
        get {
            if defaults.object(forKey: Keys.badgeCornerRadius) == nil { return 6.5 }
            return min(12.0, max(0.0, defaults.double(forKey: Keys.badgeCornerRadius)))
        }
        set {
            let clamped = min(12.0, max(0.0, newValue))
            defaults.set(clamped, forKey: Keys.badgeCornerRadius)
        }
    }

    var showInRexWhenIdle: Bool {
        get { bool(forKey: Keys.showInRexWhenIdle, default: false) }
        set { defaults.set(newValue, forKey: Keys.showInRexWhenIdle) }
    }

    var showStatusDot: Bool {
        get { bool(forKey: Keys.showStatusDot, default: true) }
        set { defaults.set(newValue, forKey: Keys.showStatusDot) }
    }

    var showAgentName: Bool {
        get { bool(forKey: Keys.showAgentName, default: true) }
        set { defaults.set(newValue, forKey: Keys.showAgentName) }
    }

    var showAgentSwitcher: Bool {
        get { bool(forKey: Keys.showAgentSwitcher, default: false) }
        set { defaults.set(newValue, forKey: Keys.showAgentSwitcher) }
    }

    var pinnedAgent: AgentKind? {
        get {
            guard let raw = defaults.string(forKey: Keys.pinnedAgent) else { return nil }
            return AgentKind(rawValue: raw)
        }
        set {
            if let value = newValue {
                defaults.set(value.rawValue, forKey: Keys.pinnedAgent)
            } else {
                defaults.removeObject(forKey: Keys.pinnedAgent)
            }
        }
    }

    private func bool(forKey key: String, default defaultValue: Bool) -> Bool {
        if defaults.object(forKey: key) == nil { return defaultValue }
        return defaults.bool(forKey: key)
    }
}
