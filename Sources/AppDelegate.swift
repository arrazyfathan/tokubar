import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popoverPanel = MenuPopoverPanel()
    private var globalClickMonitor: Any?

    private let processMonitor = ProcessAndRexMonitor()
    private let usageReader = AgentUsageReader()
    private let touchBarController = TouchBarController()
    private var fileWatcher: ActiveFileWatcher?

    private let pollQueue = DispatchQueue(label: "com.tokubar.poll", qos: .utility)
    private var pollTimer: Timer?
    private var liveActivityToken: NSObjectProtocol?
    private var isPolling = false
    private var needsRepoll = false

    private var latestPresence = RuntimeAgentPresence()
    private var latestSnapshots: [AgentSessionSnapshot] = []
    private var primarySnapshot: AgentSessionSnapshot?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        setupPopoverCallbacks()

        AppUpdater.shared.onStateChanged = { [weak self] state in
            self?.popoverPanel.updateUpdateState(state)
        }

        // Silent background update check shortly after launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
            AppUpdater.shared.checkForUpdates(silent: true)
        }

        touchBarController.onSelectAgent = { [weak self] agent in
            Preferences.shared.pinnedAgent = agent
            self?.applyLatestStateToUI()
        }
        touchBarController.start()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeAppDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        fileWatcher = ActiveFileWatcher { [weak self] in
            DispatchQueue.main.async {
                self?.schedulePoll()
            }
        }

        schedulePoll()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.schedulePoll()
        }
        timer.tolerance = 0.25
        pollTimer = timer

        // Open the dedicated TokuBar settings/layout window on launch (unless started with --background)
        if !CommandLine.arguments.contains("--background") {
            let initialTab = initialTabFromArguments()
            let stealFocus = !CommandLine.arguments.contains("--no-focus")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.openDedicatedWindow(initialTab: initialTab, stealFocus: stealFocus)
            }
        }
    }

    private func initialTabFromArguments() -> MenuPopoverPanel.Tab {
        let args = CommandLine.arguments
        for (idx, arg) in args.enumerated() {
            if arg == "--tab", idx + 1 < args.count,
               let tab = MenuPopoverPanel.Tab(argument: args[idx + 1]) {
                return tab
            }
            if arg.hasPrefix("--tab="),
               let tab = MenuPopoverPanel.Tab(argument: String(arg.dropFirst("--tab=".count))) {
                return tab
            }
        }
        return .layout
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDedicatedWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeOutsideClickMonitor()
        endLiveActivity()
        pollTimer?.invalidate()
        fileWatcher?.stopAll()
        touchBarController.stop()
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let icon = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "TokuBar")
            icon?.isTemplate = true
            button.image = icon
            button.imagePosition = .imageOnly
            button.title = ""
            button.toolTip = "TokuBar"
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem.isVisible = Preferences.shared.showMenuBarIcon
    }

    private func setupPopoverCallbacks() {
        popoverPanel.onSelectAgent = { [weak self] agent in
            Preferences.shared.pinnedAgent = agent
            self?.applyLatestStateToUI()
        }
        popoverPanel.onCycleAgent = { [weak self] in
            self?.cycleActiveAgent()
        }
        popoverPanel.onToggleTouchBar = { [weak self] in
            self?.touchBarController.toggleModalFromTray()
            self?.updateLiveActivityState()
            self?.syncPopoverUI()
        }
        popoverPanel.onPreferencesChanged = { [weak self] in
            guard let self = self else { return }
            self.statusItem.isVisible = Preferences.shared.showMenuBarIcon
            self.touchBarController.updateControlStripVisibility()
            self.touchBarController.updateCloseButtonVisibility()
            switch Preferences.shared.displayMode {
            case .always:
                self.touchBarController.presentModal()
            case .trayOnly:
                self.touchBarController.dismissModal(manual: false)
            case .auto:
                break
            }
            self.applyLatestStateToUI()
        }
        popoverPanel.onRefresh = { [weak self] in
            self?.schedulePoll()
        }
        popoverPanel.onQuit = {
            NSApp.terminate(nil)
        }
        popoverPanel.onRequestClose = { [weak self] in
            self?.closePopover()
        }
    }

    private func cycleActiveAgent() {
        guard latestSnapshots.count > 1 else { return }
        let order = latestSnapshots.map(\.agent)
        let current = primarySnapshot?.agent
        if let cur = current, let idx = order.firstIndex(of: cur) {
            Preferences.shared.pinnedAgent = order[(idx + 1) % order.count]
        } else {
            Preferences.shared.pinnedAgent = order.first
        }
        applyLatestStateToUI()
    }

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        if popoverPanel.isVisible {
            closePopover()
        } else {
            openPopover(anchoredTo: sender)
        }
    }

    private func openPopover(anchoredTo button: NSStatusBarButton) {
        syncPopoverUI()
        popoverPanel.showAnchored(to: button, initialTab: .agents)
        installOutsideClickMonitor()
        schedulePoll()
    }

    private func openDedicatedWindow(
        initialTab: MenuPopoverPanel.Tab = .layout,
        stealFocus: Bool = true
    ) {
        removeOutsideClickMonitor()
        syncPopoverUI()
        popoverPanel.showCentered(initialTab: initialTab, stealFocus: stealFocus)
        schedulePoll()
    }

    private func closePopover() {
        removeOutsideClickMonitor()
        popoverPanel.orderOut(nil)
        updateLiveActivityState()
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.popoverPanel.isVisible else { return }
            let clickLoc = NSEvent.mouseLocation
            if !self.popoverPanel.frame.contains(clickLoc) {
                self.closePopover()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    @objc private func activeAppDidChange(_ notification: Notification) {
        schedulePoll()
    }

    private func schedulePoll() {
        if isPolling {
            needsRepoll = true
            return
        }
        isPolling = true
        needsRepoll = false
        let frontApp = NSWorkspace.shared.frontmostApplication
        let frontBundle = frontApp?.bundleIdentifier
        let frontName = frontApp?.localizedName

        pollQueue.async { [weak self] in
            guard let self = self else { return }
            let presence = self.processMonitor.snapshot(frontmostBundleID: frontBundle, frontmostAppName: frontName)
            let snapshots = self.usageReader.readAll(presence: presence)
            let watchPaths = snapshots.map(\.sourcePath) + self.usageReader.extraWatchPaths()

            DispatchQueue.main.async {
                self.latestPresence = presence
                self.latestSnapshots = snapshots
                self.isPolling = false
                self.fileWatcher?.watch(paths: watchPaths)
                self.applyLatestStateToUI()
                if self.needsRepoll {
                    self.schedulePoll()
                }
            }
        }
    }

    private func choosePrimarySnapshot() -> AgentSessionSnapshot? {
        guard !latestSnapshots.isEmpty else { return nil }

        if let pinned = Preferences.shared.pinnedAgent,
           let match = latestSnapshots.first(where: { $0.agent == pinned }) {
            return match
        }

        if let frontAgent = latestPresence.frontmostDesktopAgent,
           let match = latestSnapshots.first(where: { $0.agent == frontAgent }) {
            return match
        }

        if latestPresence.isRexFrontmost {
            if let inRex = latestSnapshots.first(where: { $0.isInRex }) {
                return inRex
            }
            if let running = latestSnapshots.first(where: { $0.isRunning }) {
                return running
            }
        }

        if let running = latestSnapshots.first(where: { $0.isRunning }) {
            return running
        }

        return latestSnapshots.first
    }

    private func shouldAutoShowTouchBar() -> Bool {
        if latestPresence.frontmostDesktopAgent != nil {
            return true
        }
        if latestPresence.isRexFrontmost {
            if Preferences.shared.showInRexWhenIdle { return true }
            if latestPresence.hasRunningAgentInRex || latestPresence.hasAnyRunningAgent {
                return true
            }
            let recentCutoff = Date().addingTimeInterval(-30)
            return latestSnapshots.contains(where: { $0.lastUpdated > recentCutoff })
        }
        if latestPresence.isOtherTerminalFrontmost && latestPresence.hasAnyRunningAgent {
            return true
        }
        return false
    }

    private func applyLatestStateToUI() {
        primarySnapshot = choosePrimarySnapshot()
        statusItem.isVisible = Preferences.shared.showMenuBarIcon

        touchBarController.update(
            snapshots: latestSnapshots,
            primarySnapshot: primarySnapshot,
            frontmostBundleID: latestPresence.frontmostBundleID,
            shouldAutoShow: shouldAutoShowTouchBar()
        )
        updateLiveActivityState()

        if popoverPanel.isVisible {
            syncPopoverUI()
        }
    }

    private func updateLiveActivityState() {
        let shouldStayResponsive = touchBarController.isModalPresented || popoverPanel.isVisible
        if shouldStayResponsive {
            if liveActivityToken == nil {
                liveActivityToken = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Live Touch Bar agent monitoring and thinking animation"
                )
            }
        } else {
            endLiveActivity()
        }
    }

    private func endLiveActivity() {
        if let token = liveActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            liveActivityToken = nil
        }
    }

    private func syncPopoverUI() {
        popoverPanel.update(
            snapshots: latestSnapshots,
            primary: primarySnapshot,
            presence: latestPresence,
            isTouchBarShown: touchBarController.isModalPresented
        )
    }
}
