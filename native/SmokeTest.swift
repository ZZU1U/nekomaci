import AppKit

@MainActor
func descendants<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
    ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { descendants(type, in: $0) }
}

@MainActor
func verifyArrangement(window: DesktopWindow) throws {
    try verifyDesktopPlacement()
    guard ArrangeControls.scaleChoices == DesktopScale.allCases.map(\.rawValue) else {
        throw PrototypeError("The Arrange panel and desktop renderer disagree about available sizes.")
    }
    let original = DesktopPlacement(displayID: "test-external", x: 0.4, y: 1, scale: .standard)
    let changed = DesktopPlacement(x: 0.5, y: 0.5, scale: .large)
    var session = ArrangeSession(home: original)
    session.begin()
    guard !session.update(changed), session.current == changed, session.home == original,
          !session.end(save: false), session.current == original, !session.isEditing else {
        throw PrototypeError("Cancelling arrangement did not restore the saved home.")
    }
    session.begin()
    _ = session.update(changed)
    guard session.end(save: true), session.home == changed, !session.isEditing else {
        throw PrototypeError("Finishing arrangement did not commit the new home.")
    }
    session.begin()
    guard !session.end(save: true) else { throw PrototypeError("An unchanged arrangement tried to overwrite the saved home.") }

    let desktop = window.level
    guard window.ignoresMouseEvents, !window.isOpaque, !window.canBecomeKey,
          window.collectionBehavior.contains([.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]),
          desktop.rawValue > Int(CGWindowLevelForKey(.desktopWindow)),
          desktop.rawValue < Int(CGWindowLevelForKey(.desktopIconWindow)) else {
        throw PrototypeError("The desktop window is not configured as a passive clock.")
    }
    window.setArranging(true)
    let arrangingReceivesClicks = !window.ignoresMouseEvents && window.level == .floating && !window.canBecomeKey
    window.setArranging(false)
    guard arrangingReceivesClicks, window.ignoresMouseEvents, window.level == desktop,
          window.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenNone]) else {
        throw PrototypeError("Arrange mode did not restore the click-through desktop window.")
    }

    // Test the placement math on actual connected display geometry as well
    // as synthetic screens. No windows are ordered in or moved for this check.
    let screens = PlacementScreen.connected()
    for screen in screens where screen.visibleFrame.width > 0 && screen.visibleFrame.height > 0 {
        let home = DesktopPlacement(displayID: screen.id, x: 1, y: 1, scale: .extraLarge)
        for layout in ClockLayout.allCases {
            let frame = home.frame(for: layout.canvas(includingTimer: true), on: screen)
            guard !frame.isEmpty, screen.visibleFrame.contains(frame), home.resolvedScreen(in: screens) == screen else {
                throw PrototypeError("A timer layout didn't fit the connected display.")
            }
        }
    }
    print("Checked offscreen placement against \(screens.count) connected display(s).")

    var changedDisplay: String?
    var changedScale: Double?
    var finished: Bool?
    let panel = ArrangeControls(onDisplay: { changedDisplay = $0 }, onScale: { changedScale = $0 }, onFinish: { finished = $0 })
    panel.sync(displays: [(id: "test-external", name: "Test Monitor")], homeID: "offline", fallbackName: "Test Monitor", scale: 1)
    guard let content = panel.window?.contentView, changedDisplay == nil, changedScale == nil, finished == nil else {
        throw PrototypeError("Refreshing the Arrange panel overwrote the current placement.")
    }
    let popups = descendants(NSPopUpButton.self, in: content)
    guard let display = popups.first(where: { $0.itemTitles.contains("Test Monitor") }),
          let offline = display.itemArray.first(where: { $0.representedObject as? String == "offline" }), !offline.isEnabled,
          let size = popups.first(where: { $0.itemTitles.contains(where: { $0.contains("150%") }) }),
          let sizeChoice = size.itemTitles.first(where: { $0.contains("150%") }),
          let done = descendants(NSButton.self, in: content).first(where: { $0.title == "Done" }) else {
        throw PrototypeError("The Arrange panel is missing its display, size, or Done control.")
    }
    display.selectItem(withTitle: "Test Monitor")
    _ = display.sendAction(display.action, to: display.target)
    size.selectItem(withTitle: sizeChoice)
    _ = size.sendAction(size.action, to: size.target)
    _ = done.sendAction(done.action, to: done.target)
    guard changedDisplay == "test-external", changedScale == 1.5, finished == true else {
        throw PrototypeError("The Arrange controls did not apply the requested changes.")
    }
    var closeResult: Bool?
    let closingPanel = ArrangeControls(onDisplay: { _ in }, onScale: { _ in }, onFinish: { closeResult = $0 })
    closingPanel.dismiss()
    guard closeResult == nil else { throw PrototypeError("Dismissing the Arrange panel sent a cancellation.") }
    closingPanel.window?.close()
    guard closeResult == false else { throw PrototypeError("Closing the Arrange panel did not cancel its draft.") }
}

@MainActor
func verifyTimerGirl(art: ClockArt) throws {
    let suite = "local.nekomaci.timer-test.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { throw PrototypeError("No isolated timer test preferences.") }
    defer { defaults.removePersistentDomain(forName: suite) }
    let face = ClockFace(art: art, settings: ClockSettings(), defaults: defaults)
    defer { face.stopAnimation() }
    let original = face.preferredSize
    var now = ContinuousClock.now
    var completions = 0
    let menu = NSMenu(), status = NSButton(frame: .zero)
    TimerGirl.show(nil, on: status)
    guard status.title == "Neko", status.imagePosition == .noImage else {
        throw PrototypeError("The menu bar lost its fallback label without a cat icon.")
    }
    status.image = NSImage(size: NSSize(width: 16, height: 16))
    TimerGirl.show(nil, on: status)
    guard status.imagePosition == .imageOnly, status.title.isEmpty else {
        throw PrototypeError("The idle menu bar did not show just the cat icon.")
    }
    let timer = TimerGirl(now: { now }) { reading in
        if reading?.isDone == true { completions += 1 }
        face.updateTimer(reading, animated: true)
        TimerGirl.show(reading, on: status)
    }
    defer { timer.suspend() }
    timer.add(to: menu)
    guard let presets = menu.item(at: 0)?.submenu, presets.items.map(\.tag) == [5, 15, 25],
          let clear = menu.item(at: 1), clear.isHidden else {
        throw PrototypeError("Timer presets or initial cancel state missing.")
    }
    func select(_ item: NSMenuItem?) throws {
        guard let item, let action = item.action, NSApp.sendAction(action, to: item.target, from: item) else {
            throw PrototypeError("Could not trigger a timer menu action.")
        }
    }
    for minutes in [15, 25, 5] {
        try select(presets.item(withTag: minutes))
        guard timer.reading?.seconds == minutes * 60, timer.isTicking, face.timerHop == nil,
              face.preferredSize.width > original.width, !clear.isHidden, clear.title == "Cancel Timer" else {
            throw PrototypeError("Starting or replacing a timer did not update the sign and menu.")
        }
    }
    now += .milliseconds(1_100)
    timer.refresh()
    guard status.title == "04:59", status.imagePosition == .imageLeading, face.timerHop == nil else {
        throw PrototypeError("The timer tick did not update quietly alongside the menu-bar icon.")
    }
    timer.suspend()
    guard !timer.isTicking else { throw PrototypeError("The timer kept ticking during sleep.") }
    now += .seconds(310)
    timer.refresh()
    timer.refresh()
    guard status.title == "Done", clear.title == "Dismiss Timer", !timer.isTicking, completions == 1,
          face.timerHop?.slots == [0] else { throw PrototypeError("A sleeping timer did not finish exactly once.") }
    try select(clear)
    guard timer.reading == nil, !timer.isTicking, face.timerHop == nil, face.preferredSize == original else {
        throw PrototypeError("Dismissing Timer Girl did not restore the clock.")
    }
    guard clear.isHidden, status.title.isEmpty, status.imagePosition == .imageOnly else {
        throw PrototypeError("Dismissing Timer Girl did not restore the idle menu bar.")
    }
    face.reduceMotion = true
    try select(presets.item(at: 0))
    now += .seconds(300)
    timer.refresh()
    guard status.title == "Done", face.timerHop == nil else { throw PrototypeError("Timer ignored Reduce Motion.") }
    try select(presets.item(at: 1))
    try select(clear)
    now += .seconds(901)
    timer.refresh()
    guard timer.reading == nil, !timer.isTicking, completions == 2 else { throw PrototypeError("A cancelled timer fired.") }
}

private func raster(_ width: Int, _ height: Int) throws -> CGContext {
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                              bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo) else {
        throw PrototypeError("Cannot allocate a smoke-test bitmap.")
    }
    return ctx
}

private func writePNG(_ ctx: CGContext, to path: String) throws {
    guard let image = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw PrototypeError("Cannot encode the preview at \(path).")
    }
    try png.write(to: URL(fileURLWithPath: path), options: .atomic)
}

@MainActor
func verifyScenes(art: ClockArt, preview: String?, settingsPreview: String?) throws {
    let suite = "local.nekomaci.smoke-test.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { throw PrototypeError("Could not create isolated test preferences.") }
    defer { defaults.removePersistentDomain(forName: suite) }
    var settings = ClockSettings(defaults: defaults)
    guard settings.layout == .clock, settings.motion, !settings.backgroundEnabled else {
        throw PrototypeError("The prototype no longer defaults to the unbacked digital clock.")
    }
    settings.layout = .desk
    settings.motion = false
    settings.backgroundEnabled = true
    settings.backgroundOpacity = 0.43
    settings.backgroundColor = NSColor(srgbRed: 0.16, green: 0.34, blue: 0.58, alpha: 1)
    settings.save(to: defaults)
    let restored = ClockSettings(defaults: defaults)
    let color = restored.backgroundColor.usingColorSpace(.sRGB)
    guard restored.layout == .desk, !restored.motion, restored.backgroundEnabled,
          abs(restored.backgroundOpacity - 0.43) < 0.001, abs((color?.blueComponent ?? 0) - 0.58) < 0.001 else {
        throw PrototypeError("The native settings did not round-trip.")
    }
    var changed: ClockSettings?
    let panel = ClockSettingsWindow(settings: ClockSettings()) { changed = $0 }
    guard let content = panel.window?.contentView,
          let layout = descendants(NSPopUpButton.self, in: content).first(where: { $0.itemTitles.contains(ClockLayout.gang.title) }),
          let checkbox = descendants(NSButton.self, in: content).first(where: { $0.title == "Background" }),
          let colorWell = descendants(NSColorWell.self, in: content).first,
          let opacity = descendants(NSSlider.self, in: content).first, !colorWell.isEnabled, !opacity.isEnabled else {
        throw PrototypeError("The native background controls didn't start disabled.")
    }
    checkbox.state = .on
    _ = checkbox.sendAction(checkbox.action, to: checkbox.target)
    opacity.doubleValue = 0.27
    _ = opacity.sendAction(opacity.action, to: opacity.target)
    layout.selectItem(withTitle: ClockLayout.gang.title)
    _ = layout.sendAction(layout.action, to: layout.target)
    guard colorWell.isEnabled, opacity.isEnabled, changed?.backgroundEnabled == true, changed?.layout == .gang,
          abs((changed?.backgroundOpacity ?? 0) - 0.27) < 0.001 else {
        throw PrototypeError("The native settings controls didn't send live updates.")
    }
    content.layoutSubtreeIfNeeded()
    for control in descendants(NSControl.self, in: content) where !control.isHiddenOrHasHiddenAncestor {
        let frame = control.convert(control.bounds, to: content)
        guard !frame.isEmpty, content.bounds.contains(frame) else {
            throw PrototypeError("A settings control doesn't fit: \(control.className) at \(frame).")
        }
    }
    if let path = settingsPreview {
        var sample = ClockSettings()
        sample.ink = .sakura
        sample.layout = .gang
        sample.use12Hour = true
        sample.backgroundEnabled = true
        panel.sync(sample)
        content.layoutSubtreeIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            throw PrototypeError("Cannot render the settings preview.")
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        // The content view is transparent: the real window paints behind it.
        guard let image = rep.cgImage else { throw PrototypeError("Cannot read the settings preview.") }
        let ctx = try raster(image.width, image.height)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.fill(bounds)
        ctx.draw(image, in: bounds)
        try writePNG(ctx, to: path)
    }

    let zone = TimeZone(secondsFromGMT: 0)!
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = zone
    let leap = utc.date(from: DateComponents(year: 2028, month: 2, day: 29, hour: 12))!
    let page = CalendarPage(leap, zone: zone)
    guard page.firstColumn == 2, page.days == 29, page.day == 29 else {
        throw PrototypeError("The Sunday-first leap-day grid was incorrect.")
    }
    func reading(_ minutesAfterNoon: Int) -> ClockReading {
        ClockReading(leap.addingTimeInterval(Double(minutesAfterNoon) * 60), zone: zone)
    }
    let ordinary = reading(32), previous = reading(31)
    let rollover = reading(40).changedSlots(since: reading(39), in: .clock)
    let midnight = reading(720), beforeMidnight = reading(719)
    guard midnight.displayTime(use12Hour: true).label == "12:00 AM",
          midnight.displayTime(use12Hour: false).label == "00:00",
          reading(0).displayTime(use12Hour: true).label == "12:00 PM",
          reading(61).displayTime(use12Hour: true).label == "01:01 PM",
          reading(61).displayTime(use12Hour: false).label == "13:01",
          midnight.changedSlots(since: beforeMidnight, in: .clock, use12Hour: true) == [1, 2, 3],
          reading(0).changedSlots(since: reading(-720), in: .clock, use12Hour: true).isEmpty else {
        throw PrototypeError("The displayed hour, period, or changed-card hops were wrong in 12-hour mode.")
    }
    guard ordinary.changedSlots(since: previous, in: .clock) == [3],
          ordinary.changedSlots(since: previous, in: .gang) == [4],
          ordinary.changedSlots(since: previous, in: .small).isEmpty,
          ordinary.changedSlots(since: previous, in: .desk) == [1],
          rollover == [2, 3],
          midnight.changedSlots(since: beforeMidnight, in: .clock) == [0, 1, 2, 3],
          midnight.changedSlots(since: beforeMidnight, in: .gang) == [0, 1, 2, 3, 4],
          midnight.changedSlots(since: beforeMidnight, in: .small) == [0],
          midnight.changedSlots(since: beforeMidnight, in: .desk) == [0, 1],
          reading(0).changedSlots(since: reading(-720), in: .desk).isEmpty,
          ClockReading(leap, zone: TimeZone(secondsFromGMT: 3600)!).changedSlots(since: reading(0), in: .clock) == [1] else {
        throw PrototypeError("A time update selected the wrong character cards to animate.")
    }
    let shuffle = CharacterHop(slots: Array(0..<6), start: 10, stagger: CharacterHop.shuffleStagger)
    let minute = CharacterHop(slots: rollover, start: 10, stagger: CharacterHop.rolloverStagger)
    guard shuffle.offset(slot: 0, at: 10.02) > 0, shuffle.offset(slot: 1, at: 10.02) == 0,
          !shuffle.finished(at: 10.5), shuffle.finished(at: 11),
          minute.offset(slot: 2, at: 10.08) > 0, minute.offset(slot: 3, at: 10.08) == 0,
          minute.offset(slot: 3, at: 10.18) > 0,
          minute.offset(slot: 0, at: 10.18) == 0, minute.offset(slot: 1, at: 10.18) == 0,
          !minute.finished(at: 10.49), minute.finished(at: 10.60) else {
        throw PrototypeError("The changed cards did not hop in sequence.")
    }

    let metricFailures = deskMetricsVerificationFailures()
    if !metricFailures.isEmpty {
        throw PrototypeError(metricFailures.joined(separator: " "))
    }
    // Sample values are used only for the test artwork, never on the desktop.
    let examples = DeskMetrics(cpuPercent: 12, memoryPercent: 42, diskPercent: 27, osVersion: "15.0")

    func alpha(_ ctx: CGContext, x: Int, y: Int) -> Int {
        let row = (ctx.height - 1 - y) * ctx.bytesPerRow
        return Int(ctx.data!.load(fromByteOffset: row + x * 4 + 3, as: UInt8.self))
    }
    // On February 29, 2028, the leap day is in the fifth row, Tuesday.
    // A previous/next page must not invert the same numbered day by mistake.
    let calendarArt = PixelCalendar(art: art, ink: .moss)
    for dark in [false, true] {
        let grid = try raster(Int(PixelCalendar.size.width), Int(PixelCalendar.size.height))
        calendarArt.draw(page, highlighting: nil, dark: dark, in: grid)
        guard alpha(grid, x: 54, y: 20) == 0 else { throw PrototypeError("A browsed month marked a false today.") }
        calendarArt.draw(page, highlighting: 29, dark: dark, in: grid)
        guard alpha(grid, x: 54, y: 20) >= 235 else { throw PrototypeError("The calendar did not mark today.") }
    }
    let casts = SavedCasts(defaults: defaults, poseCount: art.sprites.count)
    let sampleReading = reading(156)
    let placements: [ClockLayout: CGPoint] = [.clock: CGPoint(x: 83, y: 236), .gang: CGPoint(x: 103, y: 511),
                                               .small: CGPoint(x: 126, y: 20), .desk: CGPoint(x: 628, y: 20)]
    let sheet = try preview.map { _ in try raster(1090, 790) }
    if let sheet {
        sheet.setFillColor(NSColor(srgbRed: 0.32, green: 0.35, blue: 0.41, alpha: 1).cgColor)
        sheet.fill(CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height))
    }
    for layout in ClockLayout.allCases {
        var choice = ClockSettings()
        choice.layout = layout
        let w = Int(layout.canvas.width), h = Int(layout.canvas.height)
        let clear = try raster(w, h), card = try raster(w, h)
        let pose = casts[layout]
        ClockScene(art: art, settings: choice, reading: sampleReading, cast: pose, metrics: examples).draw(in: clear, at: 0)
        choice.backgroundEnabled = true
        choice.backgroundOpacity = 0.5
        ClockScene(art: art, settings: choice, reading: sampleReading, cast: pose, metrics: examples).draw(in: card, at: 0)
        let nonempty = (0..<h).contains { y in (0..<w).contains { x in alpha(clear, x: x, y: y) == 255 } }
        guard nonempty, alpha(clear, x: w / 2, y: 3) == 0,
              (126...129).contains(alpha(card, x: w / 2, y: 3)) else {
            throw PrototypeError("The \(layout.title) compositing or background opacity was incorrect.")
        }
        let tile = layout.timerFrame
        let expanded = try raster(Int(tile.maxX), h)
        let countdown = TimerReading(seconds: 12 * 60 + 34)
        choice.backgroundEnabled = false
        choice.use12Hour = true
        choice.ink = .sakura
        ClockScene(art: art, settings: choice, reading: sampleReading, cast: pose, metrics: examples, timer: countdown)
            .draw(in: expanded, at: 0, dirtyRect: tile)
        let hasTimerArt = (0..<Int(tile.height)).contains { y in
            (Int(tile.minX)..<Int(tile.maxX)).contains { x in alpha(expanded, x: x, y: y) == 255 }
        }
        let drewClock = (0..<h).contains { y in (0..<w).contains { x in alpha(expanded, x: x, y: y) != 0 } }
        guard hasTimerArt, !drewClock else {
            throw PrototypeError("A timer tick failed to draw its own tile independently of \(layout.title).")
        }
        if let sheet, let at = placements[layout] {
            // Example saved shuffles keep each of the small numeric signs
            // visible in the preview. The tests above use the original casts.
            let sampleCast = layout == .desk ? [4, 2, 3, 0, 5, 6] : layout == .clock ? [1, 4, 2, 0] : pose
            choice.ink = layout == .gang ? .sakura : layout == .desk ? .moss : .sumi
            choice.use12Hour = layout != .clock
            choice.backgroundEnabled = layout == .gang || layout == .desk
            choice.backgroundOpacity = 0.7
            if layout == .desk { choice.backgroundColor = NSColor(srgbRed: 0.20, green: 0.30, blue: 0.39, alpha: 1) }
            let timer: TimerReading? = layout == .gang ? countdown : layout == .small ? TimerReading(seconds: 0) : nil
            sheet.saveGState()
            sheet.translateBy(x: at.x, y: at.y)
            ClockScene(art: art, settings: choice, reading: sampleReading, cast: sampleCast, metrics: examples, timer: timer)
                .draw(in: sheet, at: 0)
            sheet.restoreGState()
        }
    }
    if let preview, let sheet { try writePNG(sheet, to: preview) }
}
