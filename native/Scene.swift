import AppKit

private let rim = CGColor(gray: 1, alpha: 0.94)
private let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
private let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

extension ClockLayout {
    var canvas: CGSize {
        switch self {
        case .gang: CGSize(width: 758, height: 254)
        case .clock: CGSize(width: 446, height: 245)
        case .small: CGSize(width: 260, height: 186)
        case .desk: CGSize(width: 432, height: 468)
        }
    }

    var spriteCount: Int {
        switch self {
        case .gang: 5
        case .clock: 4
        case .small: 1
        case .desk: 6
        }
    }

    // Keep the original clock intact. The optional timer occupies a neighboring
    // tile, aligned with the lower shelf rather than stretching up Classic Desk.
    var timerFrame: CGRect {
        CGRect(x: canvas.width + 6, y: 0, width: self == .small ? 95 : 120,
               height: self == .desk ? 238 : canvas.height)
    }

    func canvas(includingTimer: Bool) -> CGSize {
        includingTimer ? CGSize(width: timerFrame.maxX, height: canvas.height) : canvas
    }
}

struct CalendarPage {
    let month: Int
    var monthName: String { months[month - 1] }
    let year: Int
    let day: Int
    let weekday: Int
    let firstColumn: Int
    let days: Int

    init(_ date: Date, zone: TimeZone = .autoupdatingCurrent) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let local = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        month = local.month ?? 1
        year = local.year ?? 1970
        day = local.day ?? 1
        weekday = (local.weekday ?? 1) - 1
        let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? date
        firstColumn = calendar.component(.weekday, from: first) - 1
        days = calendar.range(of: .day, in: .month, for: first)?.count ?? 31
    }
}

/// The values used to draw the scene, captured in the time zone in effect
/// when the clock updated. Comparing two readings also handles zone changes.
struct ClockReading {
    let digits: [Int]
    let page: CalendarPage

    init(_ date: Date, zone: TimeZone = .autoupdatingCurrent) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        digits = clockDigits(date, calendar: calendar)
        page = CalendarPage(date, zone: zone)
    }

    private var hour: Int { digits[0] * 10 + digits[1] }
    var dialMinute: Int { (hour % 12) * 60 + digits[2] * 10 + digits[3] }

    struct DisplayTime {
        let digits: [Int]
        let period: String?
        var numbers: String { "\(digits[0])\(digits[1]):\(digits[2])\(digits[3])" }
        var label: String { numbers + (period.map { " " + $0 } ?? "") }
    }

    func displayTime(use12Hour: Bool) -> DisplayTime {
        guard use12Hour else { return DisplayTime(digits: digits, period: nil) }
        let h = hour % 12 == 0 ? 12 : hour % 12
        return DisplayTime(digits: [h / 10, h % 10, digits[2], digits[3]], period: hour < 12 ? "AM" : "PM")
    }

    func changedSlots(since previous: ClockReading, in layout: ClockLayout, use12Hour: Bool = false) -> [Int] {
        let dateSlots = page.day != previous.page.day || page.weekday != previous.page.weekday ? [0] : []
        let before = previous.displayTime(use12Hour: use12Hour).digits
        let after = displayTime(use12Hour: use12Hour).digits
        let digitsChanged = after.indices.filter { after[$0] != before[$0] }
        switch layout {
        case .clock: return digitsChanged
        case .gang: return dateSlots + digitsChanged.map { $0 + 1 }
        case .small: return dateSlots // Only the date is held by a character.
        case .desk: return dateSlots + (dialMinute != previous.dialMinute ? [1] : [])
        }
    }
}

struct CharacterHop {
    let slots: [Int]
    let start: TimeInterval
    let stagger: TimeInterval
    static let duration = 0.48
    static let shuffleStagger = 0.045
    static let rolloverStagger = 0.11

    func offset(slot: Int, at now: TimeInterval) -> CGFloat {
        guard let rank = slots.firstIndex(of: slot) else { return 0 }
        let delay = Double(rank) * stagger
        let t = (now - start - delay) / Self.duration
        guard t > 0 && t < 1 else { return 0 }
        let keyframes: [(Double, Double)] = [(0, 0), (0.40, 7), (0.70, -1), (1, 0)]
        for (a, b) in zip(keyframes, keyframes.dropFirst()) where t <= b.0 {
            let progress = (t - a.0) / (b.0 - a.0)
            let eased = (1 - cos(.pi * progress)) / 2
            return a.1 + (b.1 - a.1) * eased
        }
        return 0
    }

    func finished(at now: TimeInterval) -> Bool {
        slots.isEmpty || now >= start + Double(slots.count - 1) * stagger + Self.duration
    }
}

private func bitmap(_ rows: [String], in box: CGRect, context: CGContext,
                    down: Bool = false, color: CGColor, outline: CGFloat = 0, outlineColor: CGColor = clockInk) {
    guard let width = rows.first?.count, width > 0 else { return }
    let pixel = min(box.width / CGFloat(width), box.height / CGFloat(rows.count))
    let left = box.midX - CGFloat(width) * pixel / 2
    let top = box.midY + (down ? -1 : 1) * CGFloat(rows.count) * pixel / 2
    let path = CGMutablePath()
    for (row, line) in rows.enumerated() {
        for (column, bit) in line.enumerated() where bit == "1" {
            let y = down ? top + CGFloat(row) * pixel : top - CGFloat(row + 1) * pixel
            path.addRect(CGRect(x: left + CGFloat(column) * pixel, y: y, width: pixel, height: pixel))
        }
    }
    if outline > 0 {
        context.saveGState()
        context.setStrokeColor(outlineColor)
        context.setLineWidth(outline)
        context.setLineJoin(.round)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }
    context.setFillColor(color)
    context.addPath(path)
    context.fillPath()
}

private let punctuation: [Character: [String]] = [
    ":": ["000", "000", "000", "010", "010", "000", "000", "000", "000", "010", "010", "000", "000", "000"],
    ".": ["000", "000", "000", "000", "000", "000", "000", "000", "000", "000", "000", "010", "010", "000"],
    "%": ["1100001", "1100010", "0000010", "0000100", "0000100", "0001000", "0001000", "0010000", "0010000", "0100011", "0100011", "1000000", "0000000", "0000000"],
    "–": ["00000", "00000", "00000", "00000", "00000", "00000", "01110", "01110", "00000", "00000", "00000", "00000", "00000", "00000"]
]

private let labelGlyphs: [Character: [String]] = [
    "A": ["010", "101", "111", "101", "101"], "C": ["111", "100", "100", "100", "111"],
    "D": ["110", "101", "101", "101", "110"], "I": ["111", "010", "010", "010", "111"],
    "K": ["101", "110", "100", "110", "101"], "M": ["101", "111", "111", "101", "101"],
    "O": ["111", "101", "101", "101", "111"], "P": ["110", "101", "110", "100", "100"],
    "R": ["110", "101", "110", "101", "101"], "S": ["111", "100", "111", "001", "111"],
    "U": ["101", "101", "101", "101", "111"], "T": ["111", "010", "010", "010", "010"],
    "E": ["111", "100", "110", "100", "111"], "N": ["1001", "1101", "1011", "1001", "1001"]
]

private func labelBitmap(_ text: String) -> [String] {
    let letters = text.compactMap { labelGlyphs[$0] }
    return (0..<5).map { line in letters.map { $0[line] }.joined(separator: "0") }
}

private extension ClockArt {
    func number(_ string: String) -> [String] {
        let glyphs = string.compactMap { char in char.wholeNumberValue.flatMap { digits.indices.contains($0) ? digits[$0] : nil } ?? punctuation[char] }
        return (0..<14).map { line in glyphs.map { $0[line] }.joined() }
    }
}

private struct Palette {
    let text: CGColor
    let sunday: CGColor
    let reverse: CGColor
    let outline: CGFloat

    // Unknown wallpaper: outline the light lettering to keep it readable.
    init(ink: ClockInk, dark: Bool?) {
        outline = dark == nil ? 1.15 : 0
        if dark == false {
            text = ink.color
            sunday = ink.accent
            reverse = rim
        } else {
            text = rim
            reverse = ink.color
            switch ink {
            case .sumi: sunday = CGColor(red: 1, green: 0.73, blue: 0.67, alpha: 1)
            case .sakura: sunday = CGColor(red: 1, green: 0.75, blue: 0.84, alpha: 1)
            case .moss: sunday = CGColor(red: 0.78, green: 0.91, blue: 0.67, alpha: 1)
            }
        }
    }

    init(_ settings: ClockSettings) {
        var dark: Bool?
        if settings.backgroundEnabled, settings.backgroundOpacity >= 0.55,
           let color = settings.backgroundColor.usingColorSpace(.sRGB) {
            let luma = color.redComponent * 0.2126 + color.greenComponent * 0.7152 + color.blueComponent * 0.0722
            if luma >= 0.55 { dark = false }
            if luma <= 0.43 { dark = true }
        }
        self.init(ink: settings.ink, dark: dark)
    }

    func draw(_ rows: [String], in box: CGRect, _ ctx: CGContext, sunday isSunday: Bool = false) {
        bitmap(rows, in: box, context: ctx, color: isSunday ? sunday : text, outline: outline, outlineColor: reverse)
    }
}

/// Same artwork on the desktop and in the month browser. A browsed month
/// does not necessarily contain today, and its first day is not a selection.
struct PixelCalendar {
    let art: ClockArt
    let ink: ClockInk
    static let size = CGSize(width: 179, height: 158)

    func draw(_ page: CalendarPage, highlighting today: Int?, dark: Bool, in ctx: CGContext) {
        draw(page, highlighting: today, colors: Palette(ink: ink, dark: dark), in: ctx)
    }

    fileprivate func draw(_ page: CalendarPage, highlighting today: Int?, colors: Palette, in ctx: CGContext) {
        let column: CGFloat = 25.5
        colors.draw(art.words[page.monthName] ?? [], in: CGRect(x: 10, y: 145, width: 108, height: 13), ctx)
        colors.draw(art.number(String(page.year)), in: CGRect(x: 122, y: 144, width: 47, height: 14), ctx)
        let header = CGRect(x: 0.5, y: 120, width: Self.size.width - 1, height: 17)
        if colors.outline > 0 {
            ctx.setStrokeColor(colors.reverse)
            ctx.stroke(header, width: 2.5)
        }
        ctx.setStrokeColor(colors.text)
        ctx.stroke(header, width: 1)
        for (j, label) in weekdays.enumerated() {
            let box = CGRect(x: CGFloat(j) * column + 2, y: 124, width: column - 4, height: 9)
            colors.draw(art.words[label] ?? [], in: box, ctx, sunday: j == 0)
        }
        for day in 1...page.days {
            let cell = page.firstColumn + day - 1
            let box = CGRect(x: CGFloat(cell % 7) * column + 2, y: CGFloat(5 - cell / 7) * 19, width: column - 4, height: 17)
            let digits = art.number(String(day))
            if day == today {
                ctx.setFillColor(colors.text)
                ctx.fill(box)
                bitmap(digits, in: box.insetBy(dx: 2, dy: 2), context: ctx, color: colors.reverse)
            } else {
                colors.draw(digits, in: box.insetBy(dx: 2, dy: 2), ctx, sunday: cell % 7 == 0)
            }
        }
    }
}

struct ClockScene {
    let art: ClockArt
    let settings: ClockSettings
    let reading: ClockReading
    let cast: [Int]
    let metrics: DeskMetrics?
    let hop: CharacterHop?
    let timer: TimerReading?
    let timerHop: CharacterHop?
    private let time: ClockReading.DisplayTime
    private let palette: Palette

    init(art: ClockArt, settings: ClockSettings, reading: ClockReading, cast: [Int], metrics: DeskMetrics? = nil,
         hop: CharacterHop? = nil, timer: TimerReading? = nil, timerHop: CharacterHop? = nil) {
        self.art = art
        self.settings = settings
        self.reading = reading
        self.cast = cast
        self.metrics = metrics
        self.hop = hop
        self.timer = timer
        self.timerHop = timerHop
        time = reading.displayTime(use12Hour: settings.use12Hour)
        palette = Palette(settings)
    }

    private var page: CalendarPage { reading.page }

    private func background(in bounds: CGRect, _ ctx: CGContext) {
        if settings.backgroundEnabled && settings.backgroundOpacity > 0 {
            let color = settings.backgroundColor.withAlphaComponent(settings.backgroundOpacity)
            ctx.setFillColor(color.cgColor)
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 13, cornerHeight: 13, transform: nil))
            ctx.fillPath()
        }
    }

    func draw(in ctx: CGContext, at uptime: TimeInterval, dirtyRect: CGRect = .infinite) {
        let bounds = CGRect(origin: .zero, size: settings.layout.canvas)
        if let timer, dirtyRect.intersects(settings.layout.timerFrame) {
            drawTimer(timer, ctx, uptime)
        }
        // Per-second timer ticks don't need to redraw the calendar or cast.
        guard dirtyRect.intersects(bounds) else { return }
        background(in: bounds, ctx)
        switch settings.layout {
        case .clock:
            digital(x: 5, y: 7, firstSlot: 0, ctx, uptime)
        case .small:
            drawSprite(0, x: 9, y: 8, size: 77, ctx, uptime, sign: dateCard)
            timeCaption(in: CGRect(x: 94, y: 82, width: 151, height: 40), ctx)
            palette.draw(art.words[page.monthName] ?? [], in: CGRect(x: 101, y: 56, width: 94, height: 12), ctx)
            palette.draw(art.number(String(page.day)), in: CGRect(x: 198, y: 55, width: 34, height: 14), ctx)
        case .gang:
            drawSprite(0, x: 9, y: 13, size: 102, ctx, uptime, sign: dateCard)
            calendar(x: 117, y: 28, ctx)
            digital(x: 310, y: 13, firstSlot: 1, ctx, uptime)
        case .desk:
            drawSprite(0, x: 13, y: 247, size: 91, ctx, uptime, sign: dateCard)
            calendar(x: 122, y: 255, ctx)
            drawSprite(1, x: 328, y: 247, size: 91, ctx, uptime, sign: analogCard)
            timeCaption(in: CGRect(x: 337, y: 232, width: 73, height: 13), ctx)
            let readings: [(String, String)] = [
                ("OS", metrics?.osVersion ?? "–"), ("DISK", percent(metrics?.diskPercent)),
                ("CPU", percent(metrics?.cpuPercent)), ("RAM", percent(metrics?.memoryPercent))
            ]
            for (index, reading) in readings.enumerated() {
                let x = CGFloat(12 + index * 104)
                drawSprite(index + 2, x: x, y: 11, size: 96, ctx, uptime) {
                    metricCard(reading, pose: cast[index + 2], $0)
                }
            }
        }
    }

    private func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "–" }

    private func drawSprite(_ slot: Int, x: CGFloat, y: CGFloat, size: CGFloat, digit: Int? = nil,
                            _ ctx: CGContext, _ uptime: TimeInterval,
                            sign: ((CGContext) -> Void)? = nil) {
        let lift = hop?.offset(slot: slot, at: uptime) ?? 0
        let rect = CGRect(x: x, y: y + lift, width: size, height: size * 150 / 68)
        art.sprites[cast[slot]].draw(in: ctx, rect: rect, digit: digit, ink: settings.ink.color, sign: sign)
    }

    private func timeCaption(in box: CGRect, _ ctx: CGContext) {
        let width = time.period == nil ? 0 : box.width * 0.21
        palette.draw(art.number(time.numbers), in: CGRect(x: box.minX, y: box.minY, width: box.width - width, height: box.height), ctx)
        if let period = time.period {
            palette.draw(labelBitmap(period), in: CGRect(x: box.maxX - width, y: box.midY - width / 3,
                                                        width: width, height: width * 2 / 3), ctx)
        }
    }

    private func digital(x: CGFloat, y: CGFloat, firstSlot: Int, _ ctx: CGContext, _ uptime: TimeInterval) {
        for (i, start) in [0, 104, 230, 334].enumerated() {
            drawSprite(firstSlot + i, x: x + CGFloat(start), y: y, size: 102, digit: time.digits[i], ctx, uptime)
        }
        if let period = time.period {
            palette.draw(labelBitmap(period), in: CGRect(x: x + 208, y: y + 88, width: 19, height: 13), ctx)
        }
        for offset in [113, 125] {
            let dot = CGRect(x: x + 215, y: y + CGFloat(offset), width: 5, height: 5)
            let colors = palette
            if colors.outline > 0 {
                ctx.setFillColor(colors.reverse)
                ctx.fill(dot.insetBy(dx: -1, dy: -1))
            }
            ctx.setFillColor(colors.text)
            ctx.fill(dot)
        }
    }

    private var paper: CGRect { CGRect(x: art.inset, y: art.inset, width: 1 - 2 * art.inset, height: 1 - 2 * art.inset) }

    private func drawTimer(_ timer: TimerReading, _ ctx: CGContext, _ uptime: TimeInterval) {
        // Seven legible boards for at most six existing cast members. Never
        // hide the seconds behind the seated characters' legs or tails.
        guard let pose = [3, 2, 4, 5, 0, 6, 1].first(where: { !cast.contains($0) }) else { return }
        let tile = settings.layout.timerFrame
        background(in: tile, ctx)
        let width = min(tile.width - 18, (tile.height - 16) * 68 / 150)
        let height = width * 150 / 68
        let lift = timerHop?.offset(slot: 0, at: uptime) ?? 0
        let rect = CGRect(x: tile.midX - width / 2, y: tile.midY - height / 2 - 2 + lift, width: width, height: height)
        art.sprites[pose].draw(in: ctx, rect: rect, ink: settings.ink.color) { ctx in
            if timer.isDone {
                let heart = ["0110110", "1111111", "1111111", "0111110", "0011100", "0001000"]
                bitmap(heart, in: CGRect(x: 0.29, y: pose == 1 ? 0.26 : 0.17, width: 0.42, height: 0.33), context: ctx,
                       down: true, color: settings.ink.accent)
                bitmap(labelBitmap("DONE"), in: CGRect(x: paper.minX, y: 0.61, width: paper.width, height: 0.22),
                       context: ctx, down: true, color: settings.ink.color)
            } else {
                metricCard(("TIMER", timer.status), pose: pose, ctx)
            }
        }
    }

    private func dateCard(_ ctx: CGContext) {
        bitmap(art.words[weekdays[page.weekday]] ?? [], in: CGRect(x: paper.minX, y: 0.13, width: paper.width, height: 0.24), context: ctx, down: true, color: settings.ink.color)
        bitmap(art.number(String(format: "%02d", page.day)), in: CGRect(x: paper.minX, y: 0.42, width: paper.width, height: 0.46), context: ctx, down: true, color: settings.ink.color)
    }

    private func metricCard(_ reading: (String, String), pose: Int, _ ctx: CGContext) {
        // Fit the heading between the locks of hair on pose 0 and below the
        // hanging cords on pose 1. The original overlays still draw last.
        let margin = pose == 0 ? 0.21 : paper.minX
        let title = CGRect(x: margin, y: pose == 1 ? 0.28 : 0.15, width: 1 - 2 * margin, height: 0.19)
        let top = title.maxY + 0.06
        let value = CGRect(x: paper.minX, y: top, width: paper.width, height: 0.88 - top)
        bitmap(labelBitmap(reading.0), in: title, context: ctx, down: true, color: settings.ink.color)
        bitmap(art.number(reading.1), in: value, context: ctx, down: true, color: settings.ink.color)
    }

    private func analogCard(_ ctx: CGContext) {
        func hand(_ theta: CGFloat, from inner: CGFloat, to outer: CGFloat, width: CGFloat) {
            ctx.setStrokeColor(settings.ink.color)
            ctx.setLineWidth(width)
            ctx.move(to: CGPoint(x: 0.5 + sin(theta) * inner, y: 0.5 - cos(theta) * inner))
            ctx.addLine(to: CGPoint(x: 0.5 + sin(theta) * outer, y: 0.5 - cos(theta) * outer))
            ctx.strokePath()
        }
        for tick in 0..<12 {
            hand(CGFloat(tick) * .pi / 6, from: tick % 3 == 0 ? 0.30 : 0.33, to: 0.375, width: 0.027)
        }
        let minute = reading.dialMinute % 60
        hand(CGFloat(reading.dialMinute) * .pi / 360, from: 0, to: 0.21, width: 0.033)
        hand(CGFloat(minute) * .pi / 30, from: 0, to: 0.29, width: 0.024)
        ctx.setFillColor(settings.ink.color)
        ctx.fillEllipse(in: CGRect(x: 0.47, y: 0.47, width: 0.06, height: 0.06))
    }

    private func calendar(x: CGFloat, y: CGFloat, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        PixelCalendar(art: art, ink: settings.ink).draw(page, highlighting: page.day, colors: palette, in: ctx)
        ctx.restoreGState()
    }
}

@MainActor
final class ClockFace: NSView {
    let art: ClockArt
    private var settings: ClockSettings
    private var casts: SavedCasts
    private var reading = ClockReading(Date())
    private var metrics: DeskMetrics?
    private var hop: CharacterHop?
    private var timer: TimerReading?
    private(set) var timerHop: CharacterHop?
    private var animationTimer: Timer?
    var preferredSize: CGSize { settings.layout.canvas(includingTimer: timer != nil) }
    var reduceMotion = false {
        didSet { if reduceMotion { stopAnimation() } }
    }

    init(art: ClockArt, settings: ClockSettings, defaults: UserDefaults) {
        self.art = art
        self.settings = settings
        casts = SavedCasts(defaults: defaults, poseCount: art.sprites.count)
        super.init(frame: CGRect(origin: .zero, size: settings.layout.canvas))
        setAccessibilityElement(true)
        updateAccessibility()
    }

    required init?(coder: NSCoder) { nil }

    func apply(_ value: ClockSettings) {
        if settings.layout != value.layout || !value.motion { stopAnimation() }
        settings = value
        updateAccessibility()
        needsDisplay = true
    }

    func updateTime(_ now: Date, animated: Bool) {
        let next = ClockReading(now)
        let changed = next.changedSlots(since: reading, in: settings.layout, use12Hour: settings.use12Hour)
        reading = next
        if animated { startAnimation(on: changed, stagger: CharacterHop.rolloverStagger) }
        updateAccessibility()
        needsDisplay = true
    }

    func updateMetrics(_ value: DeskMetrics?) {
        guard metrics != value else { return }
        metrics = value
        updateAccessibility()
        needsDisplay = true
    }

    func updateTimer(_ value: TimerReading?, animated: Bool) {
        guard value != timer else { return }
        let resized = (timer == nil) != (value == nil)
        let completed = timer?.isDone == false && value?.isDone == true
        timer = value
        if value?.isDone != true { timerHop = nil }
        if completed && animated { startAnimation(on: [0], stagger: 0, forTimer: true) }
        updateAccessibility()
        if resized {
            needsDisplay = true
        } else {
            let tile = settings.layout.timerFrame
            let scale = CGAffineTransform(scaleX: bounds.width / preferredSize.width, y: bounds.height / preferredSize.height)
            setNeedsDisplay(tile.applying(scale).integral)
        }
    }

    private func updateAccessibility() {
        var label = "\(settings.layout.title), \(reading.displayTime(use12Hour: settings.use12Hour).label)"
        if let timer { label += ", " + timer.description }
        if settings.layout == .desk, let metrics {
            func spoken(_ value: Int?) -> String { value.map { "\($0) percent" } ?? "unavailable" }
            label += ", macOS \(metrics.osVersion), disk \(spoken(metrics.diskPercent)), CPU \(spoken(metrics.cpuPercent)), RAM \(spoken(metrics.memoryPercent))"
        }
        setAccessibilityLabel(label)
    }

    func shuffle(animated: Bool) {
        let layout = settings.layout
        casts.shuffle(layout)
        if animated { startAnimation(on: Array(casts[layout].indices), stagger: CharacterHop.shuffleStagger) }
        needsDisplay = true
    }

    private func startAnimation(on slots: [Int], stagger: TimeInterval, forTimer: Bool = false) {
        guard !slots.isEmpty, settings.motion, !reduceMotion else { return }
        let animation = CharacterHop(slots: slots, start: ProcessInfo.processInfo.systemUptime, stagger: stagger)
        // A minute rollover and a countdown can finish on the same frame.
        if forTimer { timerHop = animation } else { hop = animation }
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(animateFrame(_:)), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    @objc private func animateFrame(_ timer: Timer) {
        let now = ProcessInfo.processInfo.systemUptime
        if hop?.finished(at: now) == true { hop = nil }
        if timerHop?.finished(at: now) == true { timerHop = nil }
        if hop == nil && timerHop == nil { stopAnimation() }
        needsDisplay = true
    }

    func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
        if hop != nil || timerHop != nil { needsDisplay = true }
        hop = nil
        timerHop = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, bounds.width > 0, bounds.height > 0 else { return }
        context.clear(dirtyRect)
        context.saveGState()
        let scale = CGAffineTransform(scaleX: bounds.width / preferredSize.width, y: bounds.height / preferredSize.height)
        context.concatenate(scale)
        ClockScene(art: art, settings: settings, reading: reading, cast: casts[settings.layout], metrics: metrics,
                   hop: hop, timer: timer, timerHop: timerHop)
            .draw(in: context, at: ProcessInfo.processInfo.systemUptime, dirtyRect: dirtyRect.applying(scale.inverted()))
        context.restoreGState()
    }
}
