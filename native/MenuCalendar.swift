import AppKit

/// A browsable month as indices, so rollover never depends on a time zone or DST.
private struct CalendarMonth: Equatable {
    let year: Int
    let month: Int
    init?(year: Int, month: Int) {
        guard (1...12).contains(month), (1...9999).contains(year) else { return nil }
        self.year = year
        self.month = month
    }
    func adding(months delta: Int) -> CalendarMonth? {
        let (index, overflow) = ((year - 1) * 12 + month - 1).addingReportingOverflow(delta)
        guard !overflow, index >= 0 else { return nil }
        return CalendarMonth(year: index / 12 + 1, month: index % 12 + 1)
    }
}

private func gregorian(_ zone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}

// MARK: - Popover controls

@MainActor
private final class CalendarKeyButton: NSButton {
    var onKey: ((NSEvent) -> Bool)?
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
}

/// The shared pixel calendar at 1.5x, exposed as one accessible group.
@MainActor
private final class PixelCalendarView: NSView {
    static let scale: CGFloat = 1.5
    private var art: ClockArt?
    private(set) var ink: ClockInk = .sumi
    private var page: CalendarPage?
    private(set) var highlight: Int?
    var onKey: ((NSEvent) -> Bool)?
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let art, let page else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ctx.saveGState()
        ctx.scaleBy(x: Self.scale, y: Self.scale)
        PixelCalendar(art: art, ink: ink).draw(page, highlighting: highlight, dark: dark, in: ctx)
        ctx.restoreGState()
    }

    func show(page: CalendarPage, today: CalendarPage, highlight: Int?, art: ClockArt, ink: ClockInk) {
        self.page = page; self.highlight = highlight; self.art = art; self.ink = ink
        let month = "\(page.monthName.capitalized) \(page.year)"
        let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let date = "\(weekdayNames[today.weekday]), \(today.monthName.capitalized) \(today.day), \(today.year)"
        let summary = "Starts on \(weekdayNames[page.firstColumn]), \(page.days) days. Today is \(date)."
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(month)
        setAccessibilityValue(summary + (highlight == nil ? "" : " Today is highlighted."))
        setAccessibilityHelp("Left and right arrows or Page Up and Page Down change month. T returns to today. Escape closes.")
        needsDisplay = true
    }
}

// MARK: - Menu calendar

/// Compact native month browser for the cat menu. Call `refresh()` for clock,
/// time-zone and wake changes. While presented it also schedules its own
/// one-shot local-midnight timer, even if the desktop clock is hidden. It reads
/// no events and activates no other application.
@MainActor
final class MenuCalendar: NSViewController, NSPopoverDelegate {
    private static let calendarSize = CGSize(width: PixelCalendar.size.width * PixelCalendarView.scale, height: PixelCalendar.size.height * PixelCalendarView.scale)
    private let art: ClockArt
    private let popover = NSPopover()
    private let nowProvider: () -> Date
    private let zoneProvider: () -> TimeZone
    private var midnightTimer: Timer?
    private var pixelView: PixelCalendarView?
    private var previousButton: CalendarKeyButton?
    private var todayButton: CalendarKeyButton?
    private var nextButton: CalendarKeyButton?
    // nil follows today. A specific month stays put through midnight or a zone change.
    private var browsedMonth: CalendarMonth?

    /// Live lettering preference; changing it redraws immediately.
    var ink: ClockInk {
        didSet { if oldValue != ink { display() } }
    }

    init(art: ClockArt, ink: ClockInk, now: @escaping () -> Date = { Date() },
         zone: @escaping () -> TimeZone = { .autoupdatingCurrent }) {
        self.art = art
        self.ink = ink
        nowProvider = now
        zoneProvider = zone
        super.init(nibName: nil, bundle: nil)
        popover.behavior = .transient
        popover.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let width = ceil(Self.calendarSize.width) + 32
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: Self.calendarSize.height + 66))
        let calendar = PixelCalendarView(frame: NSRect(origin: NSPoint(x: 16, y: 52), size: Self.calendarSize))
        calendar.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        let previous = makeButton(title: "‹", symbol: "chevron.left", label: "Previous month", tip: "Previous month (← or Page Up)", action: #selector(previousPressed(_:)))
        let today = makeButton(title: "Today", symbol: nil, label: "Today", tip: "Today (T)", action: #selector(todayPressed(_:)))
        let next = makeButton(title: "›", symbol: "chevron.right", label: "Next month", tip: "Next month (→ or Page Down)", action: #selector(nextPressed(_:)))
        let startX = (width - 152) / 2
        previous.frame = NSRect(x: startX, y: 14, width: 32, height: 26)
        today.frame = NSRect(x: startX + 40, y: 14, width: 72, height: 26)
        next.frame = NSRect(x: startX + 120, y: 14, width: 32, height: 26)
        for view in [calendar, previous, today, next] as [NSView] { root.addSubview(view) }
        previous.nextKeyView = today; today.nextKeyView = next; next.nextKeyView = calendar; calendar.nextKeyView = previous
        pixelView = calendar; previousButton = previous; todayButton = today; nextButton = next
        view = root
        preferredContentSize = root.frame.size
        display()
    }

    private func makeButton(title: String, symbol: String?, label: String, tip: String, action: Selector) -> CalendarKeyButton {
        let button = CalendarKeyButton(frame: .zero)
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.title = title
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            button.image = image.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            button.imagePosition = .imageOnly
            button.title = ""
        } else {
            button.font = .systemFont(ofSize: 12, weight: .medium)
        }
        button.setAccessibilityLabel(label)
        button.toolTip = tip
        button.target = self
        button.action = action
        button.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        return button
    }

    private static func page(for month: CalendarMonth, zone: TimeZone) -> CalendarPage? {
        guard let date = gregorian(zone).date(from: DateComponents(year: month.year, month: month.month, day: 1, hour: 12)) else { return nil }
        let page = CalendarPage(date, zone: zone)
        return page.year == month.year && page.month == month.month ? page : nil
    }

    private func display() {
        guard let pixelView else { return }
        let zone = zoneProvider()
        let today = CalendarPage(nowProvider(), zone: zone)
        guard let current = CalendarMonth(year: today.year, month: today.month) else { return }
        let displayed = browsedMonth ?? current
        let page = browsedMonth.flatMap { Self.page(for: $0, zone: zone) } ?? today
        pixelView.show(page: page, today: today, highlight: displayed == current ? today.day : nil, art: art, ink: ink)
        previousButton?.isEnabled = displayed.adding(months: -1) != nil
        nextButton?.isEnabled = displayed.adding(months: 1) != nil
    }

    // MARK: Presentation, refresh and keyboard

    func present(relativeTo button: NSStatusBarButton) {
        browsedMonth = nil
        loadViewIfNeeded()
        display()
        popover.contentViewController = self
        popover.contentSize = preferredContentSize
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !NSApplication.shared.isActive { NSApplication.shared.activate() }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidShow(_ notification: Notification) {
        scheduleMidnightTimer()
        guard let pixelView, let window = pixelView.window else { return }
        window.autorecalculatesKeyViewLoop = false
        window.makeFirstResponder(pixelView)
    }

    func popoverDidClose(_ notification: Notification) {
        midnightTimer?.invalidate()
        midnightTimer = nil
        popover.contentViewController = nil
    }

    /// Following today moves with a rollover; a browsed month stays put and
    /// only its today marker updates.
    func refresh() {
        display()
        if popover.isShown { scheduleMidnightTimer() }
    }

    private func navigate(_ delta: Int) -> Bool {
        let zone = zoneProvider()
        let today = CalendarPage(nowProvider(), zone: zone)
        guard let current = CalendarMonth(year: today.year, month: today.month),
              let target = (browsedMonth ?? current).adding(months: delta),
              Self.page(for: target, zone: zone) != nil else { return false }
        browsedMonth = target == current ? nil : target
        display()
        return true
    }

    private func goToToday() {
        browsedMonth = nil
        display()
    }

    @objc private func previousPressed(_ sender: Any?) { _ = navigate(-1) }
    @objc private func nextPressed(_ sender: Any?) { _ = navigate(1) }
    @objc private func todayPressed(_ sender: Any?) { goToToday() }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case 53: popover.performClose(nil); return true
        case 123, 116: return navigate(-1)
        case 124, 121: return navigate(1)
        case 115: goToToday(); return true
        default: break
        }
        if event.charactersIgnoringModifiers?.lowercased() == "t" { goToToday(); return true }
        return false
    }

    // MARK: Midnight timer (only while presented)

    fileprivate static func intervalToNextMidnight(after date: Date, zone: TimeZone) -> TimeInterval {
        let calendar = gregorian(zone)
        let start = calendar.startOfDay(for: date)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        // The current day may have started at 01:00 after a DST transition.
        let interval = calendar.startOfDay(for: next).timeIntervalSince(date)
        return interval.isFinite && interval > 0 ? interval : 1
    }

    private func scheduleMidnightTimer() {
        midnightTimer?.invalidate(); midnightTimer = nil
        guard popover.isShown else { return }
        let delay = Self.intervalToNextMidnight(after: nowProvider(), zone: zoneProvider()) + 0.2
        let timer = Timer(timeInterval: max(0.25, delay), target: self, selector: #selector(midnightReached(_:)), userInfo: nil, repeats: false)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        midnightTimer = timer
    }

    @objc private func midnightReached(_ timer: Timer) { midnightTimer = nil; refresh() }
}

// MARK: - Verification

@MainActor
func verifyMenuCalendar(art: ClockArt) throws {
    try MenuCalendar.verifyCalendar(art: art)
}

private extension MenuCalendar {
    @MainActor
    static func verifyCalendar(art: ClockArt) throws {
        let utc = TimeZone(secondsFromGMT: 0)!
        func moment(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, _ s: Int = 0) throws -> Date {
            guard let date = gregorian(utc).date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s)) else {
                throw PrototypeError("Menu calendar could not create a deterministic date.")
            }
            return date
        }
        func require(_ ok: @autoclosure () -> Bool, _ message: String) throws {
            guard ok() else { throw PrototypeError("Menu calendar: \(message)") }
        }
        func key(_ code: UInt16, _ chars: String = "") -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        guard let november = CalendarMonth(year: 2026, month: 11), november.adding(months: 2) == CalendarMonth(year: 2027, month: 1),
              CalendarMonth(year: 1, month: 1)?.adding(months: -1) == nil, CalendarMonth(year: 9999, month: 12)?.adding(months: 1) == nil else {
            throw PrototypeError("Menu calendar: month rollover or bounds failed.")
        }

        var now = try moment(2026, 11, 30)
        var zone = utc
        let calendar = MenuCalendar(art: art, ink: .sumi, now: { now }, zone: { zone })
        calendar.loadViewIfNeeded()
        guard let pixel = calendar.pixelView, let previous = calendar.previousButton, let next = calendar.nextButton, let today = calendar.todayButton else {
            throw PrototypeError("Menu calendar: missing native controls.")
        }
        func check(_ heading: String, _ highlight: Int?) throws {
            try require(pixel.accessibilityLabel() == heading && pixel.highlight == highlight,
                        "wrong heading or highlight for \(heading)")
        }
        func press(_ button: NSButton) throws {
            try require(button.sendAction(button.action, to: button.target), "month control didn't respond")
        }
        try check("November 2026", 30)
        let summary = pixel.accessibilityValue() as? String ?? ""
        try require(summary.contains("Starts on Sunday") && summary.contains("Monday, November 30, 2026"),
                    "accessibility should give the month start and today's date")
        try require(previous.accessibilityLabel() == "Previous month" && next.accessibilityLabel() == "Next month" && today.accessibilityLabel() == "Today" && today.title == "Today",
                    "previous, next and Today need clear native labels")
        try require(pixel.frame.size == NSSize(width: 179 * 1.5, height: 158 * 1.5) && !pixel.isFlipped, "shared 179x158 calendar should draw at 1.5x nonflipped")
        try press(next); try check("December 2026", nil)
        try press(next); try check("January 2027", nil)
        try press(previous); try check("December 2026", nil)
        try press(today); try check("November 2026", 30)
        pixel.keyDown(with: key(124)); try check("December 2026", nil)
        pixel.keyDown(with: key(123)); try check("November 2026", 30)
        pixel.keyDown(with: key(121)); try check("December 2026", nil)
        pixel.keyDown(with: key(17, "t")); try check("November 2026", 30)
        calendar.ink = .moss
        try require(pixel.ink == .moss, "changing ink should redraw live")

        now = try moment(2026, 11, 30, 23, 30)
        try require(abs(intervalToNextMidnight(after: now, zone: utc) - 1800) < 0.001, "wrong midnight delay at 23:30 UTC")
        zone = TimeZone(secondsFromGMT: 7200)!
        calendar.refresh(); try check("December 2026", 1)
        zone = utc
        calendar.refresh(); try check("November 2026", 30)
        now = try moment(2028, 2, 29, 0, 0, 1)
        calendar.refresh(); try check("February 2028", 29)
        try press(next); try check("March 2028", nil)
        now = try moment(2028, 4, 1)
        calendar.refresh(); try check("March 2028", nil)
    }
}
