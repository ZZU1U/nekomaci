import AppKit

// MARK: - Layouts

/// The four arrangements the native app can draw. The order here is also the
/// order of the arrangement menu and the settings pop-up.
enum ClockLayout: String, CaseIterable {
    case gang
    case clock
    case small
    case desk

    var title: String {
        switch self {
        case .gang: return "The Whole Gang"
        case .clock: return "Just the Time"
        case .small: return "A Little Companion"
        case .desk: return "Classic Desk"
        }
    }
}

// MARK: - Ink

/// The three ink palettes shared with the browser studio's `PALETTES`
/// (`uebersicht-widgets/lib/companion/core.js`). Ink colors the sign and date
/// lettering; the accent marks today and highlights.
enum ClockInk: String, CaseIterable, Equatable {
    case sumi
    case sakura
    case moss

    var title: String {
        switch self {
        case .sumi: return "Sumi"
        case .sakura: return "Sakura"
        case .moss: return "Moss"
        }
    }

    /// The palette's opaque sRGB `ink` value from the studio.
    var color: CGColor {
        switch self {
        case .sumi: return Self.srgb(0x454344)
        case .sakura: return Self.srgb(0x784953)
        case .moss: return Self.srgb(0x465c48)
        }
    }

    /// The palette's opaque sRGB `accent` value from the studio.
    var accent: CGColor {
        switch self {
        case .sumi: return Self.srgb(0xaa4c41)
        case .sakura: return Self.srgb(0xb7647b)
        case .moss: return Self.srgb(0x647853)
        }
    }

    private static func srgb(_ hex: UInt32) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}

// MARK: - Preferences

/// The small, plain preference model shared by the desktop clock and its
/// settings window. It deliberately contains no app storage: the caller passes
/// the same `UserDefaults` suite to `init(defaults:)` and `save(to:)`.
struct ClockSettings {
    /// Versionless, simple names in the same spirit as the prototype's
    /// existing `clockCorner` key. Colors are stored as normalized sRGB
    /// channels so no NSColor archive is involved.
    fileprivate enum Key {
        static let layout = "clockLayout"
        static let motion = "clockMotion"
        static let backgroundEnabled = "clockBackgroundEnabled"
        static let backgroundRed = "clockBackgroundRed"
        static let backgroundGreen = "clockBackgroundGreen"
        static let backgroundBlue = "clockBackgroundBlue"
        static let backgroundOpacity = "clockBackgroundOpacity"
        static let ink = "clockInk"
        static let use12Hour = "clockUse12Hour"
    }

    /// A dark warm neutral close to the ink used by the artwork. The scene
    /// renderer gives its calendar and small type a light rim, so a dark
    /// backdrop keeps those outlines readable while the white paper cards pop.
    private static let defaultBackgroundColor = NSColor(srgbRed: 0.231, green: 0.225, blue: 0.227, alpha: 1)
    private static let defaultOpacity = 0.6

    var layout: ClockLayout
    var motion: Bool
    var backgroundEnabled: Bool
    var backgroundColor: NSColor
    var backgroundOpacity: Double
    var ink: ClockInk
    var use12Hour: Bool

    init() {
        layout = .clock
        motion = true
        backgroundEnabled = false
        backgroundColor = Self.defaultBackgroundColor
        backgroundOpacity = Self.defaultOpacity
        ink = .sumi
        use12Hour = false
    }

    init(defaults: UserDefaults) {
        layout = ClockLayout(rawValue: defaults.string(forKey: Key.layout) ?? "") ?? .clock
        motion = Self.bool(defaults, Key.motion, fallback: true)
        backgroundEnabled = Self.bool(defaults, Key.backgroundEnabled, fallback: false)
        backgroundColor = Self.color(defaults)
        backgroundOpacity = Self.opacity(defaults)
        ink = Self.storedInk(defaults)
        use12Hour = Self.bool(defaults, Key.use12Hour, fallback: false)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(layout.rawValue, forKey: Key.layout)
        defaults.set(motion, forKey: Key.motion)
        defaults.set(backgroundEnabled, forKey: Key.backgroundEnabled)

        let color = Self.normalizedColor(backgroundColor)
        defaults.set(Double(color.redComponent), forKey: Key.backgroundRed)
        defaults.set(Double(color.greenComponent), forKey: Key.backgroundGreen)
        defaults.set(Double(color.blueComponent), forKey: Key.backgroundBlue)
        defaults.set(Self.clampedOpacity(backgroundOpacity), forKey: Key.backgroundOpacity)
        defaults.set(ink.rawValue, forKey: Key.ink)
        defaults.set(use12Hour, forKey: Key.use12Hour)
    }

    // MARK: Loading helpers

    private static func bool(_ defaults: UserDefaults, _ key: String, fallback: Bool) -> Bool {
        guard let object = defaults.object(forKey: key) else { return fallback }
        if let value = object as? Bool { return value }
        if let number = object as? NSNumber { return number.boolValue }
        return fallback
    }

    /// Unknown, mistyped, or differently cased ink names fall back to Sumi
    /// rather than letting a stale preference prevent the clock from opening.
    private static func storedInk(_ defaults: UserDefaults) -> ClockInk {
        guard let raw = defaults.object(forKey: Key.ink) as? String,
              let value = ClockInk(rawValue: raw) else { return .sumi }
        return value
    }

    private static func color(_ defaults: UserDefaults) -> NSColor {
        let fallback = defaultBackgroundColor.usingColorSpace(.sRGB) ?? defaultBackgroundColor
        let red = component(defaults, Key.backgroundRed, fallback: Double(fallback.redComponent))
        let green = component(defaults, Key.backgroundGreen, fallback: Double(fallback.greenComponent))
        let blue = component(defaults, Key.backgroundBlue, fallback: Double(fallback.blueComponent))
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    private static func component(_ defaults: UserDefaults, _ key: String, fallback: Double) -> Double {
        guard let number = defaults.object(forKey: key) as? NSNumber else { return fallback }
        let value = number.doubleValue
        guard value.isFinite else { return fallback }
        return min(max(value, 0), 1)
    }

    private static func opacity(_ defaults: UserDefaults) -> Double {
        guard let number = defaults.object(forKey: Key.backgroundOpacity) as? NSNumber else {
            return defaultOpacity
        }
        let value = number.doubleValue
        guard value.isFinite else { return defaultOpacity }
        return min(max(value, 0), 1)
    }

    // MARK: Color / opacity normalization

    /// Returns an opaque sRGB color. Pattern colors and non-finite channels
    /// fall back to the default; individual channels are clamped to 0...1.
    fileprivate static func normalizedColor(_ color: NSColor) -> NSColor {
        guard let srgb = color.usingColorSpace(.sRGB),
              srgb.redComponent.isFinite, srgb.greenComponent.isFinite, srgb.blueComponent.isFinite
        else { return defaultBackgroundColor }
        return NSColor(srgbRed: clamped(srgb.redComponent),
                       green: clamped(srgb.greenComponent),
                       blue: clamped(srgb.blueComponent),
                       alpha: 1)
    }

    fileprivate static func clampedOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultOpacity }
        return min(max(value, 0), 1)
    }

    private static func clamped(_ value: CGFloat) -> Double {
        min(max(Double(value), 0), 1)
    }
}

// MARK: - Settings window

/// A small native settings window. The controller owns the window but never
/// opens it on its own; the app decides when to activate and show it.
@MainActor
final class ClockSettingsWindow: NSWindowController {
    private var settings: ClockSettings
    private let onChange: (ClockSettings) -> Void

    private let layoutPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let motionCheckbox = NSButton(checkboxWithTitle: "Hop", target: nil, action: nil)
    private let backgroundCheckbox = NSButton(checkboxWithTitle: "Background", target: nil, action: nil)
    private let colorWell = NSColorWell(frame: .zero)
    private let opacitySlider = NSSlider(value: 0.6, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let percentLabel = NSTextField(labelWithString: "60%")
    private let twelveHourCheckbox = NSButton(checkboxWithTitle: "Use 12-hour clock", target: nil, action: nil)
    private var inkButtons: [NSButton] = []

    /// Guards programmatic control updates (and the shared color panel's
    /// programmatic color) so they can never loop back into `onChange`.
    private var isSyncing = false

    init(settings: ClockSettings, onChange: @escaping (ClockSettings) -> Void) {
        self.settings = settings
        self.onChange = onChange

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 208),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Nekomaci Settings"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.center()

        super.init(window: window)

        configureColorPanel()
        buildContent()
        if let content = window.contentView {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(NSSize(width: max(400, content.fittingSize.width), height: content.fittingSize.height))
            window.center()
        }
        applyControls(settings)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Refreshes every control from values the app applied elsewhere. This
    /// never calls the change handler.
    public func sync(_ settings: ClockSettings) {
        var value = settings
        value.backgroundColor = ClockSettings.normalizedColor(settings.backgroundColor)
        value.backgroundOpacity = ClockSettings.clampedOpacity(settings.backgroundOpacity)
        self.settings = value

        isSyncing = true
        defer { isSyncing = false }

        applyControls(value)

        let panel = NSColorPanel.shared
        if value.backgroundEnabled {
            if panel.isVisible {
                panel.color = value.backgroundColor
            }
        } else if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    // MARK: Building the window

    private func buildContent() {
        guard let window else { return }

        let content = NSView()
        window.contentView = content

        let arrangementLabel = formLabel("Arrangement")
        let inkLabel = formLabel("Ink")
        let colorLabel = formLabel("Color")

        layoutPopUp.addItems(withTitles: ClockLayout.allCases.map(\.title))
        layoutPopUp.target = self
        layoutPopUp.action = #selector(layoutChanged(_:))
        layoutPopUp.setAccessibilityLabel("Arrangement")
        layoutPopUp.translatesAutoresizingMaskIntoConstraints = false
        layoutPopUp.widthAnchor.constraint(equalToConstant: 190).isActive = true

        motionCheckbox.target = self
        motionCheckbox.action = #selector(motionChanged(_:))
        motionCheckbox.toolTip = "Hop on time changes, shuffles, and timer completion. Reduce Motion still applies."
        motionCheckbox.setAccessibilityLabel("Hop")

        inkButtons = ClockInk.allCases.enumerated().map { index, ink in
            let button = NSButton(radioButtonWithTitle: ink.title, target: self, action: #selector(inkChanged(_:)))
            button.tag = index
            button.attributedTitle = Self.inkTitle(ink)
            button.toolTip = "\(ink.title) ink and accent colors."
            button.setAccessibilityLabel("\(ink.title) ink")
            button.setAccessibilityHelp("Draws the signs and date in \(ink.title) with its matching accent.")
            return button
        }
        let inkChoices = NSStackView(views: inkButtons)
        inkChoices.orientation = .horizontal
        inkChoices.alignment = .centerY
        inkChoices.spacing = 10
        inkChoices.setAccessibilityRole(.radioGroup)
        inkChoices.setAccessibilityLabel("Ink")

        twelveHourCheckbox.target = self
        twelveHourCheckbox.action = #selector(twelveHourChanged(_:))
        twelveHourCheckbox.toolTip = "Show hours as 1–12 with AM or PM. Off uses a 24-hour clock."
        twelveHourCheckbox.setAccessibilityLabel("Use 12-hour clock")

        let behaviorChoices = NSStackView(views: [motionCheckbox, twelveHourCheckbox])
        behaviorChoices.orientation = .horizontal
        behaviorChoices.alignment = .centerY
        behaviorChoices.spacing = 16

        backgroundCheckbox.target = self
        backgroundCheckbox.action = #selector(backgroundChanged(_:))
        backgroundCheckbox.toolTip = "Paint a rounded neutral backdrop behind the clock."
        backgroundCheckbox.setAccessibilityLabel("Background")

        colorWell.target = self
        colorWell.action = #selector(colorChanged(_:))
        colorWell.supportsAlpha = false
        colorWell.isContinuous = true
        colorWell.toolTip = "Background color. Opacity is set separately."
        colorWell.setAccessibilityLabel("Background color")
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            colorWell.widthAnchor.constraint(equalToConstant: 48),
            colorWell.heightAnchor.constraint(equalToConstant: 24)
        ])

        opacitySlider.target = self
        opacitySlider.action = #selector(opacityChanged(_:))
        opacitySlider.isContinuous = true
        opacitySlider.toolTip = "Background opacity"
        opacitySlider.setAccessibilityLabel("Background opacity")
        opacitySlider.translatesAutoresizingMaskIntoConstraints = false
        opacitySlider.widthAnchor.constraint(equalToConstant: 132).isActive = true

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        percentLabel.alignment = .right
        percentLabel.textColor = .secondaryLabelColor
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        percentLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true
        percentLabel.setAccessibilityLabel("Background opacity percentage")

        let colorControls = NSStackView(views: [colorWell, opacitySlider, percentLabel])
        colorControls.orientation = .horizontal
        colorControls.alignment = .centerY
        colorControls.spacing = 10

        let grid = NSGridView(views: [
            [arrangementLabel, layoutPopUp],
            [inkLabel, inkChoices],
            [NSGridCell.emptyContentView, behaviorChoices],
            [NSGridCell.emptyContentView, backgroundCheckbox],
            [colorLabel, colorControls]
        ])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading

        let note = NSTextField(labelWithString: "Changes apply to the clock immediately.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(grid)
        content.addSubview(note)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            note.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 16),
            note.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            note.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            note.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16)
        ])
    }

    /// A tiny color chip for an ink radio button: the palette's ink as the
    /// tile and its accent as the center mark, so the two are distinguishable
    /// in both light and dark appearances.
    private static func inkSwatch(_ ink: ClockInk) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let inkColor = NSColor(cgColor: ink.color) ?? .labelColor
        let accentColor = NSColor(cgColor: ink.accent) ?? .controlAccentColor
        return NSImage(size: size, flipped: false) { _ in
            let tile = NSBezierPath(roundedRect: NSRect(x: 0.75, y: 0.75, width: 12.5, height: 12.5),
                                    xRadius: 3.5, yRadius: 3.5)
            inkColor.setFill()
            tile.fill()
            let mark = NSBezierPath(ovalIn: NSRect(x: 4.25, y: 4.25, width: 5.5, height: 5.5))
            accentColor.setFill()
            mark.fill()
            NSColor.labelColor.withAlphaComponent(0.22).setStroke()
            tile.lineWidth = 1
            tile.stroke()
            return true
        }
    }

    /// Puts the swatch inside the radio button's title. Leaving `image` unset
    /// lets AppKit draw its own radio indicator beside the swatch, so the
    /// selected ink is visibly filled in rather than relying on color alone.
    private static func inkTitle(_ ink: ClockInk) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = inkSwatch(ink)
        attachment.bounds = NSRect(x: 0, y: -3, width: 14, height: 14)
        let title = NSMutableAttributedString(attachment: attachment)
        title.append(NSAttributedString(string: " \(ink.title)", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.labelColor
        ]))
        return title
    }

    private func formLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.textColor = .labelColor
        return label
    }

    // MARK: Applying values

    private func applyControls(_ settings: ClockSettings) {
        layoutPopUp.selectItem(at: ClockLayout.allCases.firstIndex(of: settings.layout) ?? 0)
        motionCheckbox.state = settings.motion ? .on : .off
        backgroundCheckbox.state = settings.backgroundEnabled ? .on : .off
        twelveHourCheckbox.state = settings.use12Hour ? .on : .off
        applyInkControls()
        colorWell.color = ClockSettings.normalizedColor(settings.backgroundColor)
        opacitySlider.doubleValue = ClockSettings.clampedOpacity(settings.backgroundOpacity)
        updateColorControls()
    }

    private func applyInkControls() {
        let selected = ClockInk.allCases.firstIndex(of: settings.ink) ?? 0
        for (index, button) in inkButtons.enumerated() {
            button.state = index == selected ? .on : .off
        }
    }

    private func updateColorControls() {
        let enabled = settings.backgroundEnabled
        colorWell.isEnabled = enabled
        opacitySlider.isEnabled = enabled
        percentLabel.textColor = enabled ? .labelColor : .disabledControlTextColor
        updatePercentLabel()
    }

    private func updatePercentLabel() {
        let value = min(max(opacitySlider.doubleValue, 0), 1)
        percentLabel.stringValue = "\(Int((value * 100).rounded()))%"
    }

    private func notifyChange() {
        guard !isSyncing else { return }
        onChange(settings)
    }

    // MARK: Actions

    @objc private func layoutChanged(_ sender: NSPopUpButton) {
        guard !isSyncing else { return }
        let index = sender.indexOfSelectedItem
        guard ClockLayout.allCases.indices.contains(index) else { return }
        settings.layout = ClockLayout.allCases[index]
        notifyChange()
    }

    @objc private func motionChanged(_ sender: NSButton) {
        guard !isSyncing else { return }
        settings.motion = sender.state == .on
        notifyChange()
    }

    @objc private func inkChanged(_ sender: NSButton) {
        guard !isSyncing else { return }
        let index = sender.tag
        guard ClockInk.allCases.indices.contains(index) else {
            applyInkControls()
            return
        }
        settings.ink = ClockInk.allCases[index]
        // Radio buttons cannot be cleared by clicking, and the selected one
        // stays selected even if the group does not enforce that for us.
        applyInkControls()
        notifyChange()
    }

    @objc private func twelveHourChanged(_ sender: NSButton) {
        guard !isSyncing else { return }
        settings.use12Hour = sender.state == .on
        notifyChange()
    }

    @objc private func backgroundChanged(_ sender: NSButton) {
        guard !isSyncing else { return }
        settings.backgroundEnabled = sender.state == .on
        updateColorControls()
        if !settings.backgroundEnabled {
            hideColorPanel()
        }
        notifyChange()
    }

    @objc private func colorChanged(_ sender: NSColorWell) {
        guard !isSyncing else { return }
        // An accessory app has no Dock icon or menu bar. Make sure it is the
        // active app so the shared color panel can become key and receive the
        // drag while the well is live-updating.
        if !NSApp.isActive { NSApp.activate() }
        settings.backgroundColor = ClockSettings.normalizedColor(sender.color)
        notifyChange()
    }

    @objc private func opacityChanged(_ sender: NSSlider) {
        guard !isSyncing else { return }
        settings.backgroundOpacity = ClockSettings.clampedOpacity(sender.doubleValue)
        updatePercentLabel()
        notifyChange()
    }

    // MARK: Color panel

    private func configureColorPanel() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.isContinuous = true
    }

    private func hideColorPanel() {
        let panel = NSColorPanel.shared
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }
}

// MARK: - Appearance verification

/// Checks the studio inks, isolated persistence, and live/synced controls without showing a window.
@MainActor
func verifyAppearanceSettings() throws {
    let palettes: [(ClockInk, String, String)] = [
        (.sumi, "#454344", "#aa4c41"), (.sakura, "#784953", "#b7647b"), (.moss, "#465c48", "#647853")
    ]
    guard palettes.map(\.0) == ClockInk.allCases, ClockInk.allCases.map(\.title) == ["Sumi", "Sakura", "Moss"] else {
        throw PrototypeError("The native ink choices no longer match the studio palettes.")
    }
    func hex(_ color: CGColor) -> String {
        guard color.colorSpace?.name == CGColorSpace.sRGB, color.alpha == 1, let c = color.components, c.count == 4 else { return "" }
        return String(format: "#%02x%02x%02x", Int((c[0] * 255).rounded()), Int((c[1] * 255).rounded()), Int((c[2] * 255).rounded()))
    }
    for (ink, inkHex, accentHex) in palettes {
        guard hex(ink.color) == inkHex, hex(ink.accent) == accentHex else { throw PrototypeError("The \(ink.title) ink or accent drifted from the studio palette.") }
    }
    let suite = "local.nekomaci.appearance-test.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { throw PrototypeError("Could not create isolated appearance preferences.") }
    defer { defaults.removePersistentDomain(forName: suite) }
    guard [ClockSettings(), ClockSettings(defaults: defaults)].allSatisfy({ $0.ink == .sumi && !$0.use12Hour }) else { throw PrototypeError("Appearance must default to Sumi ink and 24-hour time.") }
    for ink in ClockInk.allCases {
        for hour in [false, true] {
            var saved = ClockSettings(defaults: defaults)
            (saved.ink, saved.use12Hour) = (ink, hour)
            saved.save(to: defaults)
            let loaded = ClockSettings(defaults: defaults)
            guard loaded.ink == ink, loaded.use12Hour == hour else { throw PrototypeError("Ink and 12-hour preferences did not round-trip.") }
        }
    }
    defaults.set(17, forKey: ClockSettings.Key.ink)
    defaults.set("sometimes", forKey: ClockSettings.Key.use12Hour)
    let recovered = ClockSettings(defaults: defaults)
    guard recovered.ink == .sumi, !recovered.use12Hour else { throw PrototypeError("Malformed appearance preferences were coerced instead of using defaults.") }

    var initial = ClockSettings()
    (initial.ink, initial.use12Hour) = (.moss, true)
    var changes: [ClockSettings] = []
    let panel = ClockSettingsWindow(settings: initial) { changes.append($0) }
    guard let content = panel.window?.contentView else { throw PrototypeError("The settings window has no content view.") }
    let buttons = descendants(NSButton.self, in: content)
    let inkButtons = ClockInk.allCases.enumerated().compactMap { index, ink in
        buttons.first { $0.tag == index && $0.accessibilityLabel() == "\(ink.title) ink" }
    }
    guard inkButtons.count == ClockInk.allCases.count, let twelveHour = buttons.first(where: { $0.title == "Use 12-hour clock" }), twelveHour.accessibilityLabel() == "Use 12-hour clock" else {
        throw PrototypeError("The settings window is missing its labelled ink or 12-hour controls.")
    }
    guard inkButtons.allSatisfy({ button in
        let title = button.attributedTitle
        let swatch = title.length > 0 ? (title.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)?.image : nil
        return button.image != nil && (swatch?.size.width ?? 0) > 0
    }) else { throw PrototypeError("Each ink option must keep its native radio indicator and show a swatch.") }
    guard changes.isEmpty, inkButtons.map(\.state) == [.off, .off, .on], twelveHour.state == .on else { throw PrototypeError("The appearance controls did not start in sync with the supplied settings.") }
    func choose(_ button: NSButton, _ state: NSControl.StateValue) {
        button.state = state
        _ = button.sendAction(button.action, to: button.target)
    }
    for (index, ink) in ClockInk.allCases.enumerated() {
        choose(inkButtons[index], .on)
        guard changes.count == index + 1, changes.last?.ink == ink, changes.last?.use12Hour == true,
              inkButtons.enumerated().allSatisfy({ $0.element.state == ($0.offset == index ? .on : .off) }) else {
            throw PrototypeError("Choosing \(ink.title) did not apply live or left the selection inconsistent.")
        }
    }
    for hour in [false, true] {
        let before = changes.count
        choose(twelveHour, hour ? .on : .off)
        guard changes.count == before + 1, changes.last?.use12Hour == hour, changes.last?.ink == .moss else { throw PrototypeError("The 12-hour clock setting did not apply live.") }
    }
    var external = ClockSettings()
    (external.layout, external.ink, external.use12Hour) = (.desk, .sakura, false)
    let beforeSync = changes.count
    panel.sync(external)
    guard changes.count == beforeSync, inkButtons.map(\.state) == [.off, .on, .off], twelveHour.state == .off else { throw PrototypeError("Sync did not update the appearance controls without sending a change.") }
    choose(twelveHour, .on)
    guard changes.count == beforeSync + 1, let edited = changes.last,
          edited.use12Hour, edited.ink == .sakura, edited.layout == .desk else {
        throw PrototypeError("Editing after a sync discarded the synced appearance settings.")
    }
}
