import AppKit
import Foundation
import QuartzCore

/// Unified native macOS grouped list for drag-and-drop Touch Bar section ordering.
/// Uses `mouseDownCanMoveWindow = false` and an AppKit `trackEvents` drag loop (pointer capture)
/// so dragging works reliably even inside `isMovableByWindowBackground = true` windows and never drops `mouseUp`.
final class DraggableSectionListView: NSView {
    var onOrderChanged: (([TouchBarSection]) -> Void)?
    var onToggleChanged: ((TouchBarSection, Bool) -> Void)?

    private let rowHeight: CGFloat = 34
    private var sections: [TouchBarSection] = []
    private var rowViews: [TouchBarSection: DraggableSectionRowView] = [:]

    private var draggingSection: TouchBarSection?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override var intrinsicContentSize: NSSize {
        let count = max(1, sections.count)
        return NSSize(width: NSView.noIntrinsicMetric, height: CGFloat(count) * rowHeight)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false
        updateContainerColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateContainerColors()
    }

    private func updateContainerColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = (isDark ? NSColor(white: 1.0, alpha: 0.10) : NSColor(white: 0.0, alpha: 0.09)).cgColor
        }
    }

    func reload(order: [TouchBarSection]) {
        guard draggingSection == nil else { return }
        sections = order

        let orderSet = Set(order)
        for (sec, view) in rowViews where !orderSet.contains(sec) {
            view.removeFromSuperview()
            rowViews.removeValue(forKey: sec)
        }

        for sec in order {
            let row: DraggableSectionRowView
            if let existing = rowViews[sec] {
                row = existing
            } else {
                row = DraggableSectionRowView(section: sec)
                row.onToggle = { [weak self] enabled in
                    self?.onToggleChanged?(sec, enabled)
                }
                row.onDragRequested = { [weak self] downEvent in
                    self?.runDragLoop(for: sec, startEvent: downEvent)
                }
                addSubview(row)
                rowViews[sec] = row
            }
            row.setEnabledState(Preferences.shared.isSectionEnabled(sec))
        }

        invalidateIntrinsicContentSize()
        layoutRows(animated: false)
    }

    override func layout() {
        super.layout()
        if draggingSection == nil {
            layoutRows(animated: false)
        }
    }

    private func yPosition(for index: Int) -> CGFloat {
        return CGFloat(index) * rowHeight
    }

    private func layoutRows(animated: Bool) {
        let w = bounds.width
        let lastIdx = sections.count - 1
        let apply = {
            for (idx, sec) in self.sections.enumerated() {
                guard let row = self.rowViews[sec] else { continue }
                row.setSeparatorVisible(idx < lastIdx && self.draggingSection != sec)
                guard sec != self.draggingSection else { continue }
                let targetFrame = NSRect(x: 0, y: self.yPosition(for: idx), width: w, height: self.rowHeight)
                if animated && !Motion.reduceMotion {
                    row.animator().frame = targetFrame
                } else {
                    row.frame = targetFrame
                }
            }
        }

        if animated && !Motion.reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.reorderDuration
                ctx.timingFunction = Motion.easeInOut
                apply()
            }
        } else {
            apply()
        }
    }

    /// Captures pointer events from `mouseDown` through `mouseUp` so dragging stays locked
    /// even if the cursor moves rapidly outside the row or window bounds.
    private func runDragLoop(for section: TouchBarSection, startEvent: NSEvent) {
        guard draggingSection == nil,
              let window = self.window,
              let row = rowViews[section] else {
            return
        }

        draggingSection = section
        let startPt = convert(startEvent.locationInWindow, from: nil)
        let startRowY = row.frame.origin.y
        let maxY = yPosition(for: max(0, sections.count - 1))

        // Bring dragged row above siblings with crisp elevated styling
        row.removeFromSuperview()
        addSubview(row)
        row.setSeparatorVisible(false)
        row.setDragging(true)

        var orderChanged = false

        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] event, stop in
            guard let self = self, let event = event else {
                stop.pointee = true
                return
            }

            switch event.type {
            case .leftMouseDragged:
                let pt = self.convert(event.locationInWindow, from: nil)
                let deltaY = pt.y - startPt.y
                let dampedY = Motion.rubberBand(startRowY + deltaY, min: 0, max: maxY, resistance: 0.25)
                row.frame = NSRect(x: 0, y: dampedY, width: self.bounds.width, height: self.rowHeight)

                if let currentIdx = self.sections.firstIndex(of: section) {
                    let midY = dampedY + (self.rowHeight / 2.0)
                    let targetIdx = max(0, min(self.sections.count - 1, Int(floor(midY / self.rowHeight))))
                    if targetIdx != currentIdx {
                        self.sections.remove(at: currentIdx)
                        self.sections.insert(section, at: targetIdx)
                        orderChanged = true
                        self.layoutRows(animated: true)
                        self.onOrderChanged?(self.sections)
                    }
                }
            case .leftMouseUp:
                stop.pointee = true
            default:
                break
            }
        }

        draggingSection = nil
        row.setDragging(false)
        layoutRows(animated: true)
        if orderChanged {
            onOrderChanged?(sections)
        }
    }
}

private final class DraggableSectionRowView: NSView {
    let section: TouchBarSection
    var onToggle: ((Bool) -> Void)?
    var onDragRequested: ((NSEvent) -> Void)?

    private let gripView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let tagLabel = NSTextField(labelWithString: "")
    private let toggleSwitch = NSSwitch()
    private let separator = NSView()

    private var isHovered = false
    private var isDragging = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if toggleSwitch.frame.insetBy(dx: -8, dy: -6).contains(local) {
            return toggleSwitch
        }
        return self
    }

    init(section: TouchBarSection) {
        self.section = section
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        setupUI()
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func setupUI() {
        gripView.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Drag to reorder")
        gripView.contentTintColor = .tertiaryLabelColor
        gripView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .regular)
        gripView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = section.title
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        tagLabel.stringValue = section.shortTag
        tagLabel.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .medium)
        tagLabel.textColor = .tertiaryLabelColor
        tagLabel.alignment = .right
        tagLabel.translatesAutoresizingMaskIntoConstraints = false

        toggleSwitch.controlSize = .mini
        toggleSwitch.target = self
        toggleSwitch.action = #selector(switchChanged)
        toggleSwitch.translatesAutoresizingMaskIntoConstraints = false

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false

        addSubview(gripView)
        addSubview(titleLabel)
        addSubview(tagLabel)
        addSubview(toggleSwitch)
        addSubview(separator)

        NSLayoutConstraint.activate([
            gripView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            gripView.centerYAnchor.constraint(equalTo: centerYAnchor),
            gripView.widthAnchor.constraint(equalToConstant: 12),
            gripView.heightAnchor.constraint(equalToConstant: 12),

            titleLabel.leadingAnchor.constraint(equalTo: gripView.trailingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            toggleSwitch.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            toggleSwitch.centerYAnchor.constraint(equalTo: centerYAnchor),

            tagLabel.trailingAnchor.constraint(equalTo: toggleSwitch.leadingAnchor, constant: -12),
            tagLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 34),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),
        ])
    }

    func setSeparatorVisible(_ visible: Bool) {
        separator.isHidden = !visible
    }

    func setEnabledState(_ enabled: Bool) {
        toggleSwitch.state = enabled ? .on : .off
        titleLabel.textColor = enabled ? .labelColor : .tertiaryLabelColor
        tagLabel.textColor = enabled ? .secondaryLabelColor : .quaternaryLabelColor
    }

    func setDragging(_ dragging: Bool) {
        isDragging = dragging
        updateColors()
        if dragging {
            NSCursor.closedHand.push()
            layer?.cornerRadius = 8
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.24
            layer?.shadowRadius = 10
            layer?.shadowOffset = CGSize(width: 0, height: -2)
        } else {
            NSCursor.pop()
            layer?.cornerRadius = 0
            layer?.shadowOpacity = 0
            layer?.shadowRadius = 0
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            separator.layer?.backgroundColor = (isDark ? NSColor(white: 1.0, alpha: 0.08) : NSColor(white: 0.0, alpha: 0.075)).cgColor
            if isDragging {
                layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                layer?.borderWidth = 1.0
                layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor
            } else if isHovered {
                layer?.backgroundColor = (isDark ? NSColor(white: 1.0, alpha: 0.05) : NSColor(white: 0.0, alpha: 0.035)).cgColor
                layer?.borderWidth = 0
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
                layer?.borderWidth = 0
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if !isDragging { NSCursor.openHand.set() }
        updateColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if !isDragging { NSCursor.arrow.set() }
        updateColors()
    }

    override func mouseDown(with event: NSEvent) {
        let localPt = convert(event.locationInWindow, from: nil)
        if toggleSwitch.frame.insetBy(dx: -8, dy: -6).contains(localPt) {
            super.mouseDown(with: event)
            return
        }
        onDragRequested?(event)
    }

    @objc private func switchChanged() {
        let on = (toggleSwitch.state == .on)
        setEnabledState(on)
        onToggle?(on)
    }
}
