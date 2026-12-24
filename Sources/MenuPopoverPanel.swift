import AppKit
import Foundation
import QuartzCore

/// Crafted native macOS Settings window for TokuBar.
/// Uses true macOS titled/closable window chrome (no glass blur, native Light/Dark surfaces),
/// calm sentence-case hierarchy, unified grouped inset cards, interactive Touch Bar hardware preview,
/// drag-to-reorder section list, and an About pane crediting Ar Razy Fathan Rabbani with live versioning.
final class MenuPopoverPanel: NSWindow {
    enum Tab: Int, CaseIterable {
        case layout = 0
        case agents = 1
        case appearance = 2
        case general = 3
        case about = 4

        var title: String {
            switch self {
            case .layout: return "Layout"
            case .agents: return "Agents"
            case .appearance: return "Appearance"
            case .general: return "General"
            case .about: return "About"
            }
        }

        var symbol: String {
            switch self {
            case .layout: return "slider.horizontal.3"
            case .agents: return "sparkles"
            case .appearance: return "paintbrush"
            case .general: return "gearshape"
            case .about: return "info.circle"
            }
        }

        init?(argument: String) {
            switch argument.lowercased() {
            case "layout": self = .layout
            case "agents": self = .agents
            case "appearance": self = .appearance
            case "general": self = .general
            case "about": self = .about
            default: return nil
            }
        }
    }

    var onSelectAgent: ((AgentKind?) -> Void)?
    var onCycleAgent: (() -> Void)?
    var onToggleTouchBar: (() -> Void)?
    var onPreferencesChanged: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onQuit: (() -> Void)?
    var onRequestClose: (() -> Void)?

    private let rootView = NSView()
    private let tabBar = SettingsTabBarView()
    private let bodyContainer = NSView()
    private var activeTab: Tab = .layout

    // Preview (shown on Layout, Agents & Appearance tabs)
    private let previewWrapper = NSStackView()
    private let previewView = TouchBarPreviewView()
    private let previewCaption = NSTextField(labelWithString: "")

    // Tab views
    private let layoutTabView = NSStackView()
    private let agentsTabView = NSStackView()
    private let appearanceTabView = NSStackView()
    private let generalTabView = NSStackView()
    private let aboutTabView = NSStackView()

    // Layout tab controls
    private let sectionListView = DraggableSectionListView()
    private let statusDotSwitch = NSSwitch()
    private let agentNameSwitch = NSSwitch()
    private let switcherSwitch = NSSwitch()

    // Agents tab controls
    private let autoSelectBtn = TactilePillButton(title: "Auto-select")
    private let touchBarBtn = TactilePillButton(title: "Touch Bar")
    private let agentsListCard = GroupedCardView()
    private let agentsRowsStack = NSStackView()

    // Appearance tab controls
    private let themeControl = NSSegmentedControl(labels: ["System", "Light", "Dark"], trackingMode: .selectOne, target: nil, action: nil)
    private let dynamicBrandGlowSwitch = NSSwitch()
    private let liquidGlassSwitch = NSSwitch()
    private let cornerRadiusSlider = NSSlider(value: 6.5, minValue: 0.0, maxValue: 12.0, target: nil, action: nil)
    private let cornerRadiusValueLabel = NSTextField(labelWithString: "6.5 pt")
    private let glowModeSubtitle = NSTextField(labelWithString: "")
    private let glowSimulateBtn = TactilePillButton(title: "Thinking")
    private let glowPreviewGallery = ThinkingGlowGalleryView()
    private var isSimulatingThinkingGlow = true
    private var selectedGlowPreviewAgent: AgentKind?

    // General tab controls
    private let modeControl = NSSegmentedControl(labels: ["Auto", "Always", "Pill Only"], trackingMode: .selectOne, target: nil, action: nil)
    private let modeCaption = NSTextField(wrappingLabelWithString: "")
    private let menuBarSwitch = NSSwitch()
    private let controlStripSwitch = NSSwitch()
    private let hideCloseButtonSwitch = NSSwitch()
    private let rexIdleSwitch = NSSwitch()

    // About tab controls
    private let aboutIconButton = TactileIconButton()
    private let aboutTouchBarValue = NSTextField(labelWithString: "")
    private let updateButton = TactileActionButton(title: "Check for Updates")
    private let updateStatusLabel = NSTextField(labelWithString: "")
    private let releaseNotesLink = TactileLinkButton(title: "Release Notes")
    private let copyDiagButton = TactileActionButton(title: "Copy Diagnostics")
    private var copyResetWorkItem: DispatchWorkItem?
    private var latestAvailableReleaseURL: URL?

    private var lastSnapshots: [AgentSessionSnapshot] = []
    private var lastPrimary: AgentSessionSnapshot?
    private var lastPresence = RuntimeAgentPresence()
    private var lastTouchBarShown = false

    private let windowSize = NSSize(width: 560, height: 672)

    init() {
        let initialRect = NSRect(origin: .zero, size: NSSize(width: 560, height: 672))
        super.init(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        title = "TokuBar"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        backgroundColor = .windowBackgroundColor
        minSize = windowSize
        maxSize = windowSize
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        standardWindowButton(.zoomButton)?.isHidden = true

        rootView.wantsLayer = true
        rootView.frame = initialRect
        rootView.autoresizingMask = [.width, .height]
        contentView = rootView

        applyTheme()
        setupUI()
        syncSettingsControls()
        switchTab(.layout, animated: false)
    }

    override func cancelOperation(_ sender: Any?) {
        // Keyboard-initiated dismiss: zero animation (instant, Raycast-fast)
        onRequestClose?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onRequestClose?()
            return
        }
        super.keyDown(with: event)
    }

    func applyTheme() {
        appearance = Preferences.shared.themeMode.appearance
        backgroundColor = .windowBackgroundColor
    }

    // MARK: - Version Metadata

    private var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    private var shortVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (Build \(build))"
    }

    // MARK: - UI Construction

    private func setupUI() {
        let outerStack = NSStackView()
        outerStack.orientation = .vertical
        outerStack.alignment = .leading
        outerStack.spacing = 0
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(outerStack)

        NSLayoutConstraint.activate([
            outerStack.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            outerStack.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            outerStack.topAnchor.constraint(equalTo: rootView.topAnchor),
            outerStack.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])

        // 1. Unified Top Preferences Bar (native traffic lights sit cleanly on the left)
        let headerBar = NSView()
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        tabBar.onSelect = { [weak self] tab in
            self?.switchTab(tab, animated: true)
        }
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(tabBar)

        let refreshBtn = TactileGlyphButton(symbol: "arrow.clockwise", tooltip: "Refresh agent sessions")
        refreshBtn.onPress = { [weak self] in
            self?.onRefresh?()
        }
        refreshBtn.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(refreshBtn)

        NSLayoutConstraint.activate([
            headerBar.heightAnchor.constraint(equalToConstant: 52),
            tabBar.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor),
            tabBar.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor, constant: 2),
            refreshBtn.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -14),
            refreshBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor, constant: 2),
        ])

        let headerDivider = makeSeparator()

        // 2. Main Body Area
        bodyContainer.wantsLayer = true
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false

        let bodyStack = NSStackView()
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 14
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(bodyStack)

        NSLayoutConstraint.activate([
            bodyStack.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 22),
            bodyStack.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -22),
            bodyStack.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 16),
            bodyStack.bottomAnchor.constraint(lessThanOrEqualTo: bodyContainer.bottomAnchor, constant: -18),
        ])

        // Interactive Realistic Touch Bar Preview (shown cleanly on Layout, Agents & Appearance)
        previewWrapper.orientation = .vertical
        previewWrapper.alignment = .leading
        previewWrapper.spacing = 6
        previewWrapper.translatesAutoresizingMaskIntoConstraints = false

        previewView.onCycleAgent = { [weak self] in
            self?.selectedGlowPreviewAgent = nil
            self?.onCycleAgent?()
        }

        previewCaption.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        previewCaption.textColor = .tertiaryLabelColor
        previewCaption.stringValue = "Click the badge to switch agents or scroll horizontally to inspect overflow."

        previewWrapper.addArrangedSubview(previewView)
        previewWrapper.addArrangedSubview(previewCaption)
        previewView.widthAnchor.constraint(equalTo: previewWrapper.widthAnchor).isActive = true

        setupLayoutTab()
        setupAgentsTab()
        setupAppearanceTab()
        setupGeneralTab()
        setupAboutTab()

        bodyStack.addArrangedSubview(previewWrapper)
        bodyStack.addArrangedSubview(layoutTabView)
        bodyStack.addArrangedSubview(agentsTabView)
        bodyStack.addArrangedSubview(appearanceTabView)
        bodyStack.addArrangedSubview(generalTabView)
        bodyStack.addArrangedSubview(aboutTabView)

        for v in [previewWrapper, layoutTabView, agentsTabView, appearanceTabView, generalTabView, aboutTabView] {
            v.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        }

        outerStack.addArrangedSubview(headerBar)
        outerStack.addArrangedSubview(headerDivider)
        outerStack.addArrangedSubview(bodyContainer)

        headerBar.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true
        headerDivider.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true
        bodyContainer.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true
        bodyContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    // MARK: - Tab 1: Layout (Drag-to-Order Sections + Badge Options)

    private func setupLayoutTab() {
        layoutTabView.orientation = .vertical
        layoutTabView.alignment = .leading
        layoutTabView.spacing = 14
        layoutTabView.translatesAutoresizingMaskIntoConstraints = false

        // Group 1: Sections order
        let secHeaderRow = NSStackView()
        secHeaderRow.orientation = .horizontal
        secHeaderRow.alignment = .firstBaseline
        secHeaderRow.translatesAutoresizingMaskIntoConstraints = false

        let secTitle = makeGroupTitle("Sections")
        let secHint = NSTextField(labelWithString: "Drag rows to change left-to-right order")
        secHint.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        secHint.textColor = .tertiaryLabelColor

        let resetBtn = TactileLinkButton(title: "Reset")
        resetBtn.onPress = { [weak self] in
            Preferences.shared.resetSectionOrder()
            self?.sectionListView.reload(order: Preferences.shared.sectionOrder)
            self?.refreshPreview(animated: true)
            self?.onPreferencesChanged?()
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        secHeaderRow.addArrangedSubview(secTitle)
        secHeaderRow.addArrangedSubview(secHint)
        secHeaderRow.addArrangedSubview(spacer)
        secHeaderRow.addArrangedSubview(resetBtn)

        sectionListView.onOrderChanged = { [weak self] newOrder in
            Preferences.shared.sectionOrder = newOrder
            self?.refreshPreview(animated: true)
            self?.onPreferencesChanged?()
        }
        sectionListView.onToggleChanged = { [weak self] section, enabled in
            Preferences.shared.setSectionEnabled(section, enabled: enabled)
            self?.refreshPreview(animated: true)
            self?.onPreferencesChanged?()
        }

        let secGroup = NSStackView(views: [secHeaderRow, sectionListView])
        secGroup.orientation = .vertical
        secGroup.alignment = .leading
        secGroup.spacing = 6
        secGroup.translatesAutoresizingMaskIntoConstraints = false
        secHeaderRow.widthAnchor.constraint(equalTo: secGroup.widthAnchor).isActive = true
        sectionListView.widthAnchor.constraint(equalTo: secGroup.widthAnchor).isActive = true

        // Group 2: Badge display switches in one clean macOS grouped card
        let badgeTitle = makeGroupTitle("Badge & controls")
        let badgeCard = GroupedCardView()

        statusDotSwitch.controlSize = .mini
        statusDotSwitch.target = self
        statusDotSwitch.action = #selector(statusDotChanged)

        agentNameSwitch.controlSize = .mini
        agentNameSwitch.target = self
        agentNameSwitch.action = #selector(agentNameChanged)

        switcherSwitch.controlSize = .mini
        switcherSwitch.target = self
        switcherSwitch.action = #selector(switcherChanged)

        let bRow1 = makeCompactSwitchRow("Running status dot", toggle: statusDotSwitch)
        let bRow2 = makeCompactSwitchRow("Agent name label", toggle: agentNameSwitch)
        let bRow3 = makeCompactSwitchRow("Agent switcher on Touch Bar", toggle: switcherSwitch)
        populateCard(badgeCard, rows: [bRow1, bRow2, bRow3])

        let badgeGroup = NSStackView(views: [badgeTitle, badgeCard])
        badgeGroup.orientation = .vertical
        badgeGroup.alignment = .leading
        badgeGroup.spacing = 6
        badgeGroup.translatesAutoresizingMaskIntoConstraints = false
        badgeCard.widthAnchor.constraint(equalTo: badgeGroup.widthAnchor).isActive = true

        layoutTabView.addArrangedSubview(secGroup)
        layoutTabView.addArrangedSubview(badgeGroup)
        secGroup.widthAnchor.constraint(equalTo: layoutTabView.widthAnchor).isActive = true
        badgeGroup.widthAnchor.constraint(equalTo: layoutTabView.widthAnchor).isActive = true
    }

    // MARK: - Tab 2: Agents

    private func setupAgentsTab() {
        agentsTabView.orientation = .vertical
        agentsTabView.alignment = .leading
        agentsTabView.spacing = 10
        agentsTabView.translatesAutoresizingMaskIntoConstraints = false

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = makeGroupTitle("Detected sessions")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        autoSelectBtn.onPress = { [weak self] in
            self?.onSelectAgent?(nil)
        }
        touchBarBtn.onPress = { [weak self] in
            self?.onToggleTouchBar?()
        }

        topRow.addArrangedSubview(titleLbl)
        topRow.addArrangedSubview(spacer)
        topRow.addArrangedSubview(autoSelectBtn)
        topRow.addArrangedSubview(touchBarBtn)

        agentsRowsStack.orientation = .vertical
        agentsRowsStack.alignment = .leading
        agentsRowsStack.spacing = 0
        agentsRowsStack.translatesAutoresizingMaskIntoConstraints = false
        agentsListCard.addSubview(agentsRowsStack)
        NSLayoutConstraint.activate([
            agentsRowsStack.leadingAnchor.constraint(equalTo: agentsListCard.leadingAnchor),
            agentsRowsStack.trailingAnchor.constraint(equalTo: agentsListCard.trailingAnchor),
            agentsRowsStack.topAnchor.constraint(equalTo: agentsListCard.topAnchor),
            agentsRowsStack.bottomAnchor.constraint(equalTo: agentsListCard.bottomAnchor),
        ])

        let footnote = NSTextField(labelWithString: "Select a session to pin it on the Touch Bar. Click again to return to automatic selection.")
        footnote.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        footnote.textColor = .tertiaryLabelColor

        agentsTabView.addArrangedSubview(topRow)
        agentsTabView.addArrangedSubview(agentsListCard)
        agentsTabView.addArrangedSubview(footnote)
        topRow.widthAnchor.constraint(equalTo: agentsTabView.widthAnchor).isActive = true
        agentsListCard.widthAnchor.constraint(equalTo: agentsTabView.widthAnchor).isActive = true
    }

    // MARK: - Tab 3: Appearance

    private func setupAppearanceTab() {
        appearanceTabView.orientation = .vertical
        appearanceTabView.alignment = .leading
        appearanceTabView.spacing = 14
        appearanceTabView.translatesAutoresizingMaskIntoConstraints = false

        let appearanceGroup = NSStackView()
        appearanceGroup.orientation = .vertical
        appearanceGroup.alignment = .leading
        appearanceGroup.spacing = 6
        appearanceGroup.translatesAutoresizingMaskIntoConstraints = false

        let appearanceTitle = makeGroupTitle("Appearance")
        let appearanceCard = GroupedCardView()

        themeControl.segmentStyle = .rounded
        themeControl.controlSize = .regular
        themeControl.target = self
        themeControl.action = #selector(themeChanged)

        dynamicBrandGlowSwitch.controlSize = .mini
        dynamicBrandGlowSwitch.target = self
        dynamicBrandGlowSwitch.action = #selector(dynamicBrandGlowSwitchChanged)

        liquidGlassSwitch.controlSize = .mini
        liquidGlassSwitch.target = self
        liquidGlassSwitch.action = #selector(liquidGlassSwitchChanged)

        cornerRadiusSlider.isContinuous = true
        cornerRadiusSlider.controlSize = .small
        cornerRadiusSlider.target = self
        cornerRadiusSlider.action = #selector(cornerRadiusSliderChanged)
        cornerRadiusSlider.translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusSlider.widthAnchor.constraint(equalToConstant: 124).isActive = true

        cornerRadiusValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        cornerRadiusValueLabel.textColor = .secondaryLabelColor
        cornerRadiusValueLabel.alignment = .right
        cornerRadiusValueLabel.translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusValueLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true

        let radiusControlStack = NSStackView(views: [cornerRadiusSlider, cornerRadiusValueLabel])
        radiusControlStack.orientation = .horizontal
        radiusControlStack.alignment = .centerY
        radiusControlStack.spacing = 8
        radiusControlStack.translatesAutoresizingMaskIntoConstraints = false

        let themeRow = makeControlRow("Theme", subtitle: "Follow macOS or lock light / dark", control: themeControl)
        let glowRow = makeDetailedSwitchRow("Dynamic brand glow", subtitle: "Match thinking glow colors to each agent's brand icon", toggle: dynamicBrandGlowSwitch)
        let glassRow = makeDetailedSwitchRow("Liquid Glass model box", subtitle: "Refractive frosted glass sheen and specular rim on the badge", toggle: liquidGlassSwitch)
        let radiusRow = makeControlRow("Model box corner radius", subtitle: "Customize badge corners from sharp (0 pt) to full pill (12 pt)", control: radiusControlStack)
        populateCard(appearanceCard, rows: [themeRow, glowRow, glassRow, radiusRow])
        appearanceGroup.addArrangedSubview(appearanceTitle)
        appearanceGroup.addArrangedSubview(appearanceCard)
        appearanceCard.widthAnchor.constraint(equalTo: appearanceGroup.widthAnchor).isActive = true

        appearanceTabView.addArrangedSubview(appearanceGroup)
        appearanceGroup.widthAnchor.constraint(equalTo: appearanceTabView.widthAnchor).isActive = true

        // Thinking glow live preview gallery
        let glowGroup = NSStackView()
        glowGroup.orientation = .vertical
        glowGroup.alignment = .leading
        glowGroup.spacing = 6
        glowGroup.translatesAutoresizingMaskIntoConstraints = false

        let glowHeaderRow = NSStackView()
        glowHeaderRow.orientation = .horizontal
        glowHeaderRow.alignment = .centerY
        glowHeaderRow.spacing = 6
        glowHeaderRow.translatesAutoresizingMaskIntoConstraints = false

        let glowTitle = makeGroupTitle("Thinking glow preview")

        glowModeSubtitle.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        glowModeSubtitle.textColor = .tertiaryLabelColor

        let glowSpacer = NSView()
        glowSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        glowSimulateBtn.onPress = { [weak self] in
            guard let self = self else { return }
            self.isSimulatingThinkingGlow.toggle()
            self.syncGlowPreview(windowVisible: self.isVisible)
            self.refreshPreview(animated: false)
        }

        glowHeaderRow.addArrangedSubview(glowTitle)
        glowHeaderRow.addArrangedSubview(glowModeSubtitle)
        glowHeaderRow.addArrangedSubview(glowSpacer)
        glowHeaderRow.addArrangedSubview(glowSimulateBtn)

        glowPreviewGallery.onSelectAgent = { [weak self] kind in
            guard let self = self else { return }
            self.selectedGlowPreviewAgent = kind
            self.glowPreviewGallery.setSelectedAgent(kind)
            self.refreshPreview(animated: false)
        }

        let glowFootnote = NSTextField(labelWithString: "Click any agent to preview its thinking glow on the Touch Bar above.")
        glowFootnote.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        glowFootnote.textColor = .tertiaryLabelColor

        glowGroup.addArrangedSubview(glowHeaderRow)
        glowGroup.addArrangedSubview(glowPreviewGallery)
        glowGroup.addArrangedSubview(glowFootnote)
        glowHeaderRow.widthAnchor.constraint(equalTo: glowGroup.widthAnchor).isActive = true
        glowPreviewGallery.widthAnchor.constraint(equalTo: glowGroup.widthAnchor).isActive = true

        appearanceTabView.addArrangedSubview(glowGroup)
        glowGroup.widthAnchor.constraint(equalTo: appearanceTabView.widthAnchor).isActive = true
    }

    // MARK: - Tab 4: General

    private func setupGeneralTab() {
        generalTabView.orientation = .vertical
        generalTabView.alignment = .leading
        generalTabView.spacing = 16
        generalTabView.translatesAutoresizingMaskIntoConstraints = false

        // Touch Bar Display card
        let displayGroup = NSStackView()
        displayGroup.orientation = .vertical
        displayGroup.alignment = .leading
        displayGroup.spacing = 6
        displayGroup.translatesAutoresizingMaskIntoConstraints = false

        let displayTitle = makeGroupTitle("Touch Bar behavior")
        let displayCard = GroupedCardView()

        modeControl.segmentStyle = .rounded
        modeControl.controlSize = .regular
        modeControl.target = self
        modeControl.action = #selector(displayModeChanged)

        modeCaption.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        modeCaption.textColor = .secondaryLabelColor
        modeCaption.maximumNumberOfLines = 2

        let modeBlock = NSStackView(views: [modeControl, modeCaption])
        modeBlock.orientation = .vertical
        modeBlock.alignment = .leading
        modeBlock.spacing = 6
        modeBlock.translatesAutoresizingMaskIntoConstraints = false
        modeControl.widthAnchor.constraint(equalTo: modeBlock.widthAnchor).isActive = true

        menuBarSwitch.controlSize = .mini
        menuBarSwitch.target = self
        menuBarSwitch.action = #selector(menuBarSwitchChanged)

        controlStripSwitch.controlSize = .mini
        controlStripSwitch.target = self
        controlStripSwitch.action = #selector(controlStripSwitchChanged)

        hideCloseButtonSwitch.controlSize = .mini
        hideCloseButtonSwitch.target = self
        hideCloseButtonSwitch.action = #selector(hideCloseButtonSwitchChanged)

        rexIdleSwitch.controlSize = .mini
        rexIdleSwitch.target = self
        rexIdleSwitch.action = #selector(rexIdleSwitchChanged)

        let r0 = makeDetailedSwitchRow("Show menu bar icon", subtitle: "Reopen TokuBar from Spotlight or Applications anytime", toggle: menuBarSwitch)
        let r1 = makeDetailedSwitchRow("Control Strip pill", subtitle: "Quick toggle button on the right side of the Touch Bar", toggle: controlStripSwitch)
        let r2 = makeDetailedSwitchRow("Hide Touch Bar close button", subtitle: "Remove the left × button while keeping the Control Strip", toggle: hideCloseButtonSwitch)
        let r3 = makeDetailedSwitchRow("Show in Rex when idle", subtitle: "Keep Touch Bar active even when no agent process is running", toggle: rexIdleSwitch)

        populateCard(displayCard, rows: [modeBlock, r0, r1, r2, r3])
        displayGroup.addArrangedSubview(displayTitle)
        displayGroup.addArrangedSubview(displayCard)
        displayCard.widthAnchor.constraint(equalTo: displayGroup.widthAnchor).isActive = true

        // Quit footer row inside General
        let footerRow = NSStackView()
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        let quitBtn = TactileActionButton(title: "Quit TokuBar")
        quitBtn.onPress = { [weak self] in
            self?.onQuit?()
        }
        let fSpacer = NSView()
        fSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footerRow.addArrangedSubview(fSpacer)
        footerRow.addArrangedSubview(quitBtn)

        generalTabView.addArrangedSubview(displayGroup)
        generalTabView.addArrangedSubview(footerRow)

        displayGroup.widthAnchor.constraint(equalTo: generalTabView.widthAnchor).isActive = true
        footerRow.widthAnchor.constraint(equalTo: generalTabView.widthAnchor).isActive = true
    }

    // MARK: - Tab 5: About

    private func setupAboutTab() {
        aboutTabView.orientation = .vertical
        aboutTabView.alignment = .centerX
        aboutTabView.spacing = 14
        aboutTabView.translatesAutoresizingMaskIntoConstraints = false

        // Hero block
        let heroStack = NSStackView()
        heroStack.orientation = .vertical
        heroStack.alignment = .centerX
        heroStack.spacing = 6
        heroStack.translatesAutoresizingMaskIntoConstraints = false

        aboutIconButton.setIcon(NSApp.applicationIconImage, size: 72)

        let appNameLbl = NSTextField(labelWithString: "TokuBar")
        appNameLbl.font = NSFont.systemFont(ofSize: 20, weight: .bold)
        appNameLbl.textColor = .labelColor

        let versionLbl = NSTextField(labelWithString: appVersionString)
        versionLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        versionLbl.textColor = .secondaryLabelColor

        let taglineLbl = NSTextField(labelWithString: "Token usage and quota monitor for MacBook Pro Touch Bar.")
        taglineLbl.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        taglineLbl.textColor = .secondaryLabelColor
        taglineLbl.alignment = .center

        heroStack.addArrangedSubview(aboutIconButton)
        heroStack.addArrangedSubview(appNameLbl)
        heroStack.addArrangedSubview(versionLbl)
        heroStack.addArrangedSubview(taglineLbl)
        heroStack.setCustomSpacing(10, after: aboutIconButton)
        heroStack.setCustomSpacing(2, after: appNameLbl)
        heroStack.setCustomSpacing(6, after: versionLbl)

        // Details & Builder Credits card
        let infoCard = GroupedCardView()

        let builderRow = makeKeyValueRow("Built by", value: "Ar Razy Fathan Rabbani", emphasize: true)
        let verRow = makeKeyValueRow("Version", value: shortVersionString, emphasize: false)

        aboutTouchBarValue.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        aboutTouchBarValue.textColor = .secondaryLabelColor
        aboutTouchBarValue.stringValue = DFRBridge.shared.isAvailable ? "Hardware Active" : "Preview Only"
        let tbRow = makeKeyValueViewRow("Touch Bar", valueView: aboutTouchBarValue)

        // Supported agents icons row
        let iconsStrip = NSStackView()
        iconsStrip.orientation = .horizontal
        iconsStrip.alignment = .centerY
        iconsStrip.spacing = 8
        for kind in AgentKind.allCases {
            let iv = NSImageView()
            iv.image = kind.brandIcon(pointSize: 15, forLightBackground: true)
            iv.imageScaling = .scaleProportionallyDown
            iv.toolTip = kind.displayName
            iv.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iv.widthAnchor.constraint(equalToConstant: 15),
                iv.heightAnchor.constraint(equalToConstant: 15),
            ])
            iconsStrip.addArrangedSubview(iv)
        }
        let agentsRow = makeKeyValueViewRow("Supported agents", valueView: iconsStrip)

        populateCard(infoCard, rows: [builderRow, verRow, tbRow, agentsRow])

        // Bottom actions
        let actionsRow = NSStackView()
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 8
        actionsRow.translatesAutoresizingMaskIntoConstraints = false

        updateButton.onPress = { [weak self] in
            self?.handleUpdateButtonPress()
        }

        copyDiagButton.onPress = { [weak self] in
            self?.copyDiagnostics()
        }

        let quitBtn = TactileActionButton(title: "Quit TokuBar")
        quitBtn.onPress = { [weak self] in
            self?.onQuit?()
        }

        actionsRow.addArrangedSubview(updateButton)
        actionsRow.addArrangedSubview(copyDiagButton)
        actionsRow.addArrangedSubview(quitBtn)

        // Subtle update status row
        let statusRow = NSStackView()
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 6
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        updateStatusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        updateStatusLabel.textColor = .secondaryLabelColor
        updateStatusLabel.stringValue = ""

        releaseNotesLink.isHidden = true
        releaseNotesLink.onPress = { [weak self] in
            if let url = self?.latestAvailableReleaseURL {
                NSWorkspace.shared.open(url)
            }
        }

        statusRow.addArrangedSubview(updateStatusLabel)
        statusRow.addArrangedSubview(releaseNotesLink)

        let copyrightLbl = NSTextField(labelWithString: "© 2026 Ar Razy Fathan Rabbani · Crafted for macOS")
        copyrightLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        copyrightLbl.textColor = .tertiaryLabelColor

        aboutTabView.addArrangedSubview(heroStack)
        aboutTabView.addArrangedSubview(infoCard)
        aboutTabView.addArrangedSubview(actionsRow)
        aboutTabView.addArrangedSubview(statusRow)
        aboutTabView.addArrangedSubview(copyrightLbl)
        aboutTabView.setCustomSpacing(16, after: heroStack)
        aboutTabView.setCustomSpacing(14, after: infoCard)
        aboutTabView.setCustomSpacing(6, after: actionsRow)

        infoCard.widthAnchor.constraint(equalTo: aboutTabView.widthAnchor).isActive = true
    }

    private func handleUpdateButtonPress() {
        switch AppUpdater.shared.state {
        case .available:
            AppUpdater.shared.installAvailableUpdate()
        case .checking, .downloading, .verifying, .installing:
            break
        case .idle, .upToDate, .failed:
            AppUpdater.shared.checkForUpdates(silent: false)
        }
    }

    func updateUpdateState(_ state: UpdateState) {
        switch state {
        case .idle:
            latestAvailableReleaseURL = nil
            updateButton.setEmphasized(false)
            updateButton.setMorphTitle("Check for Updates")
            updateStatusLabel.stringValue = ""
            updateStatusLabel.textColor = .secondaryLabelColor
            releaseNotesLink.isHidden = true
            tabBar.setUpdateBadge(visible: false)

        case .checking:
            updateButton.setEmphasized(false)
            updateButton.setMorphTitle("Checking…")
            updateStatusLabel.stringValue = "Checking GitHub Releases…"
            updateStatusLabel.textColor = .secondaryLabelColor
            releaseNotesLink.isHidden = true

        case .upToDate(let current):
            latestAvailableReleaseURL = nil
            updateButton.setEmphasized(false)
            updateButton.setMorphTitle("Check for Updates")
            updateStatusLabel.stringValue = "TokuBar v\(current) is up to date."
            updateStatusLabel.textColor = .secondaryLabelColor
            releaseNotesLink.isHidden = true
            tabBar.setUpdateBadge(visible: false)

        case .available(let release):
            latestAvailableReleaseURL = release.htmlURL
            updateButton.setEmphasized(true)
            updateButton.setMorphTitle("Update to \(release.tagName)")
            updateStatusLabel.stringValue = "\(release.tagName) is available."
            updateStatusLabel.textColor = .labelColor
            releaseNotesLink.isHidden = false
            tabBar.setUpdateBadge(visible: true)

        case .downloading(let release, let progress):
            let pct = Int((progress * 100).rounded())
            updateButton.setEmphasized(true)
            updateButton.setTitleImmediate("Downloading \(pct)%")
            updateStatusLabel.stringValue = "Downloading \(release.dmgFileName)…"
            updateStatusLabel.textColor = .secondaryLabelColor
            releaseNotesLink.isHidden = true

        case .verifying(let release):
            updateButton.setEmphasized(true)
            updateButton.setMorphTitle("Verifying…")
            updateStatusLabel.stringValue = "Verifying SHA-256 checksum for \(release.tagName)…"
            updateStatusLabel.textColor = .secondaryLabelColor
            releaseNotesLink.isHidden = true

        case .installing(let release):
            updateButton.setEmphasized(true)
            updateButton.setMorphTitle("Installing…")
            updateStatusLabel.stringValue = "Installing \(release.tagName) and relaunching…"
            updateStatusLabel.textColor = .secondaryLabelColor
            releaseNotesLink.isHidden = true

        case .failed(let message):
            updateButton.setEmphasized(false)
            updateButton.setMorphTitle("Check for Updates")
            updateStatusLabel.stringValue = message
            updateStatusLabel.textColor = .systemOrange
            releaseNotesLink.isHidden = (latestAvailableReleaseURL == nil)
        }
    }

    private func copyDiagnostics() {
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let lines = [
            "TokuBar \(shortVersionString)",
            "Builder: Ar Razy Fathan Rabbani",
            "macOS: \(osVer)",
            "DFR Touch Bar Bridge: \(DFRBridge.shared.isAvailable)",
            "Focused App: \(lastPresence.frontmostAppName ?? lastPresence.frontmostBundleID ?? "none")",
            "Active Agents: \(lastSnapshots.filter(\.isRunning).map(\.agent.displayName).joined(separator: ", "))",
            "Section Order: \(Preferences.shared.sectionOrder.map(\.shortTag).joined(separator: " → "))",
        ]
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)

        copyResetWorkItem?.cancel()
        copyDiagButton.setMorphTitle("Copied ✓")
        let work = DispatchWorkItem { [weak self] in
            self?.copyDiagButton.setMorphTitle("Copy Diagnostics")
        }
        copyResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    // MARK: - Helpers

    private func populateCard(_ card: GroupedCardView, rows: [NSView]) {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        for (index, row) in rows.enumerated() {
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 12),
                row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -12),
                row.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 9),
                row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -9),
            ])
            stack.addArrangedSubview(wrapper)
            wrapper.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

            if index < rows.count - 1 {
                let sepWrap = NSView()
                sepWrap.translatesAutoresizingMaskIntoConstraints = false
                let sep = makeHairline()
                sepWrap.addSubview(sep)
                NSLayoutConstraint.activate([
                    sep.leadingAnchor.constraint(equalTo: sepWrap.leadingAnchor, constant: 12),
                    sep.trailingAnchor.constraint(equalTo: sepWrap.trailingAnchor, constant: -12),
                    sep.topAnchor.constraint(equalTo: sepWrap.topAnchor),
                    sep.bottomAnchor.constraint(equalTo: sepWrap.bottomAnchor),
                    sep.heightAnchor.constraint(equalToConstant: 0.5),
                ])
                stack.addArrangedSubview(sepWrap)
                sepWrap.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
    }

    private func makeCompactSwitchRow(_ title: String, toggle: NSSwitch) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        label.textColor = .labelColor

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [label, spacer, toggle])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func makeDetailedSwitchRow(_ title: String, subtitle: String, toggle: NSSwitch) -> NSStackView {
        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        titleLbl.textColor = .labelColor

        let subLbl = NSTextField(labelWithString: subtitle)
        subLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        subLbl.textColor = .secondaryLabelColor

        let textCol = NSStackView(views: [titleLbl, subLbl])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1.5

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [textCol, spacer, toggle])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func makeControlRow(_ title: String, subtitle: String, control: NSView) -> NSStackView {
        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        titleLbl.textColor = .labelColor

        let subLbl = NSTextField(labelWithString: subtitle)
        subLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        subLbl.textColor = .secondaryLabelColor

        let textCol = NSStackView(views: [titleLbl, subLbl])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1.5

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [textCol, spacer, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func makeKeyValueRow(_ key: String, value: String, emphasize: Bool) -> NSStackView {
        let valLbl = NSTextField(labelWithString: value)
        valLbl.font = NSFont.systemFont(ofSize: 12.5, weight: emphasize ? .semibold : .regular)
        valLbl.textColor = emphasize ? .labelColor : .secondaryLabelColor
        return makeKeyValueViewRow(key, valueView: valLbl)
    }

    private func makeKeyValueViewRow(_ key: String, valueView: NSView) -> NSStackView {
        let keyLbl = NSTextField(labelWithString: key)
        keyLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        keyLbl.textColor = .secondaryLabelColor

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [keyLbl, spacer, valueView])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func makeGroupTitle(_ text: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        lbl.textColor = .labelColor
        return lbl
    }

    private func makeSeparator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    private func makeHairline() -> NSView {
        let v = HairlineView()
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }

    // MARK: - Presentation (Fixed Size, Origin-Aware Entrance)

    func showAnchored(to button: NSStatusBarButton, initialTab: Tab = .agents) {
        applyTheme()
        switchTab(initialTab, animated: false)
        setContentSize(windowSize)
        guard let buttonWindow = button.window else { return }

        let buttonRectInScreen = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = buttonRectInScreen.midX - (frame.width / 2.0)
        x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - frame.width - 8))
        let y = max(screenFrame.minY + 8, buttonRectInScreen.minY - frame.height - 6)

        setFrameOrigin(NSPoint(x: round(x), y: round(y)))
        if isMiniaturized { deminiaturize(nil) }
        animateEntrance(fromTopEdge: true)
        syncGlowPreview(windowVisible: true)
        refreshPreview(animated: false)
    }

    func showCentered(initialTab: Tab = .layout, stealFocus: Bool = true) {
        applyTheme()
        switchTab(initialTab, animated: false)
        setContentSize(windowSize)

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = screenFrame.midX - (frame.width / 2.0)
        let y = screenFrame.midY - (frame.height / 2.0) + 16
        setFrameOrigin(NSPoint(x: round(x), y: round(y)))
        if stealFocus {
            NSApp.activate(ignoringOtherApps: true)
        }
        if isMiniaturized { deminiaturize(nil) }
        animateEntrance(fromTopEdge: false, stealFocus: stealFocus)
        syncGlowPreview(windowVisible: true)
        refreshPreview(animated: false)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        syncGlowPreview(windowVisible: false)
    }

    override func close() {
        super.close()
        syncGlowPreview(windowVisible: false)
    }

    /// Subtle origin-aware entrance (`160ms` strong ease-out). Never starts at scale(0).
    private func animateEntrance(fromTopEdge: Bool, stealFocus: Bool = true) {
        let presentWindow = {
            if stealFocus {
                self.makeKeyAndOrderFront(nil)
            } else {
                self.orderFrontRegardless()
            }
        }

        if Motion.reduceMotion || isVisible {
            alphaValue = 1.0
            presentWindow()
            return
        }

        let targetFrame = frame
        let startY = fromTopEdge ? (targetFrame.origin.y + 6) : (targetFrame.origin.y - 6)
        setFrameOrigin(NSPoint(x: targetFrame.origin.x, y: startY))
        alphaValue = 0.0
        presentWindow()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = Motion.easeOut
            self.animator().alphaValue = 1.0
            self.animator().setFrameOrigin(targetFrame.origin)
        }
    }

    // MARK: - State Sync

    func update(
        snapshots: [AgentSessionSnapshot],
        primary: AgentSessionSnapshot?,
        presence: RuntimeAgentPresence,
        isTouchBarShown: Bool
    ) {
        lastSnapshots = snapshots
        lastPrimary = primary
        lastPresence = presence
        lastTouchBarShown = isTouchBarShown

        let isAuto = Preferences.shared.pinnedAgent == nil
        autoSelectBtn.setActive(isAuto)

        touchBarBtn.title = isTouchBarShown ? "Touch Bar On" : "Touch Bar Off"
        touchBarBtn.setActive(isTouchBarShown)

        aboutTouchBarValue.stringValue = DFRBridge.shared.isAvailable
            ? (isTouchBarShown ? "Active & Showing" : "Hardware Ready")
            : "Preview Only"

        refreshPreview(animated: false)
        sectionListView.reload(order: Preferences.shared.sectionOrder)
        rebuildAgentRows(snapshots: snapshots, primary: primary)
        syncSettingsControls()
    }

    private func refreshPreview(animated: Bool) {
        let runningCount = lastSnapshots.filter(\.isRunning).count
        let effectiveSnapshot: AgentSessionSnapshot?
        if activeTab == .appearance {
            let base: AgentSessionSnapshot
            if let chosen = selectedGlowPreviewAgent,
               let match = lastSnapshots.first(where: { $0.agent == chosen }) {
                base = match
            } else if let chosen = selectedGlowPreviewAgent {
                base = makePreviewSnapshot(for: chosen)
            } else if let primary = lastPrimary {
                base = primary
            } else {
                base = makePreviewSnapshot(for: .antigravity)
            }
            effectiveSnapshot = AgentSessionSnapshot(
                agent: base.agent,
                sessionId: base.sessionId,
                title: base.title,
                model: base.model,
                effort: base.effort,
                cwd: base.cwd,
                usage: base.usage,
                isRunning: isSimulatingThinkingGlow ? true : base.isRunning,
                isThinking: isSimulatingThinkingGlow,
                isInRex: base.isInRex,
                lastUpdated: base.lastUpdated,
                sourcePath: base.sourcePath
            )
        } else {
            effectiveSnapshot = lastPrimary
        }
        previewView.update(snapshot: effectiveSnapshot, activeCount: max(runningCount, activeTab == .appearance ? 1 : 0), animated: animated)
    }

    private func makePreviewSnapshot(for agent: AgentKind) -> AgentSessionSnapshot {
        let sampleModel: String
        switch agent {
        case .antigravity: sampleModel = "Gemini Neon"
        case .claude: sampleModel = "Claude Sonnet 4"
        case .codex: sampleModel = "GPT-6.3 Astra"
        case .opencode: sampleModel = "DeepSeek V4.1"
        case .commandcode: sampleModel = "Claude Sonnet 4"
        }
        return AgentSessionSnapshot(
            agent: agent,
            sessionId: "preview-\(agent.rawValue)",
            title: agent.displayName,
            model: sampleModel,
            effort: "High",
            cwd: nil,
            usage: TokenUsage(
                inputTokens: 48_200,
                outputTokens: 6_400,
                cacheReadTokens: 120_000,
                cacheWriteTokens: 0,
                reasoningTokens: 0,
                lastContextTokens: 64_000,
                contextWindow: 200_000,
                costUsd: 0.14,
                rateLimitPrimaryPercent: 72,
                rateLimitSecondaryPercent: 84
            ),
            isRunning: true,
            isThinking: isSimulatingThinkingGlow,
            isInRex: false,
            lastUpdated: Date(),
            sourcePath: ""
        )
    }

    private func syncGlowPreview(windowVisible: Bool) {
        let prefs = Preferences.shared
        let dynamic = prefs.dynamicBrandGlow
        let liquidGlass = prefs.liquidGlassBadge
        let radius = CGFloat(prefs.badgeCornerRadius)

        var modeParts: [String] = [dynamic ? "Brand colors" : "Classic cobalt-cyan"]
        if liquidGlass { modeParts.append("Liquid Glass") }
        glowModeSubtitle.stringValue = modeParts.joined(separator: " · ")

        glowSimulateBtn.title = isSimulatingThinkingGlow ? "Thinking" : "Idle"
        glowSimulateBtn.setActive(isSimulatingThinkingGlow)

        let activeSelected = selectedGlowPreviewAgent ?? lastPrimary?.agent
        glowPreviewGallery.setSelectedAgent(activeSelected)

        let shouldAnimate = windowVisible && (activeTab == .appearance) && isSimulatingThinkingGlow
        glowPreviewGallery.update(
            dynamicBrandGlow: dynamic,
            thinking: shouldAnimate,
            liquidGlass: liquidGlass,
            cornerRadius: radius
        )
    }

    private func formatCornerRadius(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.05 {
            return "\(Int(value.rounded())) pt"
        }
        return String(format: "%.1f pt", value)
    }

    private func rebuildAgentRows(snapshots: [AgentSessionSnapshot], primary: AgentSessionSnapshot?) {
        for view in agentsRowsStack.arrangedSubviews {
            agentsRowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if snapshots.isEmpty {
            let emptyWrap = NSView()
            emptyWrap.translatesAutoresizingMaskIntoConstraints = false
            let empty = NSTextField(labelWithString: "No agent sessions detected yet.")
            empty.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            empty.textColor = .secondaryLabelColor
            empty.translatesAutoresizingMaskIntoConstraints = false
            emptyWrap.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.leadingAnchor.constraint(equalTo: emptyWrap.leadingAnchor, constant: 12),
                empty.topAnchor.constraint(equalTo: emptyWrap.topAnchor, constant: 12),
                empty.bottomAnchor.constraint(equalTo: emptyWrap.bottomAnchor, constant: -12),
            ])
            agentsRowsStack.addArrangedSubview(emptyWrap)
            emptyWrap.widthAnchor.constraint(equalTo: agentsRowsStack.widthAnchor).isActive = true
            return
        }

        let pinnedAgent = Preferences.shared.pinnedAgent

        for (index, snap) in snapshots.enumerated() {
            let isSelected = (primary?.agent == snap.agent)
            let isPinned = (pinnedAgent == snap.agent)
            let row = AgentListRowView(
                snapshot: snap,
                isSelected: isSelected,
                isPinned: isPinned,
                showSeparator: index < snapshots.count - 1
            )
            row.onClick = { [weak self] in
                if Preferences.shared.pinnedAgent == snap.agent {
                    self?.onSelectAgent?(nil)
                } else {
                    self?.onSelectAgent?(snap.agent)
                }
            }
            agentsRowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: agentsRowsStack.widthAnchor).isActive = true
        }
    }

    private func syncSettingsControls() {
        let prefs = Preferences.shared

        switch prefs.themeMode {
        case .system: themeControl.selectedSegment = 0
        case .light: themeControl.selectedSegment = 1
        case .dark: themeControl.selectedSegment = 2
        }

        switch prefs.displayMode {
        case .auto:
            modeControl.selectedSegment = 0
            modeCaption.stringValue = "Automatically activates for Antigravity, Codex, Claude, OpenCode, CommandCode, and Rex."
        case .always:
            modeControl.selectedSegment = 1
            modeCaption.stringValue = "Keeps TokuBar visible on your Touch Bar across all apps."
        case .trayOnly:
            modeControl.selectedSegment = 2
            modeCaption.stringValue = "Shows only the compact Control Strip pill until tapped."
        }

        statusDotSwitch.state = prefs.showStatusDot ? .on : .off
        agentNameSwitch.state = prefs.showAgentName ? .on : .off
        switcherSwitch.state = prefs.showAgentSwitcher ? .on : .off

        menuBarSwitch.state = prefs.showMenuBarIcon ? .on : .off
        controlStripSwitch.state = prefs.showControlStripPill ? .on : .off
        hideCloseButtonSwitch.state = prefs.hideTouchBarCloseButton ? .on : .off
        dynamicBrandGlowSwitch.state = prefs.dynamicBrandGlow ? .on : .off
        liquidGlassSwitch.state = prefs.liquidGlassBadge ? .on : .off
        cornerRadiusSlider.doubleValue = prefs.badgeCornerRadius
        cornerRadiusValueLabel.stringValue = formatCornerRadius(prefs.badgeCornerRadius)
        rexIdleSwitch.state = prefs.showInRexWhenIdle ? .on : .off
        syncGlowPreview(windowVisible: isVisible)
    }

    // MARK: - Actions

    private func switchTab(_ tab: Tab, animated: Bool) {
        activeTab = tab
        tabBar.select(tab: tab)

        let showPreview = (tab == .layout || tab == .agents || tab == .appearance)
        previewWrapper.isHidden = !showPreview
        layoutTabView.isHidden = (tab != .layout)
        agentsTabView.isHidden = (tab != .agents)
        appearanceTabView.isHidden = (tab != .appearance)
        generalTabView.isHidden = (tab != .general)
        aboutTabView.isHidden = (tab != .about)

        syncGlowPreview(windowVisible: isVisible)
        refreshPreview(animated: false)

        if animated && isVisible && !Motion.reduceMotion {
            let activeView: NSView = {
                switch tab {
                case .layout: return layoutTabView
                case .agents: return agentsTabView
                case .appearance: return appearanceTabView
                case .general: return generalTabView
                case .about: return aboutTabView
                }
            }()
            activeView.alphaValue = 0.0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                ctx.timingFunction = Motion.easeOut
                activeView.animator().alphaValue = 1.0
            }
        }
    }

    @objc private func statusDotChanged() {
        Preferences.shared.showStatusDot = (statusDotSwitch.state == .on)
        refreshPreview(animated: true)
        onPreferencesChanged?()
    }

    @objc private func agentNameChanged() {
        Preferences.shared.showAgentName = (agentNameSwitch.state == .on)
        refreshPreview(animated: true)
        onPreferencesChanged?()
    }

    @objc private func switcherChanged() {
        Preferences.shared.showAgentSwitcher = (switcherSwitch.state == .on)
        onPreferencesChanged?()
    }

    @objc private func themeChanged() {
        switch themeControl.selectedSegment {
        case 0: Preferences.shared.themeMode = .system
        case 1: Preferences.shared.themeMode = .light
        case 2: Preferences.shared.themeMode = .dark
        default: break
        }
        applyTheme()
        rebuildAgentRows(snapshots: lastSnapshots, primary: lastPrimary)
        refreshPreview(animated: false)
    }

    @objc private func displayModeChanged() {
        switch modeControl.selectedSegment {
        case 0: Preferences.shared.displayMode = .auto
        case 1: Preferences.shared.displayMode = .always
        case 2: Preferences.shared.displayMode = .trayOnly
        default: break
        }
        syncSettingsControls()
        onPreferencesChanged?()
    }

    @objc private func menuBarSwitchChanged() {
        Preferences.shared.showMenuBarIcon = (menuBarSwitch.state == .on)
        onPreferencesChanged?()
    }

    @objc private func controlStripSwitchChanged() {
        Preferences.shared.showControlStripPill = (controlStripSwitch.state == .on)
        refreshPreview(animated: false)
        onPreferencesChanged?()
    }

    @objc private func hideCloseButtonSwitchChanged() {
        Preferences.shared.hideTouchBarCloseButton = (hideCloseButtonSwitch.state == .on)
        onPreferencesChanged?()
    }

    @objc private func dynamicBrandGlowSwitchChanged() {
        Preferences.shared.dynamicBrandGlow = (dynamicBrandGlowSwitch.state == .on)
        syncGlowPreview(windowVisible: isVisible)
        refreshPreview(animated: false)
        onPreferencesChanged?()
    }

    @objc private func liquidGlassSwitchChanged() {
        Preferences.shared.liquidGlassBadge = (liquidGlassSwitch.state == .on)
        syncGlowPreview(windowVisible: isVisible)
        refreshPreview(animated: false)
        onPreferencesChanged?()
    }

    @objc private func cornerRadiusSliderChanged() {
        let snapped = (cornerRadiusSlider.doubleValue * 2.0).rounded() / 2.0
        Preferences.shared.badgeCornerRadius = snapped
        cornerRadiusValueLabel.stringValue = formatCornerRadius(snapped)
        syncGlowPreview(windowVisible: isVisible)
        refreshPreview(animated: false)
        onPreferencesChanged?()
    }

    @objc private func rexIdleSwitchChanged() {
        Preferences.shared.showInRexWhenIdle = (rexIdleSwitch.state == .on)
        onPreferencesChanged?()
    }
}

// MARK: - Unified Preferences Tab Bar (Animated Sliding Pill)

private final class SettingsTabBarView: NSView {
    var onSelect: ((MenuPopoverPanel.Tab) -> Void)?

    private let stack = NSStackView()
    private let indicatorLayer = CALayer()
    private var buttons: [MenuPopoverPanel.Tab: TabPillButton] = [:]
    private var currentTab: MenuPopoverPanel.Tab = .layout

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        indicatorLayer.cornerRadius = 7
        indicatorLayer.cornerCurve = .continuous
        layer?.addSublayer(indicatorLayer)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        for tab in MenuPopoverPanel.Tab.allCases {
            let btn = TabPillButton(title: tab.title, symbol: tab.symbol)
            btn.onPress = { [weak self] in
                self?.onSelect?(tab)
            }
            buttons[tab] = btn
            stack.addArrangedSubview(btn)
        }
        updateIndicatorColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func layout() {
        super.layout()
        moveIndicator(to: currentTab, animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateIndicatorColors()
    }

    private func updateIndicatorColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            indicatorLayer.backgroundColor = (isDark ? NSColor(white: 1.0, alpha: 0.11) : NSColor(white: 0.0, alpha: 0.07)).cgColor
        }
    }

    func select(tab: MenuPopoverPanel.Tab) {
        let shouldAnimate = (tab != currentTab) && bounds.width > 0
        currentTab = tab
        for (t, btn) in buttons {
            btn.setSelected(t == tab)
        }
        moveIndicator(to: tab, animated: shouldAnimate)
    }

    func setUpdateBadge(visible: Bool) {
        buttons[.about]?.setBadgeDot(visible: visible)
    }

    private func moveIndicator(to tab: MenuPopoverPanel.Tab, animated: Bool) {
        guard let btn = buttons[tab], btn.frame.width > 0 else { return }
        let target = btn.frame
        if animated && !Motion.reduceMotion {
            CATransaction.begin()
            CATransaction.setAnimationDuration(Motion.reorderDuration)
            CATransaction.setAnimationTimingFunction(Motion.easeInOut)
            indicatorLayer.frame = target
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicatorLayer.frame = target
            CATransaction.commit()
        }
    }
}

private final class TabPillButton: NSView {
    var onPress: (() -> Void)?
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let badgeDot = NSView()
    private var isSelected = false
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    init(title: String, symbol: String) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false

        badgeDot.wantsLayer = true
        badgeDot.layer?.cornerRadius = 2.5
        badgeDot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        badgeDot.isHidden = true
        badgeDot.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, label, badgeDot])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            badgeDot.widthAnchor.constraint(equalToConstant: 5),
            badgeDot.heightAnchor.constraint(equalToConstant: 5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
        refreshColors()
    }

    func setBadgeDot(visible: Bool) {
        badgeDot.isHidden = !visible
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        label.font = NSFont.systemFont(ofSize: 11.5, weight: selected ? .semibold : .medium)
        refreshColors()
    }

    private func refreshColors() {
        let color: NSColor = isSelected ? .labelColor : (isHovered ? .labelColor : .secondaryLabelColor)
        label.textColor = color
        iconView.contentTintColor = isSelected ? .controlAccentColor : color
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
        refreshColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshColors()
    }

    override func mouseDown(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: true, scale: 0.96)
    }

    override func mouseUp(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: false)
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onPress?()
        }
    }
}

// MARK: - Grouped Inset Card & Agent Row

private final class GroupedCardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = (isDark ? NSColor(white: 1.0, alpha: 0.10) : NSColor(white: 0.0, alpha: 0.09)).cgColor
        }
    }
}

private final class HairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateColor()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = (isDark ? NSColor(white: 1.0, alpha: 0.08) : NSColor(white: 0.0, alpha: 0.075)).cgColor
        }
    }
}

private final class AgentListRowView: NSView {
    var onClick: (() -> Void)?
    private let isSelected: Bool
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    init(snapshot: AgentSessionSnapshot, isSelected: Bool, isPinned: Bool, showSeparator: Bool) {
        self.isSelected = isSelected
        super.init(frame: .zero)

        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])

        // Top line: brand icon + name + subtle active indicator + model + check
        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 7
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        iconView.image = snapshot.agent.brandIcon(pointSize: 16, forLightBackground: true)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
        ])

        let nameLabel = NSTextField(labelWithString: snapshot.agent.displayName)
        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        nameLabel.textColor = .labelColor

        topRow.addArrangedSubview(iconView)
        topRow.addArrangedSubview(nameLabel)

        if snapshot.isRunning {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 6),
                dot.heightAnchor.constraint(equalToConstant: 6),
            ])
            topRow.addArrangedSubview(dot)
        }

        if snapshot.isInRex || isPinned {
            let tagText = [snapshot.isInRex ? "Rex" : nil, isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: " · ")
            let tagLbl = NSTextField(labelWithString: tagText)
            tagLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            tagLbl.textColor = isPinned ? .controlAccentColor : .secondaryLabelColor
            topRow.addArrangedSubview(tagLbl)
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        topRow.addArrangedSubview(spacer)

        let modelLabel = NSTextField(labelWithString: snapshot.formattedModel)
        modelLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        modelLabel.textColor = .secondaryLabelColor
        modelLabel.lineBreakMode = .byTruncatingTail
        modelLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topRow.addArrangedSubview(modelLabel)

        if isSelected {
            let check = NSImageView()
            check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Active")
            check.contentTintColor = .controlAccentColor
            check.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            topRow.addArrangedSubview(check)
        }

        stack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Metrics row (clean tabular bars + token summary)
        let metricsRow = NSStackView()
        metricsRow.orientation = .horizontal
        metricsRow.alignment = .centerY
        metricsRow.spacing = 12
        metricsRow.translatesAutoresizingMaskIntoConstraints = false

        var hasBars = false
        if let p = snapshot.usage.rateLimitPrimaryPercent {
            metricsRow.addArrangedSubview(makeMiniGauge("5H", percent: p, isRemaining: true))
            hasBars = true
        }
        if let w = snapshot.usage.rateLimitSecondaryPercent {
            metricsRow.addArrangedSubview(makeMiniGauge("7D", percent: w, isRemaining: true))
            hasBars = true
        }
        if let ctx = snapshot.usage.contextPercent {
            metricsRow.addArrangedSubview(makeMiniGauge("CTX", percent: ctx * 100.0, isRemaining: false))
            hasBars = true
        }
        if let cost = TokenUsage.formatCost(snapshot.usage.costUsd) {
            let costLbl = NSTextField(labelWithString: cost)
            costLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            costLbl.textColor = .secondaryLabelColor
            metricsRow.addArrangedSubview(costLbl)
            hasBars = true
        }
        if hasBars {
            stack.addArrangedSubview(metricsRow)
        }

        var parts = [
            "In \(TokenUsage.formatCount(snapshot.usage.inputTokens))",
            "Out \(TokenUsage.formatCount(snapshot.usage.outputTokens))",
        ]
        if snapshot.usage.cacheReadTokens > 0 {
            parts.append("Cache \(TokenUsage.formatCount(snapshot.usage.cacheReadTokens))")
        }
        parts.append("Total \(TokenUsage.formatCount(snapshot.usage.totalTokens))")

        let tokLbl = NSTextField(labelWithString: parts.joined(separator: "  ·  "))
        tokLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        tokLbl.textColor = .tertiaryLabelColor
        tokLbl.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(tokLbl)

        if showSeparator {
            let sep = HairlineView()
            sep.translatesAutoresizingMaskIntoConstraints = false
            addSubview(sep)
            NSLayoutConstraint.activate([
                sep.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 35),
                sep.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                sep.bottomAnchor.constraint(equalTo: bottomAnchor),
                sep.heightAnchor.constraint(equalToConstant: 0.5),
            ])
        }

        updateBackground()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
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
        updateBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateBackground()
    }

    override func mouseDown(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: true, scale: 0.985)
    }

    override func mouseUp(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: false)
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick?()
        }
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isSelected {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.14 : 0.08).cgColor
            } else if isHovered {
                layer?.backgroundColor = (isDark ? NSColor(white: 1.0, alpha: 0.045) : NSColor(white: 0.0, alpha: 0.03)).cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    private func makeMiniGauge(_ label: String, percent: Double, isRemaining: Bool) -> NSView {
        let clamped = max(0.0, min(100.0, percent))
        let fillColor: NSColor
        if isRemaining {
            if clamped <= 10 { fillColor = .systemRed }
            else if clamped <= 25 { fillColor = .systemOrange }
            else { fillColor = .systemGreen }
        } else {
            if clamped >= 85 { fillColor = .systemRed }
            else if clamped >= 65 { fillColor = .systemOrange }
            else { fillColor = .controlAccentColor }
        }

        let keyLbl = NSTextField(labelWithString: label)
        keyLbl.font = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .semibold)
        keyLbl.textColor = .tertiaryLabelColor

        let track = NSView()
        track.wantsLayer = true
        track.layer?.cornerRadius = 2.5
        let isDarkTrack = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        track.layer?.backgroundColor = (isDarkTrack ? NSColor(white: 1.0, alpha: 0.12) : NSColor(white: 0.0, alpha: 0.08)).cgColor
        track.translatesAutoresizingMaskIntoConstraints = false

        let fill = NSView()
        fill.wantsLayer = true
        fill.layer?.cornerRadius = 2.5
        fill.layer?.backgroundColor = fillColor.cgColor
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)

        let fillW = clamped == 0 ? 0.0 : max(2.0, 42.0 * clamped / 100.0)
        NSLayoutConstraint.activate([
            track.widthAnchor.constraint(equalToConstant: 42),
            track.heightAnchor.constraint(equalToConstant: 4.5),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalToConstant: CGFloat(fillW)),
        ])

        let valLbl = NSTextField(labelWithString: "\(Int(clamped.rounded()))%")
        valLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        valLbl.textColor = .secondaryLabelColor

        let row = NSStackView(views: [keyLbl, track, valLbl])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        return row
    }
}

// MARK: - Tactile Interactive Controls (scale(0.97) on press)

private final class TactilePillButton: NSView {
    var onPress: (() -> Void)?
    var title: String {
        didSet { label.stringValue = title }
    }
    private let label = NSTextField(labelWithString: "")
    private var isActive = false
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        refreshColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func setActive(_ active: Bool) {
        isActive = active
        refreshColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isActive {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.22 : 0.14).cgColor
                layer?.borderWidth = 0.75
                layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.50).cgColor
                label.textColor = isDark ? .white : .controlAccentColor
            } else {
                layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
                layer?.borderWidth = 0.75
                layer?.borderColor = NSColor.separatorColor.cgColor
                label.textColor = isHovered ? .labelColor : .secondaryLabelColor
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

    override func mouseEntered(with event: NSEvent) { isHovered = true; refreshColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; refreshColors() }
    override func mouseDown(with event: NSEvent) { Motion.animatePress(on: layer, pressed: true, scale: 0.96) }
    override func mouseUp(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
}

private final class TactileActionButton: NSView {
    var onPress: (() -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var isEmphasized = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        refreshColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func setEmphasized(_ emphasized: Bool) {
        isEmphasized = emphasized
        refreshColors()
    }

    func setTitleImmediate(_ newTitle: String) {
        label.stringValue = newTitle
    }

    func setMorphTitle(_ newTitle: String) {
        if label.stringValue == newTitle { return }
        if Motion.reduceMotion {
            label.stringValue = newTitle
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            ctx.timingFunction = Motion.easeOut
            self.label.animator().alphaValue = 0.25
        }, completionHandler: {
            self.label.stringValue = newTitle
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = Motion.easeOut
                self.label.animator().alphaValue = 1.0
            }
        })
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isEmphasized {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isHovered ? 0.92 : 1.0).cgColor
                layer?.borderWidth = 0
                label.textColor = .white
            } else {
                layer?.backgroundColor = isHovered
                    ? (isDark ? NSColor(white: 1.0, alpha: 0.12) : NSColor(white: 0.0, alpha: 0.06)).cgColor
                    : NSColor.controlBackgroundColor.cgColor
                layer?.borderWidth = 0.75
                layer?.borderColor = NSColor.separatorColor.cgColor
                label.textColor = .labelColor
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

    override func mouseEntered(with event: NSEvent) { isHovered = true; refreshColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; refreshColors() }
    override func mouseDown(with event: NSEvent) { Motion.animatePress(on: layer, pressed: true, scale: 0.97) }
    override func mouseUp(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
}

private final class TactileLinkButton: NSView {
    var onPress: (() -> Void)?
    private let label = NSTextField(labelWithString: "")

    override var mouseDownCanMoveWindow: Bool { false }

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .controlAccentColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }
    override func mouseDown(with event: NSEvent) { Motion.animatePress(on: layer, pressed: true, scale: 0.96) }
    override func mouseUp(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
}

private final class TactileGlyphButton: NSView {
    var onPress: (() -> Void)?
    private let iconView = NSImageView()
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    init(symbol: String, tooltip: String) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 6
        self.toolTip = tooltip

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        iconView.contentTintColor = .labelColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        iconView.contentTintColor = .secondaryLabelColor
    }

    override func mouseDown(with event: NSEvent) { Motion.animatePress(on: layer, pressed: true, scale: 0.94) }
    override func mouseUp(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
}

private final class TactileIconButton: NSView {
    private let imageView = NSImageView()

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setIcon(_ image: NSImage?, size: CGFloat) {
        imageView.image = image
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
        ])
    }

    override func mouseDown(with event: NSEvent) { Motion.animatePress(on: layer, pressed: true, scale: 0.94) }
    override func mouseUp(with event: NSEvent) { Motion.animatePress(on: layer, pressed: false) }
}

// MARK: - Appearance Thinking Glow Preview Gallery

private final class ThinkingGlowGalleryView: NSView {
    var onSelectAgent: ((AgentKind) -> Void)?

    private let sheenLayer = CAGradientLayer()
    private var pills: [AgentKind: ThinkingGlowSamplePill] = [:]

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(calibratedRed: 0.032, green: 0.032, blue: 0.040, alpha: 1.0).cgColor
        layer?.borderWidth = 1.0

        sheenLayer.colors = [
            NSColor(white: 1.0, alpha: 0.055).cgColor,
            NSColor(white: 1.0, alpha: 0.012).cgColor,
            NSColor(white: 1.0, alpha: 0.0).cgColor,
        ]
        sheenLayer.locations = [0.0, 0.38, 1.0]
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer?.addSublayer(sheenLayer)

        let topAgents: [AgentKind] = [.antigravity, .claude, .codex]
        let bottomAgents: [AgentKind] = [.opencode, .commandcode]

        let row1 = makeRow(for: topAgents)
        let row2 = makeRow(for: bottomAgents)

        let container = NSStackView(views: [row1, row2])
        container.orientation = .vertical
        container.alignment = .centerX
        container.spacing = 16
        container.translatesAutoresizingMaskIntoConstraints = false
        addSubview(container)

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            container.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            container.centerXAnchor.constraint(equalTo: centerXAnchor),
            container.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            container.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
        ])

        updateBorderColor()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func makeRow(for agents: [AgentKind]) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        row.translatesAutoresizingMaskIntoConstraints = false
        for agent in agents {
            let pill = ThinkingGlowSamplePill(agent: agent)
            pill.onPress = { [weak self] in
                self?.onSelectAgent?(agent)
            }
            pills[agent] = pill
            row.addArrangedSubview(pill)
        }
        return row
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheenLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorderColor()
    }

    private func updateBorderColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.borderColor = (isDark
                ? NSColor(white: 1.0, alpha: 0.09)
                : NSColor(white: 0.0, alpha: 0.16)).cgColor
        }
    }

    func update(dynamicBrandGlow: Bool, thinking: Bool, liquidGlass: Bool, cornerRadius: CGFloat) {
        for (agent, pill) in pills {
            pill.setLiquidGlass(liquidGlass)
            pill.setCornerRadius(cornerRadius)
            pill.setStyle(dynamicBrandGlow ? .brand(agent) : .classic)
            pill.setThinking(thinking)
        }
    }

    func setSelectedAgent(_ selected: AgentKind?) {
        for (agent, pill) in pills {
            pill.setSelected(agent == selected)
        }
    }
}

private final class ThinkingGlowSamplePill: NSView {
    var onPress: (() -> Void)?

    private let badgeView = ThinkingGlowBadgeView(frame: .zero)
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let selectedDot = NSView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isSelected = false

    override var mouseDownCanMoveWindow: Bool { false }

    init(agent: AgentKind) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        translatesAutoresizingMaskIntoConstraints = false

        badgeView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badgeView)

        iconView.image = agent.brandIcon(pointSize: 13, forLightBackground: false)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = agent.displayName
        label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false

        selectedDot.wantsLayer = true
        selectedDot.layer?.cornerRadius = 2.5
        selectedDot.layer?.backgroundColor = NSColor(calibratedRed: 0.25, green: 0.88, blue: 0.50, alpha: 1.0).cgColor
        selectedDot.isHidden = true
        selectedDot.translatesAutoresizingMaskIntoConstraints = false

        let contentStack = NSStackView(views: [selectedDot, iconView, label])
        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 5
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        badgeView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            selectedDot.widthAnchor.constraint(equalToConstant: 5),
            selectedDot.heightAnchor.constraint(equalToConstant: 5),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),
            contentStack.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 10),
            contentStack.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -10),
            contentStack.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),
            badgeView.heightAnchor.constraint(equalToConstant: 24),
            badgeView.leadingAnchor.constraint(equalTo: leadingAnchor),
            badgeView.trailingAnchor.constraint(equalTo: trailingAnchor),
            badgeView.topAnchor.constraint(equalTo: topAnchor),
            badgeView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setStyle(_ style: ThinkingGlowStyle) {
        badgeView.setStyle(style)
    }

    func setThinking(_ active: Bool) {
        badgeView.setThinking(active)
    }

    func setLiquidGlass(_ enabled: Bool) {
        badgeView.setLiquidGlass(enabled)
    }

    func setCornerRadius(_ radius: CGFloat) {
        badgeView.setCornerRadius(radius)
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        selectedDot.isHidden = !selected
        refreshVisualState()
    }

    private func refreshVisualState() {
        label.textColor = (isSelected || isHovered) ? .white : NSColor(white: 0.90, alpha: 1.0)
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
        refreshVisualState()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshVisualState()
    }

    override func mouseDown(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: true, scale: 0.96)
    }

    override func mouseUp(with event: NSEvent) {
        Motion.animatePress(on: layer, pressed: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onPress?()
        }
    }
}
