import AppKit
import CoreImage
import Foundation
import QuartzCore

private extension NSTouchBarItem.Identifier {
    static let trayItem = NSTouchBarItem.Identifier("com.tokubar.tray")
    static let tokenDashboard = NSTouchBarItem.Identifier("com.tokubar.dashboard")
    static let hiddenCloseButton = NSTouchBarItem.Identifier("com.tokubar.hiddenCloseButton")
}

private final class TouchBarDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Reusable 30pt-high OLED Touch Bar dashboard strip used on BOTH the real physical Touch Bar
/// and the interactive MacBook Pro Touch Bar preview inside TokuBar's window.
/// Dynamically orders sections according to `Preferences.shared.sectionOrder`.
final class TokenDashboardView: NSView {
    private let containerStack = NSStackView()

    // Section 1: Agent & Model badge
    private let badgeContainer = ThinkingGlowBadgeView()
    private let statusDot = NSView()
    private let agentIconView = NSImageView()
    private let agentLabel = NSTextField(labelWithString: "AGY")
    private let modelLabel = NSTextField(labelWithString: "")

    // Other reorderable sections
    private let primaryLimitGauge = LimitGaugeView(label: "5H")
    private let weeklyLimitGauge = LimitGaugeView(label: "7D")
    private let ctxGauge = LimitGaugeView(label: "CTX")
    private let inPill = MetricPillView(label: "IN")
    private let outPill = MetricPillView(label: "OUT")
    private let cachePill = MetricPillView(label: "CACHE")
    private let totalContainer = NSView()
    private let totalPill = MetricPillView(label: "TOT")
    private let deltaClipView = NSView()
    private let deltaLabel = NSTextField(labelWithString: "")
    private var deltaWidthConstraint: NSLayoutConstraint?
    private let costLabel = NSTextField(labelWithString: "")

    private var currentOrder: [TouchBarSection] = []
    private var isPulsing = false
    private var lastTrackedSessionKey: String?
    private var lastTrackedTotalTokens: Int = 0
    private var activeDeltaTokens: Int = 0
    private var isDeltaVisible = false
    private var deltaAnimationGeneration: Int = 0
    private var deltaHideWorkItem: DispatchWorkItem?

    var onBadgeTap: (() -> Void)?
    var onContentSizeChanged: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func setupUI() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        containerStack.orientation = .horizontal
        containerStack.alignment = .centerY
        containerStack.spacing = 10
        containerStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(containerStack)

        NSLayoutConstraint.activate([
            containerStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            containerStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            containerStack.topAnchor.constraint(equalTo: topAnchor),
            containerStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 30),
        ])

        // Agent + Model badge (clickable to cycle agents; Siri × Gemini thinking glow border)
        badgeContainer.translatesAutoresizingMaskIntoConstraints = false

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleBadgeClick))
        badgeContainer.addGestureRecognizer(click)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false

        agentIconView.translatesAutoresizingMaskIntoConstraints = false
        agentIconView.imageScaling = .scaleProportionallyDown

        agentLabel.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        agentLabel.textColor = .white
        agentLabel.translatesAutoresizingMaskIntoConstraints = false

        modelLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        modelLabel.textColor = NSColor(white: 0.86, alpha: 1.0)
        modelLabel.lineBreakMode = .byTruncatingTail
        modelLabel.translatesAutoresizingMaskIntoConstraints = false

        let badgeStack = NSStackView(views: [statusDot, agentIconView, agentLabel, modelLabel])
        badgeStack.orientation = .horizontal
        badgeStack.alignment = .centerY
        badgeStack.spacing = 5
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeStack)

        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),
            agentIconView.widthAnchor.constraint(equalToConstant: 15),
            agentIconView.heightAnchor.constraint(equalToConstant: 15),
            badgeStack.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 8),
            badgeStack.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -8),
            badgeStack.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor),
            badgeContainer.heightAnchor.constraint(equalToConstant: 24),
        ])

        // Total + animated live delta container (fixed 22pt height keeps TOT centered with 5H/7D/CTX)
        totalContainer.translatesAutoresizingMaskIntoConstraints = false

        deltaClipView.wantsLayer = true
        deltaClipView.layer?.masksToBounds = true
        deltaClipView.translatesAutoresizingMaskIntoConstraints = false

        deltaLabel.wantsLayer = true
        deltaLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        deltaLabel.textColor = NSColor(calibratedRed: 0.25, green: 0.94, blue: 0.54, alpha: 1.0)
        deltaLabel.alphaValue = 0.0
        deltaLabel.translatesAutoresizingMaskIntoConstraints = false

        deltaClipView.addSubview(deltaLabel)
        totalContainer.addSubview(totalPill)
        totalContainer.addSubview(deltaClipView)

        let deltaWidth = deltaClipView.widthAnchor.constraint(equalToConstant: 0)
        deltaWidthConstraint = deltaWidth

        NSLayoutConstraint.activate([
            totalContainer.heightAnchor.constraint(equalToConstant: 22),

            totalPill.leadingAnchor.constraint(equalTo: totalContainer.leadingAnchor),
            totalPill.centerYAnchor.constraint(equalTo: totalContainer.centerYAnchor),

            deltaClipView.leadingAnchor.constraint(equalTo: totalPill.trailingAnchor),
            deltaClipView.trailingAnchor.constraint(equalTo: totalContainer.trailingAnchor),
            deltaClipView.topAnchor.constraint(equalTo: totalContainer.topAnchor),
            deltaClipView.bottomAnchor.constraint(equalTo: totalContainer.bottomAnchor),
            deltaWidth,

            deltaLabel.leadingAnchor.constraint(equalTo: deltaClipView.leadingAnchor, constant: 5),
            deltaLabel.firstBaselineAnchor.constraint(equalTo: totalPill.baselineAnchor),
        ])

        costLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        costLabel.textColor = NSColor(calibratedRed: 0.98, green: 0.80, blue: 0.34, alpha: 1.0)
        costLabel.translatesAutoresizingMaskIntoConstraints = false

        applySectionOrder(Preferences.shared.sectionOrder, animated: false)
    }

    private func view(for section: TouchBarSection) -> NSView {
        switch section {
        case .agentBadge: return badgeContainer
        case .fiveHourLimit: return primaryLimitGauge
        case .weeklyLimit: return weeklyLimitGauge
        case .contextWindow: return ctxGauge
        case .cost: return costLabel
        case .inputTokens: return inPill
        case .outputTokens: return outPill
        case .cacheTokens: return cachePill
        case .totalTokens: return totalContainer
        }
    }

    func applySectionOrder(_ order: [TouchBarSection], animated: Bool) {
        if order == currentOrder && !containerStack.arrangedSubviews.isEmpty { return }
        currentOrder = order

        let applyChange = {
            for existing in self.containerStack.arrangedSubviews {
                self.containerStack.removeArrangedSubview(existing)
            }
            for section in order {
                self.containerStack.addArrangedSubview(self.view(for: section))
            }
        }

        if animated && !Motion.reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.reorderDuration
                ctx.timingFunction = Motion.easeInOut
                ctx.allowsImplicitAnimation = true
                applyChange()
                self.layoutSubtreeIfNeeded()
            }
        } else {
            applyChange()
        }
    }

    @objc private func handleBadgeClick() {
        onBadgeTap?()
    }

    func update(snapshot: AgentSessionSnapshot?, activeCount: Int, animatedOrder: Bool = false) {
        let prefs = Preferences.shared
        applySectionOrder(prefs.sectionOrder, animated: animatedOrder)

        guard let snap = snapshot else {
            setPulse(active: false)
            badgeContainer.setLiquidGlass(prefs.liquidGlassBadge)
            badgeContainer.setCornerRadius(CGFloat(prefs.badgeCornerRadius))
            badgeContainer.setThinking(false)
            badgeContainer.isHidden = false
            statusDot.isHidden = !prefs.showStatusDot
            statusDot.layer?.backgroundColor = NSColor(white: 0.45, alpha: 1.0).cgColor
            agentIconView.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            agentIconView.contentTintColor = NSColor(white: 0.72, alpha: 1.0)
            agentLabel.isHidden = false
            agentLabel.stringValue = "TokuBar"
            agentLabel.textColor = NSColor(white: 0.90, alpha: 1.0)
            modelLabel.stringValue = "Waiting for agent…"
            primaryLimitGauge.isHidden = true
            weeklyLimitGauge.isHidden = true
            ctxGauge.isHidden = true
            inPill.isHidden = true
            outPill.isHidden = true
            cachePill.isHidden = true
            totalContainer.isHidden = true
            hideDeltaFlash(animated: false)
            costLabel.isHidden = true
            return
        }

        let accent = snap.agent.accentColor

        // 1. Agent & Model badge
        let showBadge = prefs.isSectionEnabled(.agentBadge)
        badgeContainer.isHidden = !showBadge
        if showBadge {
            badgeContainer.setLiquidGlass(prefs.liquidGlassBadge)
            badgeContainer.setCornerRadius(CGFloat(prefs.badgeCornerRadius))
            badgeContainer.setStyle(prefs.dynamicBrandGlow ? .brand(snap.agent) : .classic)
            badgeContainer.setThinking(snap.isThinking)
            statusDot.isHidden = !prefs.showStatusDot
            if prefs.showStatusDot {
                statusDot.layer?.backgroundColor = snap.isRunning
                    ? NSColor(calibratedRed: 0.22, green: 0.90, blue: 0.48, alpha: 1.0).cgColor
                    : accent.withAlphaComponent(0.65).cgColor
                setPulse(active: snap.isRunning)
            } else {
                setPulse(active: false)
            }

            agentIconView.image = snap.agent.brandIcon(pointSize: 15, forLightBackground: false)
            agentIconView.contentTintColor = nil

            agentLabel.isHidden = !prefs.showAgentName
            if prefs.showAgentName {
                let countSuffix = activeCount > 1 ? " · \(activeCount)" : ""
                agentLabel.stringValue = snap.agent.shortName + countSuffix
                agentLabel.textColor = accent
            }
            modelLabel.stringValue = snap.shortModel
        } else {
            setPulse(active: false)
            badgeContainer.setThinking(false)
        }

        var shownAnyMetric = false

        // 2. 5-Hour Limit (remaining %)
        if prefs.isSectionEnabled(.fiveHourLimit), let primaryPct = snap.usage.rateLimitPrimaryPercent {
            primaryLimitGauge.isHidden = false
            primaryLimitGauge.update(percent: primaryPct, accent: accent, showBar: true, isRemaining: true)
            shownAnyMetric = true
        } else {
            primaryLimitGauge.isHidden = true
        }

        // 3. Weekly Limit (remaining %)
        if prefs.isSectionEnabled(.weeklyLimit), let weeklyPct = snap.usage.rateLimitSecondaryPercent {
            weeklyLimitGauge.isHidden = false
            weeklyLimitGauge.update(percent: weeklyPct, accent: accent, showBar: true, isRemaining: true)
            shownAnyMetric = true
        } else {
            weeklyLimitGauge.isHidden = true
        }

        // 4. Context Window (used %)
        if prefs.isSectionEnabled(.contextWindow), let ctxFrac = snap.usage.contextPercent {
            ctxGauge.isHidden = false
            ctxGauge.update(percent: ctxFrac * 100.0, accent: accent, showBar: true, isRemaining: false)
            shownAnyMetric = true
        } else {
            ctxGauge.isHidden = true
        }

        // 5. Optional token pills
        let showIn = prefs.isSectionEnabled(.inputTokens)
        inPill.isHidden = !showIn
        if showIn {
            inPill.setValue(TokenUsage.formatCount(snap.usage.inputTokens), valueColor: .white)
            shownAnyMetric = true
        }

        let showOut = prefs.isSectionEnabled(.outputTokens)
        outPill.isHidden = !showOut
        if showOut {
            outPill.setValue(TokenUsage.formatCount(snap.usage.outputTokens), valueColor: NSColor(calibratedRed: 0.56, green: 0.88, blue: 1.0, alpha: 1.0))
            shownAnyMetric = true
        }

        let showCache = prefs.isSectionEnabled(.cacheTokens) && snap.usage.cacheReadTokens > 0
        cachePill.isHidden = !showCache
        if showCache {
            cachePill.setValue(TokenUsage.formatCount(snap.usage.cacheReadTokens), valueColor: NSColor(calibratedRed: 0.60, green: 0.95, blue: 0.68, alpha: 1.0))
            shownAnyMetric = true
        }

        let showCost = prefs.isSectionEnabled(.cost) && TokenUsage.formatCost(snap.usage.costUsd) != nil
        costLabel.isHidden = !showCost
        if showCost, let costText = TokenUsage.formatCost(snap.usage.costUsd) {
            costLabel.stringValue = costText
            shownAnyMetric = true
        }

        // Fallback to TOT if no metric at all would be visible for this agent
        let showTotal = prefs.isSectionEnabled(.totalTokens) || (!shownAnyMetric && !showBadge)
        totalContainer.isHidden = !showTotal
        if showTotal {
            totalPill.setValue(TokenUsage.formatCount(snap.usage.totalTokens), valueColor: accent)
        }

        // Live +delta flash
        let sessionKey = "\(snap.agent.rawValue):\(snap.sessionId)"
        if !showTotal {
            hideDeltaFlash(animated: false)
        } else if lastTrackedSessionKey == sessionKey {
            let delta = snap.usage.totalTokens - lastTrackedTotalTokens
            if delta > 0 {
                showDeltaFlash(delta: delta)
            }
        } else {
            hideDeltaFlash(animated: false)
        }
        lastTrackedSessionKey = sessionKey
        lastTrackedTotalTokens = snap.usage.totalTokens
    }

    private func setPulse(active: Bool) {
        if active == isPulsing { return }
        isPulsing = active
        if active {
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 1.0
            anim.toValue = 0.28
            anim.duration = 0.9
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            statusDot.layer?.add(anim, forKey: "pulse")
        } else {
            statusDot.layer?.removeAnimation(forKey: "pulse")
            statusDot.layer?.opacity = 1.0
        }
    }

    private func centeredDeltaTransform(dx: CGFloat = 0, dy: CGFloat = 0, scale: CGFloat = 1.0) -> CATransform3D {
        let bounds = deltaLabel.bounds
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, bounds.midX + dx, bounds.midY + dy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)
        return t
    }

    private func showDeltaFlash(delta: Int) {
        deltaHideWorkItem?.cancel()
        deltaAnimationGeneration += 1
        let generation = deltaAnimationGeneration

        let wasVisible = isDeltaVisible
        activeDeltaTokens = wasVisible ? (activeDeltaTokens + delta) : delta
        isDeltaVisible = true

        deltaLabel.stringValue = "+\(TokenUsage.formatCount(activeDeltaTokens))"
        deltaLabel.layoutSubtreeIfNeeded()
        let targetWidth = ceil(deltaLabel.fittingSize.width) + 6

        if Motion.reduceMotion {
            deltaLabel.layer?.removeAnimation(forKey: "deltaMotion")
            deltaLabel.layer?.transform = CATransform3DIdentity
            deltaWidthConstraint?.constant = targetWidth
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = Motion.easeOut
                deltaLabel.animator().alphaValue = 1.0
            }
            onContentSizeChanged?()
        } else if !wasVisible {
            deltaLabel.layer?.removeAnimation(forKey: "deltaMotion")
            deltaLabel.alphaValue = 0.0
            totalContainer.layoutSubtreeIfNeeded()

            let startTransform = centeredDeltaTransform(dy: -4, scale: 0.92)
            deltaLabel.layer?.transform = CATransform3DIdentity

            let transformAnim = CABasicAnimation(keyPath: "transform")
            transformAnim.fromValue = startTransform
            transformAnim.toValue = CATransform3DIdentity
            transformAnim.duration = 0.22
            transformAnim.timingFunction = Motion.easeOut
            deltaLabel.layer?.add(transformAnim, forKey: "deltaMotion")

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = Motion.easeOut
                deltaWidthConstraint?.animator().constant = targetWidth
                deltaLabel.animator().alphaValue = 1.0
            } completionHandler: { [weak self] in
                self?.onContentSizeChanged?()
            }
        } else {
            deltaLabel.layer?.removeAnimation(forKey: "deltaMotion")
            totalContainer.layoutSubtreeIfNeeded()

            let bumpTransform = centeredDeltaTransform(dy: -1.5, scale: 1.06)
            deltaLabel.layer?.transform = CATransform3DIdentity

            let bumpAnim = CABasicAnimation(keyPath: "transform")
            bumpAnim.fromValue = bumpTransform
            bumpAnim.toValue = CATransform3DIdentity
            bumpAnim.duration = 0.16
            bumpAnim.timingFunction = Motion.easeOut
            deltaLabel.layer?.add(bumpAnim, forKey: "deltaMotion")

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = Motion.easeOut
                deltaWidthConstraint?.animator().constant = targetWidth
                deltaLabel.animator().alphaValue = 1.0
            } completionHandler: { [weak self] in
                self?.onContentSizeChanged?()
            }
        }

        let work = DispatchWorkItem { [weak self] in
            self?.hideDeltaFlash(animated: true, expectedGeneration: generation)
        }
        deltaHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.6, execute: work)
    }

    private func hideDeltaFlash(animated: Bool, expectedGeneration: Int? = nil) {
        if let expected = expectedGeneration, expected != deltaAnimationGeneration { return }
        deltaHideWorkItem?.cancel()
        deltaHideWorkItem = nil

        if !animated {
            deltaAnimationGeneration += 1
            activeDeltaTokens = 0
            isDeltaVisible = false
            deltaLabel.layer?.removeAnimation(forKey: "deltaMotion")
            deltaLabel.layer?.transform = CATransform3DIdentity
            deltaLabel.alphaValue = 0.0
            deltaWidthConstraint?.constant = 0
            onContentSizeChanged?()
            return
        }

        guard isDeltaVisible else { return }
        deltaAnimationGeneration += 1
        let exitGeneration = deltaAnimationGeneration
        isDeltaVisible = false

        if Motion.reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = Motion.easeOut
                deltaLabel.animator().alphaValue = 0.0
            } completionHandler: { [weak self] in
                guard let self = self, self.deltaAnimationGeneration == exitGeneration else { return }
                self.activeDeltaTokens = 0
                self.deltaWidthConstraint?.constant = 0
                self.onContentSizeChanged?()
            }
            return
        }

        let fromTransform = deltaLabel.layer?.presentation()?.transform ?? CATransform3DIdentity
        let endTransform = centeredDeltaTransform(dy: 4, scale: 0.94)
        deltaLabel.layer?.transform = endTransform

        let transformAnim = CABasicAnimation(keyPath: "transform")
        transformAnim.fromValue = fromTransform
        transformAnim.toValue = endTransform
        transformAnim.duration = 0.18
        transformAnim.timingFunction = Motion.easeOut
        deltaLabel.layer?.add(transformAnim, forKey: "deltaMotion")

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = Motion.easeOut
            deltaLabel.animator().alphaValue = 0.0
            deltaWidthConstraint?.animator().constant = 0
        } completionHandler: { [weak self] in
            guard let self = self, self.deltaAnimationGeneration == exitGeneration else { return }
            self.activeDeltaTokens = 0
            self.deltaLabel.layer?.removeAnimation(forKey: "deltaMotion")
            self.deltaLabel.layer?.transform = CATransform3DIdentity
            self.onContentSizeChanged?()
        }
    }
}

enum ThinkingGlowStyle: Equatable {
    case classic
    case brand(AgentKind)
}

private struct ThinkingGlowPalette {
    let fillColor: CGColor
    let coreColors: [CGColor]
    let coreLocations: [NSNumber]
    let bloomColors: [CGColor]
    let bloomLocations: [NSNumber]
    let hotCoreColors: [CGColor]
    let hotCoreLocations: [NSNumber]

    static let coreLocationsDefault: [NSNumber] = [0.00, 0.055, 0.105, 0.165, 0.28, 0.44, 0.60, 0.76, 0.90, 1.00]
    static let bloomLocationsDefault: [NSNumber] = [0.00, 0.055, 0.105, 0.17, 0.30, 0.48, 0.70, 0.88, 1.00]
    static let hotCoreLocationsDefault: [NSNumber] = [0.00, 0.035, 0.068, 0.095, 0.125, 0.175, 0.24, 0.32, 1.00]

    static func resolve(_ style: ThinkingGlowStyle) -> ThinkingGlowPalette {
        switch style {
        case .classic:
            return classic
        case .brand(let agent):
            switch agent {
            case .antigravity: return antigravity
            case .claude: return claude
            case .codex: return codex
            case .opencode: return opencode
            case .commandcode: return commandcode
            }
        }
    }

    private static func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// Classic restrained cobalt-cyan plasma wave.
    static let classic = ThinkingGlowPalette(
        fillColor: rgba(0.068, 0.076, 0.122, 1.0),
        coreColors: [
            rgba(0.18, 0.46, 1.00, 0.54),
            rgba(0.24, 0.84, 1.00, 0.90),
            rgba(0.94, 0.99, 1.00, 1.00),
            rgba(0.26, 0.88, 1.00, 0.98),
            rgba(0.16, 0.52, 1.00, 0.84),
            rgba(0.20, 0.34, 0.98, 0.58),
            rgba(0.26, 0.26, 0.96, 0.42),
            rgba(0.18, 0.34, 0.95, 0.30),
            rgba(0.16, 0.38, 0.98, 0.36),
            rgba(0.18, 0.46, 1.00, 0.54),
        ],
        coreLocations: coreLocationsDefault,
        bloomColors: [
            rgba(0.14, 0.40, 1.00, 0.44),
            rgba(0.20, 0.78, 1.00, 0.86),
            rgba(0.58, 0.95, 1.00, 1.00),
            rgba(0.20, 0.80, 1.00, 0.92),
            rgba(0.14, 0.42, 1.00, 0.68),
            rgba(0.22, 0.22, 0.96, 0.42),
            rgba(0.16, 0.28, 0.95, 0.24),
            rgba(0.14, 0.32, 0.96, 0.28),
            rgba(0.14, 0.40, 1.00, 0.44),
        ],
        bloomLocations: bloomLocationsDefault,
        hotCoreColors: [
            rgba(0.62, 0.94, 1.00, 0.00),
            rgba(0.62, 0.94, 1.00, 0.00),
            rgba(0.72, 0.96, 1.00, 0.52),
            rgba(0.98, 1.00, 1.00, 0.96),
            rgba(0.98, 1.00, 1.00, 0.96),
            rgba(0.58, 0.93, 1.00, 0.48),
            rgba(0.45, 0.86, 1.00, 0.14),
            rgba(0.62, 0.94, 1.00, 0.00),
            rgba(0.62, 0.94, 1.00, 0.00),
        ],
        hotCoreLocations: hotCoreLocationsDefault
    )

    /// Antigravity brand icon: Google Blue → Sky Cyan crest trailing gentle Mint Green & Warm Gold-Coral.
    static let antigravity = ThinkingGlowPalette(
        fillColor: rgba(0.068, 0.078, 0.116, 1.0),
        coreColors: [
            rgba(0.22, 0.54, 1.00, 0.56), // Google Blue approaching head
            rgba(0.32, 0.80, 1.00, 0.92), // Sky Cyan front edge
            rgba(0.94, 0.99, 1.00, 1.00), // Luminous ice-white crest
            rgba(0.28, 0.72, 1.00, 0.96), // Electric Google Blue wake
            rgba(0.32, 0.80, 0.52, 0.80), // Antigravity Mint-Green mid-tail
            rgba(0.94, 0.74, 0.28, 0.62), // Warm Google Gold tail
            rgba(0.92, 0.40, 0.34, 0.48), // Soft Coral-Red accent
            rgba(0.24, 0.48, 0.96, 0.34), // Calm Google Sapphire trough
            rgba(0.20, 0.48, 0.98, 0.40),
            rgba(0.22, 0.54, 1.00, 0.56),
        ],
        coreLocations: coreLocationsDefault,
        bloomColors: [
            rgba(0.18, 0.48, 1.00, 0.44),
            rgba(0.26, 0.76, 1.00, 0.86),
            rgba(0.56, 0.90, 1.00, 1.00),
            rgba(0.22, 0.66, 1.00, 0.90),
            rgba(0.26, 0.76, 0.48, 0.68),
            rgba(0.92, 0.66, 0.24, 0.46),
            rgba(0.88, 0.36, 0.32, 0.32),
            rgba(0.18, 0.42, 0.95, 0.26),
            rgba(0.18, 0.48, 1.00, 0.44),
        ],
        bloomLocations: bloomLocationsDefault,
        hotCoreColors: [
            rgba(0.65, 0.92, 1.00, 0.00),
            rgba(0.65, 0.92, 1.00, 0.00),
            rgba(0.74, 0.95, 1.00, 0.52),
            rgba(0.98, 1.00, 1.00, 0.96),
            rgba(0.98, 1.00, 1.00, 0.96),
            rgba(0.60, 0.92, 0.86, 0.46),
            rgba(0.42, 0.84, 0.64, 0.14),
            rgba(0.65, 0.92, 1.00, 0.00),
            rgba(0.65, 0.92, 1.00, 0.00),
        ],
        hotCoreLocations: hotCoreLocationsDefault
    )

    /// Claude brand icon: warm Anthropic Terracotta & glowing Peach-Amber.
    static let claude = ThinkingGlowPalette(
        fillColor: rgba(0.115, 0.074, 0.062, 1.0),
        coreColors: [
            rgba(0.88, 0.46, 0.31, 0.54),
            rgba(1.00, 0.66, 0.46, 0.92),
            rgba(1.00, 0.96, 0.92, 1.00), // Warm ivory-white crest
            rgba(1.00, 0.68, 0.48, 0.96), // Luminous peach-amber wake
            rgba(0.88, 0.46, 0.30, 0.84), // Signature Claude terracotta
            rgba(0.72, 0.32, 0.19, 0.58), // Rich burnt sienna
            rgba(0.58, 0.25, 0.15, 0.42), // Deep warm copper
            rgba(0.64, 0.30, 0.20, 0.30), // Calm terracotta trough
            rgba(0.76, 0.38, 0.25, 0.38),
            rgba(0.88, 0.46, 0.31, 0.54),
        ],
        coreLocations: coreLocationsDefault,
        bloomColors: [
            rgba(0.85, 0.42, 0.26, 0.44),
            rgba(1.00, 0.62, 0.40, 0.86),
            rgba(1.00, 0.84, 0.70, 1.00),
            rgba(0.96, 0.58, 0.38, 0.90),
            rgba(0.84, 0.40, 0.24, 0.68),
            rgba(0.66, 0.26, 0.14, 0.42),
            rgba(0.56, 0.24, 0.14, 0.24),
            rgba(0.70, 0.32, 0.20, 0.30),
            rgba(0.85, 0.42, 0.26, 0.44),
        ],
        bloomLocations: bloomLocationsDefault,
        hotCoreColors: [
            rgba(1.00, 0.82, 0.68, 0.00),
            rgba(1.00, 0.82, 0.68, 0.00),
            rgba(1.00, 0.86, 0.74, 0.52),
            rgba(1.00, 0.98, 0.95, 0.96),
            rgba(1.00, 0.98, 0.95, 0.96),
            rgba(1.00, 0.78, 0.62, 0.48),
            rgba(0.95, 0.60, 0.42, 0.14),
            rgba(1.00, 0.82, 0.68, 0.00),
            rgba(1.00, 0.82, 0.68, 0.00),
        ],
        hotCoreLocations: hotCoreLocationsDefault
    )

    /// Codex brand icon: iridescent Lavender-Periwinkle cloud → Electric Ultramarine Indigo.
    static let codex = ThinkingGlowPalette(
        fillColor: rgba(0.076, 0.072, 0.130, 1.0),
        coreColors: [
            rgba(0.44, 0.48, 1.00, 0.54),
            rgba(0.72, 0.66, 1.00, 0.92),
            rgba(0.96, 0.94, 1.00, 1.00), // Soft lavender-white crest
            rgba(0.74, 0.68, 1.00, 0.98), // Periwinkle mist wake
            rgba(0.44, 0.48, 1.00, 0.84), // Electric violet-blue
            rgba(0.26, 0.30, 0.96, 0.58), // Deep ultramarine
            rgba(0.32, 0.24, 0.92, 0.42), // Midnight indigo
            rgba(0.28, 0.30, 0.88, 0.30), // Calm periwinkle-indigo trough
            rgba(0.34, 0.38, 0.94, 0.38),
            rgba(0.44, 0.48, 1.00, 0.54),
        ],
        coreLocations: coreLocationsDefault,
        bloomColors: [
            rgba(0.38, 0.42, 1.00, 0.44),
            rgba(0.68, 0.62, 1.00, 0.86),
            rgba(0.86, 0.82, 1.00, 1.00),
            rgba(0.64, 0.60, 1.00, 0.92),
            rgba(0.36, 0.40, 1.00, 0.68),
            rgba(0.24, 0.24, 0.92, 0.42),
            rgba(0.22, 0.22, 0.86, 0.24),
            rgba(0.30, 0.32, 0.92, 0.30),
            rgba(0.38, 0.42, 1.00, 0.44),
        ],
        bloomLocations: bloomLocationsDefault,
        hotCoreColors: [
            rgba(0.84, 0.80, 1.00, 0.00),
            rgba(0.84, 0.80, 1.00, 0.00),
            rgba(0.88, 0.84, 1.00, 0.52),
            rgba(0.99, 0.98, 1.00, 0.96),
            rgba(0.99, 0.98, 1.00, 0.96),
            rgba(0.78, 0.74, 1.00, 0.48),
            rgba(0.56, 0.58, 1.00, 0.14),
            rgba(0.84, 0.80, 1.00, 0.00),
            rgba(0.84, 0.80, 1.00, 0.00),
        ],
        hotCoreLocations: hotCoreLocationsDefault
    )

    /// OpenCode brand icon: stark minimalist monochrome Platinum-Silver & Pure White.
    static let opencode = ThinkingGlowPalette(
        fillColor: rgba(0.082, 0.086, 0.098, 1.0),
        coreColors: [
            rgba(0.68, 0.73, 0.82, 0.50),
            rgba(0.86, 0.90, 0.96, 0.88),
            rgba(1.00, 1.00, 1.00, 1.00), // Pure crisp white crest
            rgba(0.86, 0.90, 0.95, 0.94), // Platinum silver wake
            rgba(0.64, 0.70, 0.79, 0.78), // Brushed steel
            rgba(0.46, 0.52, 0.62, 0.54), // Cool slate
            rgba(0.38, 0.43, 0.52, 0.38), // Graphite shimmer
            rgba(0.42, 0.47, 0.56, 0.28), // Calm silver trough
            rgba(0.54, 0.60, 0.70, 0.36),
            rgba(0.68, 0.73, 0.82, 0.50),
        ],
        coreLocations: coreLocationsDefault,
        bloomColors: [
            rgba(0.62, 0.68, 0.78, 0.40),
            rgba(0.84, 0.88, 0.95, 0.82),
            rgba(0.98, 0.99, 1.00, 0.96),
            rgba(0.80, 0.85, 0.93, 0.86),
            rgba(0.56, 0.62, 0.74, 0.62),
            rgba(0.40, 0.46, 0.56, 0.38),
            rgba(0.34, 0.39, 0.48, 0.22),
            rgba(0.48, 0.54, 0.64, 0.28),
            rgba(0.62, 0.68, 0.78, 0.40),
        ],
        bloomLocations: bloomLocationsDefault,
        hotCoreColors: [
            rgba(0.90, 0.94, 1.00, 0.00),
            rgba(0.90, 0.94, 1.00, 0.00),
            rgba(0.94, 0.96, 1.00, 0.52),
            rgba(1.00, 1.00, 1.00, 0.98),
            rgba(1.00, 1.00, 1.00, 0.98),
            rgba(0.86, 0.90, 0.96, 0.46),
            rgba(0.72, 0.78, 0.86, 0.14),
            rgba(0.90, 0.94, 1.00, 0.00),
            rgba(0.90, 0.94, 1.00, 0.00),
        ],
        hotCoreLocations: hotCoreLocationsDefault
    )

    /// CommandCode brand icon: crisp white ⌘ keycap with warm Champagne-Titanium glow.
    static let commandcode = ThinkingGlowPalette(
        fillColor: rgba(0.100, 0.092, 0.072, 1.0),
        coreColors: [
            rgba(0.88, 0.72, 0.36, 0.52),
            rgba(1.00, 0.88, 0.58, 0.90),
            rgba(1.00, 0.99, 0.94, 1.00), // Warm pearl-white crest
            rgba(1.00, 0.86, 0.52, 0.96), // Champagne gold wake
            rgba(0.88, 0.68, 0.28, 0.80), // CommandCode warm gold
            rgba(0.68, 0.50, 0.20, 0.56), // Muted brass
            rgba(0.54, 0.40, 0.16, 0.40), // Deep bronze
            rgba(0.60, 0.46, 0.22, 0.28), // Calm warm gold trough
            rgba(0.74, 0.58, 0.28, 0.36),
            rgba(0.88, 0.72, 0.36, 0.52),
        ],
        coreLocations: coreLocationsDefault,
        bloomColors: [
            rgba(0.86, 0.68, 0.30, 0.42),
            rgba(1.00, 0.84, 0.48, 0.84),
            rgba(1.00, 0.94, 0.78, 0.98),
            rgba(0.96, 0.80, 0.42, 0.88),
            rgba(0.82, 0.62, 0.22, 0.64),
            rgba(0.62, 0.44, 0.16, 0.38),
            rgba(0.50, 0.36, 0.14, 0.22),
            rgba(0.68, 0.52, 0.22, 0.28),
            rgba(0.86, 0.68, 0.30, 0.42),
        ],
        bloomLocations: bloomLocationsDefault,
        hotCoreColors: [
            rgba(1.00, 0.94, 0.78, 0.00),
            rgba(1.00, 0.94, 0.78, 0.00),
            rgba(1.00, 0.95, 0.82, 0.52),
            rgba(1.00, 0.99, 0.96, 0.98),
            rgba(1.00, 0.99, 0.96, 0.98),
            rgba(1.00, 0.90, 0.66, 0.46),
            rgba(0.92, 0.76, 0.42, 0.14),
            rgba(1.00, 0.94, 0.78, 0.00),
            rgba(1.00, 0.94, 0.78, 0.00),
        ],
        hotCoreLocations: hotCoreLocationsDefault
    )
}

final class ThinkingGlowBadgeView: NSView {
    private final class GlowBackdropView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private let backdropView = GlowBackdropView()
    private let outerBloomRoot = CALayer()
    private let outerWideContainer = CALayer()
    private let outerWideGradient = CAGradientLayer()
    private let outerWideMask = CAShapeLayer()

    private let outerMidContainer = CALayer()
    private let outerMidGradient = CAGradientLayer()
    private let outerMidMask = CAShapeLayer()

    private let badgeFillLayer = CALayer()

    // Optional Liquid Glass optical stack (translucent body + curved meniscus sheen + Fresnel rim)
    private let liquidGlassRoot = CALayer()
    private let liquidBodyGradient = CAGradientLayer()
    private let liquidTopSheenLayer = CAGradientLayer()
    private let liquidRimContainer = CALayer()
    private let liquidRimGradient = CAGradientLayer()
    private let liquidRimMask = CAShapeLayer()
    private let liquidInnerRimLayer = CAShapeLayer()

    private let innerRimRoot = CALayer()
    private let innerWashContainer = CALayer()
    private let innerWashGradient = CAGradientLayer()
    private let innerWashMask = CAShapeLayer()

    private let coreBorderContainer = CALayer()
    private let coreBorderGradient = CAGradientLayer()
    private let coreBorderMask = CAShapeLayer()

    private let specularContainer = CALayer()
    private let specularGradient = CAGradientLayer()
    private let specularMask = CAShapeLayer()

    private var isThinkingActive = false
    private var isLiquidGlassEnabled = false
    private var glowGeneration = 0
    private var currentStyle: ThinkingGlowStyle = .classic
    private var currentPalette: ThinkingGlowPalette = .classic

    private var cornerRadius: CGFloat = 6.5
    private let outerBleed: CGFloat = 6.0

    private static let idleFillColor = NSColor(white: 0.18, alpha: 1.0).cgColor
    private static let liquidIdleFillColor = CGColor(srgbRed: 0.085, green: 0.095, blue: 0.125, alpha: 0.74)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func setupLayers() {
        wantsLayer = true
        layer?.masksToBounds = false

        backdropView.wantsLayer = true
        backdropView.layerUsesCoreImageFilters = true
        backdropView.layer?.masksToBounds = false
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropView)
        NSLayoutConstraint.activate([
            backdropView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropView.topAnchor.constraint(equalTo: topAnchor),
            backdropView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        guard let root = backdropView.layer else { return }

        // 1. Atmospheric bloom hugging the circulating wave
        outerBloomRoot.opacity = 0.0
        outerBloomRoot.masksToBounds = false

        configureConic(outerWideGradient, colors: currentPalette.bloomColors, locations: currentPalette.bloomLocations)
        configureStrokeMask(outerWideMask, lineWidth: 3.4)
        outerWideContainer.opacity = 0.92
        outerWideContainer.addSublayer(outerWideGradient)
        outerWideContainer.mask = outerWideMask

        configureConic(outerMidGradient, colors: currentPalette.bloomColors, locations: currentPalette.bloomLocations)
        configureStrokeMask(outerMidMask, lineWidth: 2.0)
        outerMidContainer.opacity = 0.78
        outerMidContainer.addSublayer(outerMidGradient)
        outerMidContainer.mask = outerMidMask

        if let outerBlur = CIFilter(name: "CIGaussianBlur") {
            outerBlur.setDefaults()
            outerBlur.setValue(3.0, forKey: kCIInputRadiusKey)
            outerWideContainer.filters = [outerBlur]
        }
        if let midBlur = CIFilter(name: "CIGaussianBlur") {
            midBlur.setDefaults()
            midBlur.setValue(1.4, forKey: kCIInputRadiusKey)
            outerMidContainer.filters = [midBlur]
        }

        outerBloomRoot.addSublayer(outerWideContainer)
        outerBloomRoot.addSublayer(outerMidContainer)

        // 2. Pill interior fill
        badgeFillLayer.cornerRadius = cornerRadius
        badgeFillLayer.cornerCurve = .continuous
        badgeFillLayer.backgroundColor = Self.idleFillColor

        // 2b. Optional Liquid Glass material (curved specular sheen + caustic bounce + Fresnel bevel)
        liquidGlassRoot.opacity = 0.0
        liquidGlassRoot.cornerRadius = cornerRadius
        liquidGlassRoot.cornerCurve = .continuous
        liquidGlassRoot.masksToBounds = true

        // Non-flipped NSView coordinates: y = 1.0 is top, y = 0.0 is bottom
        liquidBodyGradient.startPoint = CGPoint(x: 0.5, y: 1.0)
        liquidBodyGradient.endPoint = CGPoint(x: 0.5, y: 0.0)
        liquidBodyGradient.colors = [
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.22),
            CGColor(srgbRed: 0.88, green: 0.94, blue: 1.0, alpha: 0.08),
            CGColor(srgbRed: 0.78, green: 0.86, blue: 1.0, alpha: 0.03),
            CGColor(srgbRed: 0.90, green: 0.95, blue: 1.0, alpha: 0.14),
        ]
        liquidBodyGradient.locations = [0.0, 0.36, 0.76, 1.0]

        liquidTopSheenLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        liquidTopSheenLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        liquidTopSheenLayer.colors = [
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.34),
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.11),
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
        ]
        liquidTopSheenLayer.locations = [0.0, 0.24, 0.50, 1.0]

        liquidRimGradient.startPoint = CGPoint(x: 0.16, y: 1.0)
        liquidRimGradient.endPoint = CGPoint(x: 0.84, y: 0.0)
        liquidRimGradient.colors = [
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.62),
            CGColor(srgbRed: 0.92, green: 0.96, blue: 1.0, alpha: 0.24),
            CGColor(srgbRed: 0.85, green: 0.92, blue: 1.0, alpha: 0.10),
            CGColor(srgbRed: 0.92, green: 0.96, blue: 1.0, alpha: 0.22),
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.40),
        ]
        liquidRimGradient.locations = [0.0, 0.26, 0.50, 0.78, 1.0]
        configureStrokeMask(liquidRimMask, lineWidth: 1.1)
        liquidRimContainer.opacity = 1.0
        liquidRimContainer.addSublayer(liquidRimGradient)
        liquidRimContainer.mask = liquidRimMask

        liquidInnerRimLayer.fillColor = nil
        liquidInnerRimLayer.strokeColor = CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.28)
        liquidInnerRimLayer.lineWidth = 0.75

        liquidGlassRoot.addSublayer(liquidBodyGradient)
        liquidGlassRoot.addSublayer(liquidTopSheenLayer)
        liquidGlassRoot.addSublayer(liquidInnerRimLayer)
        liquidGlassRoot.addSublayer(liquidRimContainer)

        // 3. Soft inner glass bleed + crisp circulating rim + feathered bright core
        innerRimRoot.opacity = 0.0
        innerRimRoot.cornerRadius = cornerRadius
        innerRimRoot.cornerCurve = .continuous
        innerRimRoot.masksToBounds = true

        configureConic(innerWashGradient, colors: currentPalette.bloomColors, locations: currentPalette.bloomLocations)
        configureStrokeMask(innerWashMask, lineWidth: 3.4)
        innerWashContainer.opacity = 0.52
        innerWashContainer.addSublayer(innerWashGradient)
        innerWashContainer.mask = innerWashMask
        if let innerBlur = CIFilter(name: "CIGaussianBlur") {
            innerBlur.setDefaults()
            innerBlur.setValue(2.5, forKey: kCIInputRadiusKey)
            innerWashContainer.filters = [innerBlur]
        }

        configureConic(coreBorderGradient, colors: currentPalette.coreColors, locations: currentPalette.coreLocations)
        configureStrokeMask(coreBorderMask, lineWidth: 1.45)
        coreBorderContainer.opacity = 1.0
        coreBorderContainer.addSublayer(coreBorderGradient)
        coreBorderContainer.mask = coreBorderMask

        configureConic(specularGradient, colors: currentPalette.hotCoreColors, locations: currentPalette.hotCoreLocations)
        configureStrokeMask(specularMask, lineWidth: 1.05)
        specularContainer.opacity = 1.0
        specularContainer.addSublayer(specularGradient)
        specularContainer.mask = specularMask

        innerRimRoot.addSublayer(innerWashContainer)
        innerRimRoot.addSublayer(coreBorderContainer)
        innerRimRoot.addSublayer(specularContainer)

        root.addSublayer(outerBloomRoot)
        root.addSublayer(badgeFillLayer)
        root.addSublayer(liquidGlassRoot)
        root.addSublayer(innerRimRoot)
    }

    private func configureConic(_ grad: CAGradientLayer, colors: [CGColor], locations: [NSNumber]) {
        grad.type = .conic
        grad.colors = colors
        grad.locations = locations
        grad.startPoint = CGPoint(x: 0.5, y: 0.5)
        grad.endPoint = CGPoint(x: 0.5, y: 0.0)
    }

    private func configureStrokeMask(_ mask: CAShapeLayer, lineWidth: CGFloat) {
        mask.fillColor = nil
        mask.strokeColor = NSColor.white.cgColor
        mask.lineWidth = lineWidth
        mask.lineCap = .round
        mask.lineJoin = .round
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && isThinkingActive {
            needsLayout = true
            startOrbitAnimations()
        }
    }

    override func layout() {
        super.layout()
        let b = bounds
        guard b.width > 4, b.height > 4 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let bleedRect = b.insetBy(dx: -outerBleed, dy: -outerBleed)
        let bleedBounds = CGRect(origin: .zero, size: bleedRect.size)
        let pillInBleed = CGRect(x: outerBleed, y: outerBleed, width: b.width, height: b.height)
        let outerSide = ceil(hypot(bleedBounds.width, bleedBounds.height)) + 12
        let innerSide = ceil(hypot(b.width, b.height)) + 12

        outerBloomRoot.frame = bleedRect
        outerWideContainer.frame = bleedBounds
        outerMidContainer.frame = bleedBounds

        // Update bounds + position (never frame!) so running rotation animations stay distortion-free
        let bleedCenter = CGPoint(x: bleedBounds.midX, y: bleedBounds.midY)
        outerWideGradient.bounds = CGRect(x: 0, y: 0, width: outerSide, height: outerSide)
        outerWideGradient.position = bleedCenter
        outerMidGradient.bounds = CGRect(x: 0, y: 0, width: outerSide, height: outerSide)
        outerMidGradient.position = bleedCenter

        let effectiveR = clampedCornerRadius(for: b)

        let outerPillPath = roundedPath(in: pillInBleed, radius: effectiveR)
        outerWideMask.frame = bleedBounds
        outerWideMask.path = outerPillPath
        outerMidMask.frame = bleedBounds
        outerMidMask.path = outerPillPath

        badgeFillLayer.frame = b
        badgeFillLayer.cornerRadius = effectiveR

        liquidGlassRoot.frame = b
        liquidGlassRoot.cornerRadius = effectiveR
        liquidBodyGradient.frame = b
        liquidTopSheenLayer.frame = b
        liquidRimContainer.frame = b
        liquidRimGradient.frame = b
        let rimRect = b.insetBy(dx: 0.55, dy: 0.55)
        liquidRimMask.frame = b
        liquidRimMask.path = roundedPath(in: rimRect, radius: max(0, effectiveR - 0.55))
        let innerRimRect = b.insetBy(dx: 1.35, dy: 1.35)
        liquidInnerRimLayer.frame = b
        liquidInnerRimLayer.path = roundedPath(in: innerRimRect, radius: max(0, effectiveR - 1.35))

        innerRimRoot.frame = b
        innerRimRoot.cornerRadius = effectiveR
        innerWashContainer.frame = b
        coreBorderContainer.frame = b
        specularContainer.frame = b

        let innerCenter = CGPoint(x: b.midX, y: b.midY)
        innerWashGradient.bounds = CGRect(x: 0, y: 0, width: innerSide, height: innerSide)
        innerWashGradient.position = innerCenter
        coreBorderGradient.bounds = CGRect(x: 0, y: 0, width: innerSide, height: innerSide)
        coreBorderGradient.position = innerCenter
        specularGradient.bounds = CGRect(x: 0, y: 0, width: innerSide, height: innerSide)
        specularGradient.position = innerCenter

        innerWashMask.frame = b
        innerWashMask.path = roundedPath(in: b, radius: effectiveR)

        let coreRect = b.insetBy(dx: 0.85, dy: 0.85)
        coreBorderMask.frame = b
        coreBorderMask.path = roundedPath(in: coreRect, radius: max(0, effectiveR - 0.85))

        let specRect = b.insetBy(dx: 0.65, dy: 0.65)
        specularMask.frame = b
        specularMask.path = roundedPath(in: specRect, radius: max(0, effectiveR - 0.65))

        CATransaction.commit()
    }

    private func clampedCornerRadius(for rect: CGRect) -> CGFloat {
        min(max(0, cornerRadius), rect.width * 0.5, rect.height * 0.5)
    }

    private func roundedPath(in rect: CGRect, radius: CGFloat) -> CGPath {
        let clampedR = min(max(0, radius), rect.width * 0.5, rect.height * 0.5)
        return CGPath(roundedRect: rect, cornerWidth: clampedR, cornerHeight: clampedR, transform: nil)
    }

    func setCornerRadius(_ radius: CGFloat) {
        let clamped = max(0, min(20, radius))
        guard abs(clamped - cornerRadius) > 0.01 else { return }
        cornerRadius = clamped
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setLiquidGlass(_ enabled: Bool) {
        guard enabled != isLiquidGlassEnabled else { return }
        isLiquidGlassEnabled = enabled
        animateOpacity(on: liquidGlassRoot, to: enabled ? 1.0 : 0.0, duration: 0.22)
        animateOpacity(on: liquidRimContainer, to: isThinkingActive ? 0.52 : 1.0, duration: 0.22)
        animateFillColor(to: resolvedFillColor(), duration: 0.22)
    }

    private func resolvedFillColor() -> CGColor {
        if isThinkingActive {
            if isLiquidGlassEnabled {
                return currentPalette.fillColor.copy(alpha: 0.78) ?? currentPalette.fillColor
            }
            return currentPalette.fillColor
        }
        return isLiquidGlassEnabled ? Self.liquidIdleFillColor : Self.idleFillColor
    }

    func setStyle(_ style: ThinkingGlowStyle) {
        guard style != currentStyle else { return }
        currentStyle = style
        let palette = ThinkingGlowPalette.resolve(style)
        currentPalette = palette

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outerWideGradient.colors = palette.bloomColors
        outerWideGradient.locations = palette.bloomLocations
        outerMidGradient.colors = palette.bloomColors
        outerMidGradient.locations = palette.bloomLocations
        innerWashGradient.colors = palette.bloomColors
        innerWashGradient.locations = palette.bloomLocations
        coreBorderGradient.colors = palette.coreColors
        coreBorderGradient.locations = palette.coreLocations
        specularGradient.colors = palette.hotCoreColors
        specularGradient.locations = palette.hotCoreLocations
        CATransaction.commit()

        if isThinkingActive {
            animateFillColor(to: resolvedFillColor(), duration: 0.24)
        }
    }

    func setThinking(_ active: Bool) {
        if active == isThinkingActive { return }
        isThinkingActive = active
        glowGeneration += 1
        let gen = glowGeneration

        if active {
            startOrbitAnimations()
            animateOpacity(on: outerBloomRoot, to: 1.0, duration: 0.32)
            animateOpacity(on: innerRimRoot, to: 1.0, duration: 0.30)
            animateOpacity(on: liquidRimContainer, to: 0.52, duration: 0.28)
            animateFillColor(to: resolvedFillColor(), duration: 0.28)
        } else {
            animateOpacity(on: outerBloomRoot, to: 0.0, duration: 0.42)
            animateOpacity(on: innerRimRoot, to: 0.0, duration: 0.40)
            animateOpacity(on: liquidRimContainer, to: 1.0, duration: 0.36)
            animateFillColor(to: resolvedFillColor(), duration: 0.36)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self = self, self.glowGeneration == gen, !self.isThinkingActive else { return }
                self.stopOrbitAnimations()
            }
        }
    }

    private func startOrbitAnimations() {
        guard !Motion.reduceMotion else {
            stopOrbitAnimations()
            return
        }

        // Calm, contemplative thinking flow: slow 3.8s primary light wave + gentle harmonic outer aura drift
        let primaryPeriod: TimeInterval = 3.8
        addOrbit(to: coreBorderGradient, duration: primaryPeriod, phaseOffset: 0.0)
        addOrbit(to: specularGradient, duration: primaryPeriod, phaseOffset: 0.0)
        addOrbit(to: innerWashGradient, duration: primaryPeriod, phaseOffset: 0.0)
        addOrbit(to: outerMidGradient, duration: primaryPeriod, phaseOffset: 0.0)
        addOrbit(to: outerWideGradient, duration: 5.2, phaseOffset: 0.08)

        if outerWideContainer.animation(forKey: "auraBreath") == nil {
            let breath = CABasicAnimation(keyPath: "opacity")
            breath.fromValue = 0.68
            breath.toValue = 1.0
            breath.duration = 2.6
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breath.isRemovedOnCompletion = false
            outerWideContainer.add(breath, forKey: "auraBreath")
        }
    }

    private func addOrbit(to layer: CALayer, duration: TimeInterval, phaseOffset: Double) {
        if layer.animation(forKey: "orbit") != nil { return }
        let startAngle = -phaseOffset * 2.0 * Double.pi
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = startAngle
        anim.toValue = startAngle - 2.0 * Double.pi
        anim.duration = duration
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        anim.isRemovedOnCompletion = false
        layer.add(anim, forKey: "orbit")
    }

    private func stopOrbitAnimations() {
        for layer in [coreBorderGradient, specularGradient, innerWashGradient, outerMidGradient, outerWideGradient] {
            layer.removeAnimation(forKey: "orbit")
        }
        outerWideContainer.removeAnimation(forKey: "auraBreath")
    }

    private func animateOpacity(on layer: CALayer, to target: Float, duration: TimeInterval) {
        let fromVal = layer.presentation()?.opacity ?? layer.opacity
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = fromVal
        anim.toValue = target
        anim.duration = duration
        anim.timingFunction = Motion.easeOut
        layer.opacity = target
        layer.add(anim, forKey: "glowFade")
    }

    private func animateFillColor(to target: CGColor, duration: TimeInterval) {
        let fromVal = layerFillColor(badgeFillLayer)
        let anim = CABasicAnimation(keyPath: "backgroundColor")
        anim.fromValue = fromVal
        anim.toValue = target
        anim.duration = duration
        anim.timingFunction = Motion.easeOut
        badgeFillLayer.backgroundColor = target
        badgeFillLayer.add(anim, forKey: "fillFade")
    }

    private func layerFillColor(_ layer: CALayer) -> CGColor {
        if let pres = layer.presentation()?.backgroundColor {
            return pres
        }
        return layer.backgroundColor ?? Self.idleFillColor
    }
}

private final class MetricPillView: NSView {
    private let keyLabel = NSTextField(labelWithString: "")
    private let valLabel = NSTextField(labelWithString: "0")

    init(label: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        keyLabel.stringValue = label
        keyLabel.font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        keyLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        keyLabel.translatesAutoresizingMaskIntoConstraints = false

        valLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        valLabel.textColor = .white
        valLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [keyLabel, valLabel])
        stack.orientation = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    var baselineAnchor: NSLayoutYAxisAnchor {
        valLabel.firstBaselineAnchor
    }

    func setValue(_ text: String, valueColor: NSColor) {
        valLabel.stringValue = text
        valLabel.textColor = valueColor
    }
}

private final class LimitGaugeView: NSView {
    private let keyLabel = NSTextField(labelWithString: "")
    private let trackView = NSView()
    private let fillView = NSView()
    private let valLabel = NSTextField(labelWithString: "0%")
    private var fillWidthConstraint: NSLayoutConstraint?

    init(label: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        keyLabel.stringValue = label
        keyLabel.font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        keyLabel.textColor = NSColor(white: 0.58, alpha: 1.0)
        keyLabel.translatesAutoresizingMaskIntoConstraints = false

        trackView.wantsLayer = true
        trackView.layer?.cornerRadius = 3
        trackView.layer?.backgroundColor = NSColor(white: 0.22, alpha: 1.0).cgColor
        trackView.translatesAutoresizingMaskIntoConstraints = false

        fillView.wantsLayer = true
        fillView.layer?.cornerRadius = 3
        fillView.translatesAutoresizingMaskIntoConstraints = false
        trackView.addSubview(fillView)

        valLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        valLabel.textColor = .white
        valLabel.translatesAutoresizingMaskIntoConstraints = false

        let fillWidth = fillView.widthAnchor.constraint(equalToConstant: 0)
        fillWidthConstraint = fillWidth

        let stack = NSStackView(views: [keyLabel, trackView, valLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            trackView.widthAnchor.constraint(equalToConstant: 40),
            trackView.heightAnchor.constraint(equalToConstant: 6),
            fillView.leadingAnchor.constraint(equalTo: trackView.leadingAnchor),
            fillView.topAnchor.constraint(equalTo: trackView.topAnchor),
            fillView.bottomAnchor.constraint(equalTo: trackView.bottomAnchor),
            fillWidth,
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func update(percent: Double, accent: NSColor, showBar: Bool, isRemaining: Bool = false) {
        let clamped = max(0.0, min(100.0, percent))
        let color: NSColor
        let isWarning: Bool
        if isRemaining {
            if clamped <= 10 {
                color = .systemRed
                isWarning = true
            } else if clamped <= 25 {
                color = .systemOrange
                isWarning = true
            } else {
                color = NSColor(calibratedRed: 0.45, green: 0.85, blue: 0.56, alpha: 1.0)
                isWarning = false
            }
        } else {
            if clamped >= 85 {
                color = .systemRed
                isWarning = true
            } else if clamped >= 65 {
                color = .systemOrange
                isWarning = true
            } else {
                color = accent
                isWarning = false
            }
        }

        trackView.isHidden = !showBar
        let fillFraction = clamped == 0 ? 0.0 : max(0.04, clamped / 100.0)
        fillWidthConstraint?.constant = CGFloat(40.0 * fillFraction)
        fillView.layer?.backgroundColor = color.cgColor
        valLabel.stringValue = "\(Int(clamped.rounded()))%"
        valLabel.textColor = isWarning ? color : .white
    }
}

/// Manages the Touch Bar Control Strip item and full horizontally-scrollable system-modal token strip.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let bridge = DFRBridge.shared
    private let modalTouchBar = NSTouchBar()
    private let trayItem = NSCustomTouchBarItem(identifier: .trayItem)
    private let trayButton = NSButton(title: "AGY", target: nil, action: nil)

    private let scrollView = NSScrollView()
    private let documentView = TouchBarDocumentView(frame: NSRect(x: 0, y: 0, width: 800, height: 30))
    private let stripStack = NSStackView()
    private let dashboardView = TokenDashboardView(frame: .zero)
    private let dividerView = NSView()
    private let switcherControl = NSSegmentedControl()

    private(set) var isModalPresented = false
    private var appliedHideCloseButton = false
    private var manuallyDismissedForBundleID: String?
    private var currentSnapshots: [AgentSessionSnapshot] = []
    private var selectedAgent: AgentKind?

    var onSelectAgent: ((AgentKind?) -> Void)?

    override init() {
        super.init()
        setupTrayItem()
        setupModalTouchBar()
    }

    private func setupTrayItem() {
        trayButton.target = self
        trayButton.action = #selector(toggleModalFromTray)
        trayButton.bezelStyle = .rounded
        trayButton.imagePosition = .imageLeading
        trayButton.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        trayButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "TokuBar")
        trayButton.title = "0"
        trayItem.view = trayButton
    }

    private func setupModalTouchBar() {
        modalTouchBar.delegate = self
        modalTouchBar.defaultItemIdentifiers = [.tokenDashboard]
        appliedHideCloseButton = Preferences.shared.hideTouchBarCloseButton
        modalTouchBar.escapeKeyReplacementItemIdentifier = appliedHideCloseButton ? .hiddenCloseButton : nil

        dashboardView.onBadgeTap = { [weak self] in
            self?.cycleSelectedAgent()
        }
        dashboardView.onContentSizeChanged = { [weak self] in
            self?.updateScrollDocumentSize()
        }

        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor(white: 0.28, alpha: 1.0).cgColor
        dividerView.translatesAutoresizingMaskIntoConstraints = false

        switcherControl.segmentStyle = .rounded
        switcherControl.trackingMode = .selectOne
        switcherControl.target = self
        switcherControl.action = #selector(switcherChanged)
        switcherControl.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        switcherControl.translatesAutoresizingMaskIntoConstraints = false

        stripStack.orientation = .horizontal
        stripStack.alignment = .centerY
        stripStack.spacing = 10
        stripStack.translatesAutoresizingMaskIntoConstraints = false
        stripStack.addArrangedSubview(dashboardView)
        stripStack.addArrangedSubview(dividerView)
        stripStack.addArrangedSubview(switcherControl)

        documentView.addSubview(stripStack)
        NSLayoutConstraint.activate([
            dividerView.widthAnchor.constraint(equalToConstant: 1),
            dividerView.heightAnchor.constraint(equalToConstant: 16),
            stripStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 4),
            stripStack.centerYAnchor.constraint(equalTo: documentView.centerYAnchor),
            stripStack.heightAnchor.constraint(equalToConstant: 30),
        ])

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.scrollerStyle = .overlay
        scrollView.horizontalScrollElasticity = .automatic
        scrollView.verticalScrollElasticity = .none
        scrollView.documentView = documentView
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            scrollView.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    private func updateScrollDocumentSize() {
        stripStack.layoutSubtreeIfNeeded()
        let contentWidth = ceil(stripStack.fittingSize.width) + 12
        let visibleWidth = max(scrollView.bounds.width, 600)
        let targetWidth = max(contentWidth, visibleWidth)
        if abs(documentView.frame.width - targetWidth) > 1 || documentView.frame.height != 30 {
            documentView.frame = NSRect(x: 0, y: 0, width: targetWidth, height: 30)
        }
    }

    func start() {
        guard bridge.isAvailable else { return }
        updateCloseButtonVisibility()
        updateControlStripVisibility()
    }

    func updateCloseButtonVisibility() {
        let hideClose = Preferences.shared.hideTouchBarCloseButton
        let targetEscId: NSTouchBarItem.Identifier? = hideClose ? .hiddenCloseButton : nil
        let changed = (modalTouchBar.escapeKeyReplacementItemIdentifier != targetEscId) || (appliedHideCloseButton != hideClose)
        appliedHideCloseButton = hideClose
        modalTouchBar.escapeKeyReplacementItemIdentifier = targetEscId
        guard bridge.isAvailable else { return }
        bridge.setShowsCloseBoxWhenFrontMost(!hideClose)
        if changed && isModalPresented {
            bridge.dismissSystemModal(modalTouchBar)
            bridge.presentSystemModal(modalTouchBar, placement: 0, systemTrayIdentifier: .trayItem)
        }
    }

    func stop() {
        dismissModal(manual: false)
        if bridge.isAvailable {
            bridge.setControlStripPresence(false, for: .trayItem)
            bridge.removeSystemTrayItem(trayItem)
        }
    }

    func updateControlStripVisibility() {
        guard bridge.isAvailable else { return }
        if Preferences.shared.showControlStripPill {
            bridge.addSystemTrayItem(trayItem)
            bridge.setControlStripPresence(true, for: .trayItem)
        } else {
            bridge.setControlStripPresence(false, for: .trayItem)
            bridge.removeSystemTrayItem(trayItem)
        }
    }

    func update(
        snapshots: [AgentSessionSnapshot],
        primarySnapshot: AgentSessionSnapshot?,
        frontmostBundleID: String?,
        shouldAutoShow: Bool
    ) {
        currentSnapshots = snapshots

        if let dismissed = manuallyDismissedForBundleID, dismissed != frontmostBundleID {
            manuallyDismissedForBundleID = nil
        }

        // Update Control Strip pill
        let prefs = Preferences.shared
        if let primary = primarySnapshot {
            trayButton.image = primary.agent.brandIcon(pointSize: 15, forLightBackground: false)
            trayButton.contentTintColor = nil
            let prefix = (prefs.showStatusDot && primary.isRunning) ? "● " : ""
            if prefs.isSectionEnabled(.fiveHourLimit), let rl = primary.usage.rateLimitPrimaryPercent {
                trayButton.title = "\(prefix)\(Int(rl.rounded()))%"
            } else if prefs.isSectionEnabled(.contextWindow), let ctx = primary.usage.contextPercent {
                trayButton.title = "\(prefix)\(Int((ctx * 100).rounded()))%"
            } else {
                trayButton.title = prefix + TokenUsage.formatCompact(primary.usage.totalTokens)
            }
        } else {
            trayButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "TokuBar")
            trayButton.contentTintColor = .secondaryLabelColor
            trayButton.title = "–"
        }

        // Update dashboard view + scrollable content width
        let runningCount = snapshots.filter(\.isRunning).count
        dashboardView.update(snapshot: primarySnapshot, activeCount: runningCount, animatedOrder: false)
        updateSwitcher(snapshots: snapshots, active: primarySnapshot?.agent)
        updateScrollDocumentSize()

        guard bridge.isAvailable else { return }
        switch prefs.displayMode {
        case .always:
            if !isModalPresented && manuallyDismissedForBundleID == nil {
                presentModal()
            }
        case .trayOnly:
            break
        case .auto:
            if shouldAutoShow {
                if !isModalPresented && manuallyDismissedForBundleID != frontmostBundleID {
                    presentModal()
                }
            } else if isModalPresented {
                dismissModal(manual: false)
            }
        }
    }

    func presentModal() {
        guard bridge.isAvailable else { return }
        manuallyDismissedForBundleID = nil
        let hideClose = Preferences.shared.hideTouchBarCloseButton
        appliedHideCloseButton = hideClose
        modalTouchBar.escapeKeyReplacementItemIdentifier = hideClose ? .hiddenCloseButton : nil
        bridge.setShowsCloseBoxWhenFrontMost(!hideClose)
        bridge.presentSystemModal(modalTouchBar, placement: 0, systemTrayIdentifier: .trayItem)
        isModalPresented = true
    }

    func dismissModal(manual: Bool, frontmostBundleID: String? = nil) {
        guard bridge.isAvailable else { return }
        bridge.dismissSystemModal(modalTouchBar)
        isModalPresented = false
        if manual {
            manuallyDismissedForBundleID = frontmostBundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
    }

    @objc func toggleModalFromTray() {
        if isModalPresented {
            dismissModal(manual: true)
        } else {
            presentModal()
        }
    }

    private func updateSwitcher(snapshots: [AgentSessionSnapshot], active: AgentKind?) {
        let visibleAgents = snapshots.map(\.agent)
        if !Preferences.shared.showAgentSwitcher || visibleAgents.count <= 1 {
            dividerView.isHidden = true
            switcherControl.isHidden = true
            return
        }
        dividerView.isHidden = false
        switcherControl.isHidden = false
        if switcherControl.segmentCount != visibleAgents.count {
            switcherControl.segmentCount = visibleAgents.count
        }
        for (idx, agent) in visibleAgents.enumerated() {
            let isRun = snapshots[idx].isRunning
            let label = isRun ? "● \(agent.shortName)" : agent.shortName
            switcherControl.setLabel(label, forSegment: idx)
            switcherControl.setWidth(0, forSegment: idx)
            if agent == active {
                switcherControl.selectedSegment = idx
            }
        }
    }

    @objc private func switcherChanged() {
        let idx = switcherControl.selectedSegment
        let visibleAgents = currentSnapshots.map(\.agent)
        guard idx >= 0 && idx < visibleAgents.count else { return }
        selectedAgent = visibleAgents[idx]
        onSelectAgent?(selectedAgent)
    }

    private func cycleSelectedAgent() {
        guard currentSnapshots.count > 1 else { return }
        let order = currentSnapshots.map(\.agent)
        if let cur = selectedAgent, let idx = order.firstIndex(of: cur) {
            selectedAgent = order[(idx + 1) % order.count]
        } else {
            selectedAgent = order.dropFirst().first ?? order.first
        }
        onSelectAgent?(selectedAgent)
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case .tokenDashboard:
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = scrollView
            item.visibilityPriority = .high
            return item
        case .hiddenCloseButton:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let emptyView = NSView(frame: NSRect(x: 0, y: 0, width: 0, height: 30))
            emptyView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                emptyView.widthAnchor.constraint(equalToConstant: 0),
                emptyView.heightAnchor.constraint(equalToConstant: 30),
            ])
            item.view = emptyView
            return item
        default:
            return nil
        }
    }
}
