import AppKit
import IOKit.ps
import os
import SwiftUI

enum RefreshPreset: String, CaseIterable {
    case efficient
    case balanced
    case fast

    var title: String {
        switch self {
        case .efficient:
            return "Efficient"
        case .balanced:
            return "Balanced"
        case .fast:
            return "Fast"
        }
    }

    /// CPU, network and SSD.
    var liveInterval: TimeInterval {
        switch self {
        case .efficient:
            return 5
        case .balanced:
            return 2
        case .fast:
            return 1
        }
    }

    /// Battery power, memory pressure, CPU temperature and fans.
    var sensorInterval: TimeInterval {
        switch self {
        case .efficient:
            return 10
        case .balanced:
            return 4
        case .fast:
            return 2
        }
    }

    /// Battery time, battery temperature and adapter details.
    var batteryInterval: TimeInterval {
        switch self {
        case .efficient:
            return 20
        case .balanced:
            return 10
        case .fast:
            return 5
        }
    }

    var detail: String {
        "live \(Int(liveInterval))s, sensors \(Int(sensorInterval))s, battery time \(Int(batteryInterval))s"
    }
}

final class ResourceBarApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let refreshPresetKey = "refreshPreset"
    private static let displayModeKey = "displayMode"
    private static let historyLengthKey = "historyMinutes"

    private let sampler = MetricsSampler()
    private let log = Logger(subsystem: "local.resourcebar.monitor", category: "panel")
    private let model = PanelModel()
    private let popover = NSPopover()
    private lazy var settingsMenu = SettingsMenu(model: model)

    private lazy var statusItem = makeStatusItem()

    private var refreshTimer: Timer?
    private var powerSourceObserver: CFRunLoopSource?
    private var displayMode = DisplayMode(
        rawValue: UserDefaults.standard.string(forKey: ResourceBarApp.displayModeKey) ?? ""
    ) ?? .full
    private var refreshPreset = RefreshPreset(
        rawValue: UserDefaults.standard.string(forKey: ResourceBarApp.refreshPresetKey) ?? ""
    ) ?? .balanced
    private var snapshot = MetricsSnapshot()
    private var history = MetricsHistory()
    private var displayedStrip: StatusStripRenderer.Strip?
    private var lastAppSample: TimeInterval = 0
    private var previousApp: NSRunningApplication?
    private var panelOpenedAt: TimeInterval = 0
    private var panelEventMonitors: [Any] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        configurePanel()
        renderStatusItem()
        updateMetrics(force: true)
        restartTimer()
        observePowerSource()
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        if let powerSourceObserver {
            CFRunLoopSourceInvalidate(powerSourceObserver)
        }
    }

    // MARK: Readings

    @objc private func refreshFromTimer() {
        updateMetrics(force: false)
    }

    private func updateMetrics(force: Bool) {
        sampler.sample(preset: refreshPreset, force: force) { [weak self] snapshot in
            self?.show(snapshot)
        }
    }

    private func show(_ snapshot: MetricsSnapshot) {
        let now = ProcessInfo.processInfo.systemUptime
        self.snapshot = snapshot
        history.add(snapshot, at: now)
        renderStatusItem()

        // The closed panel costs nothing: it is not updated, and apps are not measured.
        guard popover.isShown else {
            return
        }
        model.snapshot = snapshot
        model.history = history
        if now - lastAppSample >= refreshPreset.sensorInterval - refreshPreset.liveInterval / 2 {
            updateApps()
        }
    }

    private func updateApps() {
        lastAppSample = ProcessInfo.processInfo.systemUptime
        sampler.sampleApps { [weak self] apps in
            guard let self, self.popover.isShown, let apps else {
                return
            }
            self.model.apps = apps
        }
    }

    private func renderStatusItem() {
        guard let button = statusItem.button else {
            return
        }
        let strip = StatusStripRenderer.strip(for: snapshot, mode: displayMode, appearance: button.effectiveAppearance)
        guard strip != displayedStrip else {
            return
        }
        displayedStrip = strip
        button.image = StatusStripRenderer.image(for: strip)
        button.setAccessibilityLabel("ResourceBar, CPU \(MetricFormatter.percent(snapshot.cpuUsage)), memory pressure \(snapshot.memory.pressurePercent)%")
    }

    private func restartTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(
            timeInterval: refreshPreset.liveInterval,
            target: self,
            selector: #selector(refreshFromTimer),
            userInfo: nil,
            repeats: true
        )
        timer.tolerance = refreshPreset.liveInterval * 0.1
        // Common modes include menu tracking, so readings keep updating while
        // the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    /// Refreshes at once when the charger is connected or disconnected.
    private func observePowerSource() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else {
                return
            }
            Unmanaged<ResourceBarApp>.fromOpaque(context).takeUnretainedValue().updateMetrics(force: true)
        }, context)?.takeRetainedValue() else {
            return
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSourceObserver = source
    }

    // MARK: Panel

    private func configurePanel() {
        // Closing is handled here instead of with .transient, which also closes
        // the panel when macOS briefly takes focus away as it opens.
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self

        history.length = HistoryLength(rawValue: UserDefaults.standard.integer(forKey: Self.historyLengthKey)) ?? .tenMinutes
        model.history = history
        model.displayMode = displayMode
        model.refreshPreset = refreshPreset
        model.showSettings = { [weak self] in self?.settingsMenu.show(from: $0) }
        model.setDisplayMode = { [weak self] in self?.setDisplayMode($0) }
        model.setHistoryLength = { [weak self] in self?.setHistoryLength($0) }
        model.setRefreshPreset = { [weak self] in self?.setRefreshPreset($0) }
        model.setOpensAtLogin = { [weak self] in self?.setOpensAtLogin($0) }
        model.openActivityMonitor = { [weak self] in
            // Activity Monitor takes over, so do not go back to the previous app.
            self?.previousApp = nil
            self?.openActivityMonitor()
            self?.popover.performClose(nil)
        }
        model.quit = { NSApp.terminate(nil) }
    }

    @objc private func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            openPanel()
        }
    }

    func openPanel() {
        guard let button = statusItem.button else {
            return
        }

        model.snapshot = snapshot
        model.history = history
        model.apps = nil
        model.errorMessage = nil
        // The setting can also change in System Settings.
        model.opensAtLogin = LoginItem.isEnabled

        let controller = NSHostingController(rootView: PanelView(model: model))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller

        previousApp = NSWorkspace.shared.frontmostApplication
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        panelOpenedAt = ProcessInfo.processInfo.systemUptime
        NSApp.activate(ignoringOtherApps: true)
        watchForPanelDismissal()

        // App CPU use needs two readings. Take them close together, so the list
        // appears quickly.
        updateApps()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if self?.popover.isShown == true, self?.model.apps == nil {
                self?.updateApps()
            }
        }
    }

    /// Set up once and kept, because macOS leaks a little each time a global
    /// monitor is removed. The monitors do nothing while the panel is closed.
    private func watchForPanelDismissal() {
        guard panelEventMonitors.isEmpty else {
            return
        }

        // Clicks in other apps. A click on the menu bar item also counts as one
        // on some macOS versions, but that is left to togglePanel.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            guard let self, self.popover.isShown, !self.isMouseOverStatusItem else {
                return
            }
            self.closePanelUnlessInUse(because: "click in another app")
        }) {
            panelEventMonitors.append(monitor)
        }

        let escapeKey: UInt16 = 53
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == escapeKey, let self, self.popover.isShown else {
                return event
            }
            self.popover.performClose(nil)
            return nil
        }) {
            panelEventMonitors.append(monitor)
        }
    }

    private var isMouseOverStatusItem: Bool {
        statusItem.button?.window?.frame.contains(NSEvent.mouseLocation) ?? false
    }

    /// Switching to another app closes the panel, except right after opening.
    func applicationDidResignActive(_ notification: Notification) {
        if popover.isShown, ProcessInfo.processInfo.systemUptime - panelOpenedAt > 0.5 {
            closePanelUnlessInUse(because: "app lost focus")
        }
    }

    /// macOS can report a click on the panel itself as a click elsewhere, or take
    /// focus away because of it. Neither may close the panel under the pointer.
    func closePanelUnlessInUse(because reason: String, pointer: NSPoint = NSEvent.mouseLocation) {
        let isOverPanel = popover.contentViewController?.view.window?.frame.contains(pointer) ?? false
        guard !isOverPanel, !settingsMenu.isOpen else {
            log.notice("Kept panel open: \(reason, privacy: .public)")
            return
        }
        log.notice("Closed panel: \(reason, privacy: .public)")
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        model.apps = nil
        sampler.resetApps()

        // Hand the keyboard back when the panel closed without a click elsewhere.
        if NSApp.isActive {
            previousApp?.activate(options: [])
        }
        previousApp = nil
    }

    // MARK: Settings

    private func setRefreshPreset(_ preset: RefreshPreset) {
        refreshPreset = preset
        model.refreshPreset = preset
        UserDefaults.standard.set(preset.rawValue, forKey: Self.refreshPresetKey)
        restartTimer()
        updateMetrics(force: true)
    }

    /// A shorter length drops older readings now. A longer one fills up over time.
    private func setHistoryLength(_ length: HistoryLength) {
        history.length = length
        model.history = history
        UserDefaults.standard.set(length.rawValue, forKey: Self.historyLengthKey)
    }

    private func setDisplayMode(_ mode: DisplayMode) {
        displayMode = mode
        model.displayMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.displayModeKey)
        statusItem.length = StatusStripRenderer.width(for: mode)
        renderStatusItem()
    }

    private func setOpensAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            model.errorMessage = nil
        } catch {
            model.errorMessage = "Couldn't change Open at Login: \(error.localizedDescription)"
        }
        model.opensAtLogin = LoginItem.isEnabled
    }

    private func openActivityMonitor() {
        let candidatePaths = [
            "/System/Applications/Utilities/Activity Monitor.app",
            "/Applications/Utilities/Activity Monitor.app"
        ]

        for path in candidatePaths {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                return
            }
        }
    }

    private func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: StatusStripRenderer.width(for: displayMode))
        item.length = StatusStripRenderer.width(for: displayMode)
        guard let button = item.button else {
            return item
        }

        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.alignment = .center
        button.contentTintColor = nil
        button.target = self
        button.action = #selector(togglePanel)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        return item
    }
}
