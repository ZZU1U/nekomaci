import AppKit

@MainActor
private final class DesktopClock: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let preferences = UserDefaults.standard
    private var arrangement = ArrangeSession()
    private var displays: [PlacementScreen] = []
    private var arrangeControls: ArrangeControls?
    private var dragOverlay: ArrangeDragOverlay?
    private var dragGrab: CGPoint?
    private var wasShownBeforeArrange = true
    private let loginItem = LoginItem()
    private var settings = ClockSettings()
    private var window: DesktopWindow?
    private var face: ClockFace?
    private var settingsWindow: ClockSettingsWindow?
    private var calendar: MenuCalendar?
    private lazy var timerGirl = TimerGirl { [weak self] reading in self?.updateTimer(reading) }
    private var statusItem: NSStatusItem?
    private weak var toggleItem: NSMenuItem?
    private weak var arrangeItem: NSMenuItem?
    private weak var leftItem: NSMenuItem?
    private weak var rightItem: NSMenuItem?
    private var layoutItems: [NSMenuItem] = []
    private var timer: Timer?
    private var metricsTimer: Timer?
    private var metricsSampler = DeskMetricsSampler()
    private var shown = true
    private var sleeping = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let smokeTest = CommandLine.arguments.contains("--smoke-test")
        do {
            guard let resources = Bundle.main.resourceURL else { throw PrototypeError("Missing app resources.") }
            let art = try ClockArt(resources: resources)
            arrangement = ArrangeSession(home: DesktopPlacement(defaults: preferences))
            settings = ClockSettings(defaults: preferences)
            makeWindow(art: art)
            if smokeTest {
                try art.verifyInk()
                if let window { try verifyArrangement(window: window) }
                else { throw PrototypeError("The desktop window was not created.") }
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                let before = Date(timeIntervalSince1970: 86_399)
                guard clockDigits(before, calendar: calendar) == [2, 3, 5, 9],
                      clockDigits(before.addingTimeInterval(1), calendar: calendar) == [0, 0, 0, 0]
                else { throw PrototypeError("The clock did not roll over at midnight.") }
                try verifySavedCasts()
                try verifyAppearanceSettings()
                try verifyMenuCalendar(art: art)
                try verifyTimerGirl(art: art)
                let paths = CommandLine.arguments.dropFirst(2)
                try verifyScenes(art: art, preview: paths.first, settingsPreview: paths.dropFirst().first)
                print("Native smoke test passed: Timer Girl, cast persistence, calendar navigation, ink, 12/24h rollover, motion, arrangement, display fallback, click-through, settings, and all four layouts.")
                exit(EXIT_SUCCESS)
            }
            makeMenu()
            updatePlacement()
            window?.orderFrontRegardless()
            updateClock(animated: false)
            updateMetricsSubscription()
            updateReduceMotion()
            NotificationCenter.default.addObserver(self, selector: #selector(updatePlacement),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(timeDidChange),
                name: .NSSystemClockDidChange, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(timeDidChange),
                name: .NSSystemTimeZoneDidChange, object: nil)
            let workspace = NSWorkspace.shared.notificationCenter
            workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
            workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
            workspace.addObserver(self, selector: #selector(updateReduceMotion), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        } catch {
            fputs("Nekomaci: \(error.localizedDescription)\n", stderr)
            if !smokeTest {
                let alert = NSAlert()
                alert.messageText = "Nekomaci couldn’t open"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            exit(EXIT_FAILURE)
        }
    }

    private func makeWindow(art: ClockArt) {
        let face = ClockFace(art: art, settings: settings, defaults: preferences)
        let desktop = DesktopWindow(contentRect: face.frame, styleMask: .borderless, backing: .buffered, defer: false)
        desktop.title = "Nekomaci Desktop Clock"
        desktop.setArranging(false)
        desktop.isOpaque = false
        desktop.backgroundColor = .clear
        desktop.hasShadow = false
        desktop.isMovable = false
        desktop.contentView = face
        self.window = desktop
        self.face = face
    }

    private func makeMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let icon = NSImage(systemSymbolName: "cat", accessibilityDescription: "Nekomaci") {
            icon.isTemplate = true
            item.button?.image = icon
        }
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        if let button = item.button { TimerGirl.show(nil, on: button) }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            return item
        }
        timerGirl.add(to: menu)
        _ = add("Calendar…", #selector(openCalendar))
        menu.addItem(.separator())
        toggleItem = add("Hide Clock", #selector(toggleClock))
        _ = add("Shuffle Characters", #selector(shuffle))
        let layoutMenu = NSMenu(title: "Layout")
        for layout in ClockLayout.allCases {
            let item = layoutMenu.addItem(withTitle: layout.title, action: #selector(chooseLayout(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = layout.rawValue
            layoutItems.append(item)
        }
        let layoutRoot = NSMenuItem(title: "Layout", action: nil, keyEquivalent: "")
        layoutRoot.submenu = layoutMenu
        menu.addItem(layoutRoot)
        _ = add("Settings…", #selector(openSettings), ",")
        menu.addItem(.separator())
        arrangeItem = add("Arrange…", #selector(toggleArrange), "a")
        leftItem = add("Bottom Left", #selector(placeLeft))
        rightItem = add("Bottom Right", #selector(placeRight))
        menu.addItem(.separator())
        loginItem.add(to: menu)
        menu.addItem(.separator())
        _ = add("Quit Nekomaci", #selector(quit), "q")
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateMenu()
    }

    private func updateMenu() {
        toggleItem?.title = shown ? "Hide Clock" : "Show Clock"
        arrangeItem?.title = arrangement.isEditing ? "Done Arranging" : "Arrange…"
        leftItem?.state = arrangement.current.x == 0 && arrangement.current.y == 0 ? .on : .off
        rightItem?.state = arrangement.current.x == 1 && arrangement.current.y == 0 ? .on : .off
        for item in layoutItems {
            item.state = (item.representedObject as? String) == settings.layout.rawValue ? .on : .off
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.refresh()
        if !sleeping { timerGirl.refresh() }
    }

    @objc private func openCalendar() {
        guard let button = statusItem?.button, let face else { return }
        if calendar == nil { calendar = MenuCalendar(art: face.art, ink: settings.ink) }
        calendar?.present(relativeTo: button)
    }

    private func updateTimer(_ reading: TimerReading?) {
        if let button = statusItem?.button { TimerGirl.show(reading, on: button) }
        let oldSize = face?.preferredSize
        face?.updateTimer(reading, animated: shown && !sleeping)
        if oldSize != face?.preferredSize { positionWindow() }
    }

    @objc private func updatePlacement() {
        displays = PlacementScreen.connected()
        positionWindow()
        syncArrangeControls()
    }

    private func positionWindow() {
        let placement = arrangement.current
        guard let screen = placement.resolvedScreen(in: displays), let face else { return }
        window?.setFrame(placement.frame(for: face.preferredSize, on: screen), display: shown)
    }

    private func syncArrangeControls() {
        guard arrangement.isEditing else { return }
        let placement = arrangement.current
        let fallback = placement.displayID.map { home in !displays.contains { $0.id == home } } == true
            ? placement.resolvedScreen(in: displays)?.name : nil
        arrangeControls?.sync(displays: displays.map { (id: $0.id, name: $0.name) },
                              homeID: placement.displayID, fallbackName: fallback, scale: placement.scale.rawValue)
    }

    @objc private func toggleArrange() {
        if arrangement.isEditing { finishArrangement(save: true); return }
        guard let face, let window else { return }
        wasShownBeforeArrange = shown
        arrangement.begin()
        let overlay = ArrangeDragOverlay(onStart: { [weak self] in self?.beginDrag(at: $0) },
                                         onDrag: { [weak self] in self?.drag(to: $0) })
        overlay.frame = face.bounds
        overlay.autoresizingMask = [.width, .height]
        face.addSubview(overlay, positioned: .above, relativeTo: nil)
        dragOverlay = overlay
        if arrangeControls == nil {
            arrangeControls = ArrangeControls(onDisplay: { [weak self] in self?.chooseDisplay($0) },
                                             onScale: { [weak self] in self?.chooseScale($0) },
                                             onFinish: { [weak self] in self?.finishArrangement(save: $0) })
        }
        window.setArranging(true)
        setClockShown(true)
        NSApplication.shared.activate()
        arrangeControls?.present()
    }

    private func finishArrangement(save: Bool) {
        guard arrangement.isEditing else { return }
        window?.setArranging(false)
        if arrangement.end(save: save) { arrangement.home.save(to: preferences) }
        dragGrab = nil
        dragOverlay?.removeFromSuperview()
        dragOverlay = nil
        face?.needsDisplay = true
        arrangeControls?.dismiss()
        setClockShown(save || wasShownBeforeArrange)
    }

    private func beginDrag(at point: CGPoint) {
        guard arrangement.isEditing, let frame = window?.frame, frame.width > 0, frame.height > 0 else { return }
        dragGrab = CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    private func drag(to point: CGPoint) {
        guard arrangement.isEditing, let grab = dragGrab, let face else { return }
        let current = arrangement.current
        let next = current.dragged(pointer: point, grab: grab, canvas: face.preferredSize, screens: displays)
        guard next != current else { return }
        _ = arrangement.update(next)
        positionWindow()
        if next.displayID != current.displayID { syncArrangeControls() }
        updateMenu()
    }

    private func chooseDisplay(_ id: String?) {
        guard arrangement.isEditing, id == nil || displays.contains(where: { $0.id == id }) else { return }
        var value = arrangement.current
        value.displayID = id
        applyPlacement(value)
    }

    private func chooseScale(_ factor: Double) {
        guard arrangement.isEditing, let scale = DesktopScale(rawValue: factor) else { return }
        var value = arrangement.current
        value.scale = scale
        applyPlacement(value)
    }

    private func applyPlacement(_ value: DesktopPlacement) {
        if arrangement.update(value) { arrangement.home.save(to: preferences) }
        positionWindow()
        syncArrangeControls()
        updateMenu()
    }

    private func updateClock(animated: Bool) {
        timer?.invalidate()
        timer = nil
        guard shown, !sleeping else { return }
        let now = Date()
        face?.updateTime(now, animated: animated)
        let nextMinute = 60 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        let timer = Timer(timeInterval: nextMinute + 0.02, target: self,
                          selector: #selector(minuteElapsed(_:)), userInfo: nil, repeats: false)
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func minuteElapsed(_ timer: Timer) { updateClock(animated: true) }
    @objc private func timeDidChange() {
        updateClock(animated: true)
        calendar?.refresh()
    }
    @objc private func willSleep() {
        sleeping = true
        timerGirl.suspend()
        finishArrangement(save: false)
        face?.stopAnimation()
        updateClock(animated: false)
        updateMetricsSubscription()
    }
    @objc private func didWake() {
        sleeping = false
        updatePlacement()
        updateReduceMotion()
        updateClock(animated: false)
        calendar?.refresh()
        timerGirl.refresh()
        updateMetricsSubscription()
    }
    @objc private func updateReduceMotion() {
        face?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func updateMetricsSubscription() {
        guard shown, !sleeping, settings.layout == .desk else {
            metricsTimer?.invalidate()
            metricsTimer = nil
            metricsSampler.resetCPU()
            face?.updateMetrics(nil)
            return
        }
        guard metricsTimer == nil else { return }
        refreshMetrics()
        let timer = Timer(timeInterval: 15, target: self, selector: #selector(metricsElapsed(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        metricsTimer = timer
    }

    private func refreshMetrics() { face?.updateMetrics(metricsSampler.sample()) }
    @objc private func metricsElapsed(_ timer: Timer) { refreshMetrics() }

    private func applySettings(_ value: ClockSettings) {
        let layoutChanged = value.layout != settings.layout
        if value.ink != settings.ink { calendar?.ink = value.ink }
        settings = value
        settings.save(to: preferences)
        face?.apply(value)
        if layoutChanged {
            updatePlacement()
            updateMetricsSubscription()
            updateMenu()
        }
    }

    @objc private func chooseLayout(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String, let layout = ClockLayout(rawValue: key) else { return }
        var value = settings
        value.layout = layout
        applySettings(value)
        settingsWindow?.sync(value)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            settingsWindow = ClockSettingsWindow(settings: settings) { [weak self] value in self?.applySettings(value) }
        }
        settingsWindow?.sync(settings)
        NSApplication.shared.activate()
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleClock() {
        let show = !shown
        if arrangement.isEditing { finishArrangement(save: false) }
        setClockShown(show)
    }

    private func setClockShown(_ show: Bool) {
        shown = show
        if shown { updatePlacement(); window?.orderFrontRegardless() }
        else { window?.orderOut(nil); face?.stopAnimation() }
        updateClock(animated: false)
        updateMetricsSubscription()
        updateMenu()
    }

    private func placeBottom(_ x: Double) {
        var value = arrangement.current
        value.x = x
        value.y = 0
        applyPlacement(value)
    }

    @objc private func shuffle() { face?.shuffle(animated: shown && !sleeping) }
    @objc private func placeLeft() { placeBottom(0) }
    @objc private func placeRight() { placeBottom(1) }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

@main
private enum NekomaciApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = DesktopClock()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
