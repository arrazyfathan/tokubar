import AppKit
import Foundation
import QuartzCore

/// Realistic interactive 2.5D MacBook Pro Touch Bar hardware deck preview.
/// Renders anodized aluminum chassis (adapts to Light/Dark appearance), chamfered `esc` keycap,
/// recessed glossy OLED bezel with subtle static optical glass reflection, live horizontally-scrollable
/// `TokenDashboardView`, Control Strip mock, and recessed Touch ID sensor.
final class TouchBarPreviewView: NSView {
    private let deckView = MacBookDeckBackdropView()
    private let escKeyView = PhysicalKeycapView(label: "esc")
    private let touchIDView = TouchIDKeyView()

    private let oledBezel = NSView()
    private let oledScrollView = NSScrollView()
    private let oledDocumentView = FlippedPreviewDocumentView(frame: NSRect(x: 0, y: 0, width: 640, height: 30))
    private let dashboardView = TokenDashboardView(frame: .zero)
    private let controlStripMock = ControlStripMockView()
    private let glassReflectionLayer = CAGradientLayer()

    var onCycleAgent: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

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

        deckView.translatesAutoresizingMaskIntoConstraints = false

        // Recessed glossy pitch-black OLED glass channel
        oledBezel.wantsLayer = true
        oledBezel.layer?.backgroundColor = NSColor(calibratedRed: 0.022, green: 0.022, blue: 0.028, alpha: 1.0).cgColor
        oledBezel.layer?.cornerRadius = 6
        oledBezel.layer?.cornerCurve = .continuous
        oledBezel.layer?.borderWidth = 1.0
        oledBezel.layer?.borderColor = NSColor(white: 0.0, alpha: 0.85).cgColor
        oledBezel.layer?.masksToBounds = true
        oledBezel.translatesAutoresizingMaskIntoConstraints = false

        dashboardView.onBadgeTap = { [weak self] in
            self?.onCycleAgent?()
        }
        dashboardView.onContentSizeChanged = { [weak self] in
            self?.updateDocumentSize()
        }
        oledDocumentView.addSubview(dashboardView)
        NSLayoutConstraint.activate([
            dashboardView.leadingAnchor.constraint(equalTo: oledDocumentView.leadingAnchor, constant: 2),
            dashboardView.centerYAnchor.constraint(equalTo: oledDocumentView.centerYAnchor),
            dashboardView.heightAnchor.constraint(equalToConstant: 30),
        ])

        oledScrollView.translatesAutoresizingMaskIntoConstraints = false
        oledScrollView.drawsBackground = false
        oledScrollView.borderType = .noBorder
        oledScrollView.hasHorizontalScroller = false
        oledScrollView.hasVerticalScroller = false
        oledScrollView.horizontalScrollElasticity = .automatic
        oledScrollView.verticalScrollElasticity = .none
        oledScrollView.documentView = oledDocumentView

        controlStripMock.translatesAutoresizingMaskIntoConstraints = false

        oledBezel.addSubview(oledScrollView)
        oledBezel.addSubview(controlStripMock)

        NSLayoutConstraint.activate([
            oledScrollView.leadingAnchor.constraint(equalTo: oledBezel.leadingAnchor, constant: 4),
            oledScrollView.trailingAnchor.constraint(equalTo: controlStripMock.leadingAnchor, constant: -4),
            oledScrollView.centerYAnchor.constraint(equalTo: oledBezel.centerYAnchor),
            oledScrollView.heightAnchor.constraint(equalToConstant: 30),

            controlStripMock.trailingAnchor.constraint(equalTo: oledBezel.trailingAnchor, constant: -4),
            controlStripMock.centerYAnchor.constraint(equalTo: oledBezel.centerYAnchor),
            controlStripMock.heightAnchor.constraint(equalToConstant: 26),
        ])

        // Subtle physical top-edge OLED glass reflection (static, never distracting)
        glassReflectionLayer.colors = [
            NSColor(white: 1.0, alpha: 0.075).cgColor,
            NSColor(white: 1.0, alpha: 0.015).cgColor,
            NSColor(white: 1.0, alpha: 0.0).cgColor,
        ]
        glassReflectionLayer.locations = [0.0, 0.42, 1.0]
        glassReflectionLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        glassReflectionLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        oledBezel.layer?.addSublayer(glassReflectionLayer)

        escKeyView.translatesAutoresizingMaskIntoConstraints = false
        touchIDView.translatesAutoresizingMaskIntoConstraints = false

        deckView.addSubview(escKeyView)
        deckView.addSubview(oledBezel)
        deckView.addSubview(touchIDView)

        NSLayoutConstraint.activate([
            escKeyView.leadingAnchor.constraint(equalTo: deckView.leadingAnchor, constant: 10),
            escKeyView.centerYAnchor.constraint(equalTo: deckView.centerYAnchor, constant: -5),
            escKeyView.widthAnchor.constraint(equalToConstant: 38),
            escKeyView.heightAnchor.constraint(equalToConstant: 32),

            touchIDView.trailingAnchor.constraint(equalTo: deckView.trailingAnchor, constant: -10),
            touchIDView.centerYAnchor.constraint(equalTo: deckView.centerYAnchor, constant: -5),
            touchIDView.widthAnchor.constraint(equalToConstant: 32),
            touchIDView.heightAnchor.constraint(equalToConstant: 32),

            oledBezel.leadingAnchor.constraint(equalTo: escKeyView.trailingAnchor, constant: 8),
            oledBezel.trailingAnchor.constraint(equalTo: touchIDView.leadingAnchor, constant: -8),
            oledBezel.centerYAnchor.constraint(equalTo: deckView.centerYAnchor, constant: -5),
            oledBezel.heightAnchor.constraint(equalToConstant: 34),
        ])

        addSubview(deckView)
        NSLayoutConstraint.activate([
            deckView.leadingAnchor.constraint(equalTo: leadingAnchor),
            deckView.trailingAnchor.constraint(equalTo: trailingAnchor),
            deckView.topAnchor.constraint(equalTo: topAnchor),
            deckView.bottomAnchor.constraint(equalTo: bottomAnchor),
            deckView.heightAnchor.constraint(equalToConstant: 74),
        ])
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassReflectionLayer.frame = oledBezel.bounds
        CATransaction.commit()
        updateDocumentSize()
    }

    func update(snapshot: AgentSessionSnapshot?, activeCount: Int, animated: Bool) {
        dashboardView.update(snapshot: snapshot, activeCount: activeCount, animatedOrder: animated)
        controlStripMock.update(snapshot: snapshot)
        updateDocumentSize()
    }

    private func updateDocumentSize() {
        dashboardView.layoutSubtreeIfNeeded()
        let contentW = ceil(dashboardView.fittingSize.width) + 8
        let minW = max(oledScrollView.bounds.width, 220)
        let targetW = max(contentW, minW)
        if abs(oledDocumentView.frame.width - targetW) > 1 || oledDocumentView.frame.height != 30 {
            oledDocumentView.frame = NSRect(x: 0, y: 0, width: targetW, height: 30)
        }
    }
}

private final class FlippedPreviewDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class MacBookDeckBackdropView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let deckPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)

        let topColor = isDark
            ? NSColor(calibratedRed: 0.20, green: 0.205, blue: 0.22, alpha: 1.0)
            : NSColor(calibratedRed: 0.88, green: 0.885, blue: 0.90, alpha: 1.0)
        let midColor = isDark
            ? NSColor(calibratedRed: 0.14, green: 0.145, blue: 0.16, alpha: 1.0)
            : NSColor(calibratedRed: 0.82, green: 0.825, blue: 0.845, alpha: 1.0)
        let botColor = isDark
            ? NSColor(calibratedRed: 0.105, green: 0.11, blue: 0.12, alpha: 1.0)
            : NSColor(calibratedRed: 0.76, green: 0.77, blue: 0.795, alpha: 1.0)

        if let grad = NSGradient(colorsAndLocations: (topColor, 0.0), (midColor, 0.55), (botColor, 1.0)) {
            grad.draw(in: deckPath, angle: -90)
        }

        NSGraphicsContext.saveGraphicsState()
        deckPath.addClip()

        let topRim = NSBezierPath()
        topRim.move(to: NSPoint(x: 10, y: bounds.height - 1.2))
        topRim.line(to: NSPoint(x: bounds.width - 10, y: bounds.height - 1.2))
        (isDark ? NSColor(white: 1.0, alpha: 0.12) : NSColor(white: 1.0, alpha: 0.75)).setStroke()
        topRim.lineWidth = 1.0
        topRim.stroke()

        // Number-row keycap silhouettes along bottom edge
        let keyCount = 13
        let padX: CGFloat = 10
        let gap: CGFloat = 5
        let totalW = bounds.width - (padX * 2) - (gap * CGFloat(keyCount - 1))
        let keyW = totalW / CGFloat(keyCount)
        let keyColor = isDark
            ? NSColor(calibratedWhite: 0.06, alpha: 0.90)
            : NSColor(calibratedWhite: 0.13, alpha: 0.88)
        let keyRim = isDark
            ? NSColor(white: 1.0, alpha: 0.07)
            : NSColor(white: 1.0, alpha: 0.16)

        for i in 0..<keyCount {
            let x = padX + CGFloat(i) * (keyW + gap)
            let rect = NSRect(x: x, y: -6, width: keyW, height: 15)
            let p = NSBezierPath(roundedRect: rect, xRadius: 3.5, yRadius: 3.5)
            keyColor.setFill()
            p.fill()
            keyRim.setStroke()
            p.lineWidth = 0.6
            p.stroke()
        }

        NSGraphicsContext.restoreGraphicsState()

        (isDark ? NSColor(white: 1.0, alpha: 0.09) : NSColor(white: 0.0, alpha: 0.12)).setStroke()
        deckPath.lineWidth = 1.0
        deckPath.stroke()
    }
}

private final class PhysicalKeycapView: NSView {
    private let titleText: String

    init(label: String) {
        self.titleText = label
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        let well = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        NSColor(calibratedWhite: 0.03, alpha: 1.0).setFill()
        well.fill()

        let capRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let cap = NSBezierPath(roundedRect: capRect, xRadius: 4.5, yRadius: 4.5)
        if let grad = NSGradient(
            starting: NSColor(calibratedWhite: 0.16, alpha: 1.0),
            ending: NSColor(calibratedWhite: 0.09, alpha: 1.0)
        ) {
            grad.draw(in: cap, angle: -90)
        }
        NSColor(white: 1.0, alpha: 0.11).setStroke()
        cap.lineWidth = 0.7
        cap.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: NSColor(white: 0.78, alpha: 1.0),
        ]
        let str = NSAttributedString(string: titleText, attributes: attrs)
        let sz = str.size()
        str.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2))
    }
}

private final class TouchIDKeyView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let well = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        NSColor(calibratedWhite: 0.03, alpha: 1.0).setFill()
        well.fill()

        let capRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let cap = NSBezierPath(roundedRect: capRect, xRadius: 4.5, yRadius: 4.5)
        NSColor(calibratedWhite: 0.09, alpha: 1.0).setFill()
        cap.fill()
        NSColor(white: 1.0, alpha: 0.08).setStroke()
        cap.lineWidth = 0.7
        cap.stroke()

        let ringRect = bounds.insetBy(dx: 7.5, dy: 7.5)
        let ring = NSBezierPath(ovalIn: ringRect)
        NSColor(white: 1.0, alpha: 0.13).setStroke()
        ring.lineWidth = 0.9
        ring.stroke()
    }
}

private final class ControlStripMockView: NSView {
    private let stack = NSStackView()
    private let pillView = NSView()
    private let pillIcon = NSImageView()
    private let pillLabel = NSTextField(labelWithString: "70%")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor(white: 0.25, alpha: 1.0).cgColor
        sep.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sep.widthAnchor.constraint(equalToConstant: 1),
            sep.heightAnchor.constraint(equalToConstant: 14),
        ])

        pillView.wantsLayer = true
        pillView.layer?.cornerRadius = 5
        pillView.layer?.backgroundColor = NSColor(white: 0.18, alpha: 1.0).cgColor
        pillView.translatesAutoresizingMaskIntoConstraints = false

        pillIcon.imageScaling = .scaleProportionallyDown
        pillIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pillIcon.widthAnchor.constraint(equalToConstant: 11),
            pillIcon.heightAnchor.constraint(equalToConstant: 11),
        ])

        pillLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        pillLabel.textColor = .white

        let pillStack = NSStackView(views: [pillIcon, pillLabel])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 3
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        pillView.addSubview(pillStack)
        NSLayoutConstraint.activate([
            pillStack.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 5),
            pillStack.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -5),
            pillStack.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            pillView.heightAnchor.constraint(equalToConstant: 20),
        ])

        let bright = makeControlGlyph("sun.max")
        let vol = makeControlGlyph("speaker.wave.2")

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(sep)
        stack.addArrangedSubview(pillView)
        stack.addArrangedSubview(bright)
        stack.addArrangedSubview(vol)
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

    private func makeControlGlyph(_ symbol: String) -> NSImageView {
        let iv = NSImageView()
        iv.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iv.contentTintColor = NSColor(white: 0.58, alpha: 1.0)
        iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .medium)
        iv.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalToConstant: 13),
            iv.heightAnchor.constraint(equalToConstant: 13),
        ])
        return iv
    }

    func update(snapshot: AgentSessionSnapshot?) {
        let prefs = Preferences.shared
        pillView.isHidden = !prefs.showControlStripPill
        guard prefs.showControlStripPill else { return }

        if let snap = snapshot {
            pillIcon.image = snap.agent.brandIcon(pointSize: 11, forLightBackground: false)
            if prefs.isSectionEnabled(.fiveHourLimit), let rl = snap.usage.rateLimitPrimaryPercent {
                pillLabel.stringValue = "\(Int(rl.rounded()))%"
            } else if prefs.isSectionEnabled(.contextWindow), let ctx = snap.usage.contextPercent {
                pillLabel.stringValue = "\(Int((ctx * 100).rounded()))%"
            } else {
                pillLabel.stringValue = TokenUsage.formatCompact(snap.usage.totalTokens)
            }
        } else {
            pillIcon.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            pillLabel.stringValue = "–"
        }
    }
}
