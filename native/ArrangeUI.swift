import AppKit

// MARK: - Arrange controls

/// The small panel Nekomaci shows while the clock is being placed on a display.
///
/// The panel owns no placement logic. The app keeps the clock, its display and
/// its scale, calls `sync` whenever that state changes (including during a
/// drag), and reacts to the three callbacks:
///
/// - `onDisplay` receives `nil` for the primary-display choice, otherwise a
///   known display id.
/// - `onScale` receives one of `ArrangeControls.scaleChoices`.
/// - `onFinish` receives `true` for Done and `false` for Cancel, Escape, or the
///   title-bar close button. It is called at most once per presentation.
///
/// The controller never activates the app. The caller should call
/// `NSApp.activate()` before `present()`/`showWindow(_:)` so the panel can
/// become key in an accessory app. `dismiss()`/`orderOut(nil)` hide the panel
/// without producing a cancellation callback.
///
/// Accessibility: the two pop-ups are labelled and the Done/Cancel buttons
/// carry help text. Return finishes and Escape cancels from anywhere in the
/// panel, so the choices can be made without a pointer; moving the clock itself
/// remains a pointer gesture (the app may add keyboard nudging if it wants it).
@MainActor
final class ArrangeControls: NSWindowController, NSWindowDelegate {
    /// The sizes offered by the panel. The app may use another scale; `sync`
    /// then selects the nearest choice without calling `onScale`.
    static let scaleChoices: [Double] = [0.75, 1, 1.25, 1.5]

    private struct DisplayEntry: Equatable {
        let id: String
        let name: String
    }

    private struct DisplayState: Equatable {
        var displays: [DisplayEntry]
        var homeID: String?
        var fallbackName: String?
    }

    private static let windowWidth: CGFloat = 380
    private static let windowInset: CGFloat = 20
    private static let rowLabelWidth: CGFloat = 54
    private static let buttonWidth: CGFloat = 88

    private let onDisplay: (String?) -> Void
    private let onScale: (Double) -> Void
    private let onFinish: (Bool) -> Void

    private let displayPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sizePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let missingDisplayLabel = NSTextField(labelWithString: "")
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)

    /// IDs behind the display menu. `nil` is the primary-display choice; the
    /// array is kept parallel to the pop-up's items.
    private var displayChoices: [String?] = [nil]
    private var displayState: DisplayState?

    /// Set while controls are updated from `sync` so no action can escape.
    private var isSyncing = false
    /// Set by Done/Cancel/close so a session can only finish once.
    private var didFinish = false
    /// Set only around an intentional `orderOut`, never around a user close.
    private var isProgrammaticOrderOut = false

    init(
        onDisplay: @escaping (String?) -> Void,
        onScale: @escaping (Double) -> Void,
        onFinish: @escaping (Bool) -> Void
    ) {
        self.onDisplay = onDisplay
        self.onScale = onScale
        self.onFinish = onFinish

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: 280),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Arrange Nekomaci"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.tabbingMode = .disallowed
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.worksWhenModal = true
        panel.setAccessibilityLabel("Arrange Nekomaci")

        super.init(window: panel)

        // The panel is a fixed, small HUD. Neither showing nor syncing should
        // ever make it jump to a new position.
        shouldCascadeWindows = false
        panel.delegate = self
        buildContent(in: panel)
        panel.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: Presenting and dismissing

    /// Shows the panel without activating the app. Call `NSApp.activate()`
    /// first; this only orders the panel in and makes it key.
    override func showWindow(_ sender: Any?) {
        guard let window else { return }
        didFinish = false
        window.makeKeyAndOrderFront(sender)
    }

    /// Convenience alias for `showWindow(_:)` with the same contract.
    func present() {
        showWindow(nil)
    }

    /// Hides the panel without calling `onFinish`. This is the supported way
    /// for the app to dismiss the HUD programmatically before the user is done.
    func dismiss() {
        guard let window else { return }
        isProgrammaticOrderOut = true
        window.orderOut(nil)
        isProgrammaticOrderOut = false
    }

    // MARK: Syncing app state

    /// Reflects the app's current display and scale without invoking any
    /// callback. The window and control frames stay exactly where they were;
    /// only values, the display menu and the small status line change.
    ///
    /// `homeID` is `nil` for the primary display. If it names a display that is
    /// not currently connected, the menu keeps that choice visible but
    /// disabled. `fallbackName` is the name of the connected display currently
    /// used instead; it appears in the status line. Pass `nil` when the app has
    /// no connected fallback to name.
    func sync(
        displays: [(id: String, name: String)],
        homeID: String?,
        fallbackName: String?,
        scale: Double
    ) {
        var seen = Set<String>()
        var entries: [DisplayEntry] = []
        for display in displays {
            // Display ids are opaque app/domain values; keep them byte-for-byte
            // so they can be handed straight back through `onDisplay`.
            guard !display.id.isEmpty, seen.insert(display.id).inserted else { continue }
            let name = display.name.trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(DisplayEntry(id: display.id, name: name.isEmpty ? "Display" : name))
        }

        let trimmedFallback = fallbackName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let state = DisplayState(
            displays: entries,
            homeID: homeID,
            fallbackName: (trimmedFallback?.isEmpty == false) ? trimmedFallback : nil
        )

        isSyncing = true
        defer { isSyncing = false }

        if state != displayState {
            displayState = state
            rebuildDisplayMenu(for: state)
        }
        updateScaleSelection(scale)
    }

    // MARK: Display menu

    private func rebuildDisplayMenu(for state: DisplayState) {
        let missingHome: String? = state.homeID.flatMap { homeID in
            state.displays.contains(where: { $0.id == homeID }) ? nil : homeID
        }

        displayPopUp.removeAllItems()
        displayChoices = [nil]
        displayPopUp.addItem(withTitle: "Primary Display")
        displayPopUp.lastItem?.representedObject = nil
        displayPopUp.lastItem?.toolTip = "Follow the primary display."

        if let missingHome {
            displayPopUp.addItem(withTitle: "Home Display (Unavailable)")
            displayPopUp.lastItem?.representedObject = missingHome
            displayPopUp.lastItem?.isEnabled = false
            displayPopUp.lastItem?.toolTip = "This saved display is not connected."
            displayChoices.append(missingHome)
            displayPopUp.selectItem(at: displayPopUp.numberOfItems - 1)

            if let fallbackName = state.fallbackName {
                missingDisplayLabel.stringValue = "Saved display is unavailable; using \(fallbackName)."
            } else {
                missingDisplayLabel.stringValue = "Saved display is unavailable."
            }
            displayPopUp.setAccessibilityHelp(
                "The saved home display is not connected. Choose another display, or choose Primary Display."
            )
        }

        for entry in state.displays {
            displayPopUp.addItem(withTitle: entry.name)
            displayPopUp.lastItem?.representedObject = entry.id
            displayPopUp.lastItem?.toolTip = entry.name
            displayChoices.append(entry.id)
        }

        // AppKit's automatic enabling can disable programmatically built items
        // that have no explicit validation target. Every connected display is a
        // valid choice; only the missing-home row above is disabled.
        displayPopUp.menu?.autoenablesItems = false
        for item in displayPopUp.itemArray {
            if let id = item.representedObject as? String {
                item.isEnabled = id != missingHome
            }
        }

        if missingHome == nil {
            let selectedIndex = state.homeID.flatMap { homeID in
                displayChoices.firstIndex(where: { $0 == homeID })
            } ?? 0
            displayPopUp.selectItem(at: selectedIndex)
            missingDisplayLabel.stringValue = ""
            displayPopUp.setAccessibilityHelp(
                "Choose the display that holds the clock. Primary Display follows the main display."
            )
        }
    }

    private func updateScaleSelection(_ scale: Double) {
        let lower = Self.scaleChoices.first ?? 0.75
        let upper = Self.scaleChoices.last ?? 1.5
        let safeScale = scale.isFinite ? min(max(scale, lower), upper) : 1
        var selected = 0
        var smallestDistance = Double.greatestFiniteMagnitude
        for (index, choice) in Self.scaleChoices.enumerated() {
            let distance = abs(choice - safeScale)
            if distance < smallestDistance {
                smallestDistance = distance
                selected = index
            }
        }
        if sizePopUp.indexOfSelectedItem != selected {
            sizePopUp.selectItem(at: selected)
        }
        let title = Self.percentTitle(safeScale)
        sizePopUp.toolTip = "Clock size: \(title)."
        sizePopUp.setAccessibilityHelp(
            "Choose how large the clock is drawn. The current size is \(title)."
        )
    }

    // MARK: Building the panel

    private func buildContent(in panel: NSPanel) {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: Self.windowWidth, height: 280))
        panel.contentView = content

        let displayLabel = Self.rowLabel("Display")
        let sizeLabel = Self.rowLabel("Size")

        configureDisplayPopUp()
        configureSizePopUp()

        missingDisplayLabel.translatesAutoresizingMaskIntoConstraints = false
        missingDisplayLabel.font = .systemFont(ofSize: 11)
        missingDisplayLabel.textColor = .secondaryLabelColor
        missingDisplayLabel.lineBreakMode = .byTruncatingTail
        missingDisplayLabel.maximumNumberOfLines = 1
        missingDisplayLabel.setAccessibilityLabel("Display status")
        missingDisplayLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // A fixed line keeps the panel from moving when the status appears.
        missingDisplayLabel.heightAnchor.constraint(equalToConstant: 16).isActive = true

        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed(_:))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.setAccessibilityLabel("Cancel")
        cancelButton.setAccessibilityHelp(
            "Close Arrange, restore the clock's earlier placement, and leave it click-through."
        )

        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        doneButton.keyEquivalent = "\r"
        doneButton.setAccessibilityLabel("Done")
        doneButton.setAccessibilityHelp("Save this display and size, then restore click-through.")
        if let cell = doneButton.cell as? NSButtonCell {
            panel.defaultButtonCell = cell
        }
        NSLayoutConstraint.activate([
            cancelButton.widthAnchor.constraint(equalToConstant: Self.buttonWidth),
            doneButton.widthAnchor.constraint(equalToConstant: Self.buttonWidth)
        ])

        let displayRow = makeRow([displayLabel, displayPopUp])
        let sizeRow = makeRow([sizeLabel, sizePopUp, makeSpacer()])
        let buttonRow = makeRow([makeSpacer(), cancelButton, doneButton])

        let instruction = NSTextField(labelWithString: "Drag the outlined clock…")
        instruction.translatesAutoresizingMaskIntoConstraints = false
        instruction.font = .systemFont(ofSize: 13)
        instruction.textColor = .labelColor
        instruction.toolTip = "Drag the outlined clock to move it on its display."
        instruction.setAccessibilityLabel("Drag the outlined clock to move it on its display.")

        let doneNote = NSTextField(labelWithString: "Done restores click-through")
        doneNote.translatesAutoresizingMaskIntoConstraints = false
        doneNote.font = .systemFont(ofSize: 11)
        doneNote.textColor = .secondaryLabelColor

        let shortcutNote = NSTextField(labelWithString: "Return = Done   ·   Esc = Cancel")
        shortcutNote.translatesAutoresizingMaskIntoConstraints = false
        shortcutNote.font = .systemFont(ofSize: 11)
        shortcutNote.textColor = .tertiaryLabelColor
        shortcutNote.toolTip = "Press Return to finish or Escape to cancel. Tab moves between controls."

        let stack = NSStackView(views: [
            displayRow,
            missingDisplayLabel,
            sizeRow,
            instruction,
            doneNote,
            shortcutNote,
            buttonRow
        ])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 10

        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.windowInset),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.windowInset),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16)
        ])
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        content.layoutSubtreeIfNeeded()
        panel.setContentSize(
            NSSize(width: Self.windowWidth, height: ceil(stack.fittingSize.height) + 32)
        )
    }

    private func configureDisplayPopUp() {
        displayPopUp.translatesAutoresizingMaskIntoConstraints = false
        displayPopUp.addItem(withTitle: "Primary Display")
        displayPopUp.lastItem?.representedObject = nil
        displayPopUp.menu?.autoenablesItems = false
        displayPopUp.target = self
        displayPopUp.action = #selector(displayChanged(_:))
        displayPopUp.setAccessibilityLabel("Home display")
        displayPopUp.setAccessibilityHelp(
            "Choose the display that holds the clock. Primary Display follows the main display."
        )
        displayPopUp.setContentHuggingPriority(.defaultLow, for: .horizontal)
        displayPopUp.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func configureSizePopUp() {
        sizePopUp.translatesAutoresizingMaskIntoConstraints = false
        for scale in Self.scaleChoices {
            sizePopUp.addItem(withTitle: Self.percentTitle(scale))
            sizePopUp.lastItem?.representedObject = NSNumber(value: scale)
            sizePopUp.lastItem?.toolTip = "Draw the clock at \(Self.percentTitle(scale))."
        }
        sizePopUp.selectItem(at: 1) // 100%
        sizePopUp.menu?.autoenablesItems = false
        sizePopUp.target = self
        sizePopUp.action = #selector(sizeChanged(_:))
        sizePopUp.setAccessibilityLabel("Clock size")
        sizePopUp.setAccessibilityHelp("Choose how large the clock is drawn.")
        sizePopUp.widthAnchor.constraint(equalToConstant: 120).isActive = true
    }

    private func makeRow(_ views: [NSView]) -> NSStackView {
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        let row = NSStackView(views: views)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 10
        return row
    }

    /// A horizontal spacer with a zero-ish height so Auto Layout has no
    /// ambiguity about its vertical size.
    private func makeSpacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spacer.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return spacer
    }

    private static func rowLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.textColor = .labelColor
        label.widthAnchor.constraint(equalToConstant: rowLabelWidth).isActive = true
        return label
    }

    private static func percentTitle(_ scale: Double) -> String {
        guard scale.isFinite else { return "100%" }
        let lower = scaleChoices.first ?? 0.75
        let upper = scaleChoices.last ?? 1.5
        let safeScale = min(max(scale, lower), upper)
        return "\(Int((safeScale * 100).rounded()))%"
    }

    // MARK: Actions

    @objc private func displayChanged(_ sender: NSPopUpButton) {
        guard !isSyncing, !didFinish else { return }
        let index = sender.indexOfSelectedItem
        guard displayChoices.indices.contains(index),
              sender.item(at: index)?.isEnabled ?? true
        else { return }
        onDisplay(displayChoices[index])
    }

    @objc private func sizeChanged(_ sender: NSPopUpButton) {
        guard !isSyncing, !didFinish else { return }
        let index = sender.indexOfSelectedItem
        guard Self.scaleChoices.indices.contains(index) else { return }
        onScale(Self.scaleChoices[index])
    }

    @objc private func cancelPressed(_ sender: NSButton) {
        finish(done: false)
    }

    @objc private func donePressed(_ sender: NSButton) {
        finish(done: true)
    }

    private func finish(done: Bool) {
        guard !didFinish else { return }
        didFinish = true
        isProgrammaticOrderOut = true
        window?.orderOut(nil)
        isProgrammaticOrderOut = false
        onFinish(done)
    }

    // MARK: NSWindowDelegate

    /// A title-bar close is a cancellation. Programmatic orderOut never reaches
    /// here, so hiding the panel from the app does not finish the session.
    func windowWillClose(_ notification: Notification) {
        guard !isProgrammaticOrderOut, !didFinish else { return }
        didFinish = true
        onFinish(false)
    }
}

// MARK: - Drag overlay

/// A transparent, click-catching overlay drawn over the actual floating clock.
///
/// The app adds this as an autoresizing subview covering the clock's content
/// area and makes sure the clock window accepts mouse events while arranging.
/// Mouse positions are reported in AppKit's global screen coordinates
/// (`NSEvent.mouseLocation`), exactly as needed by a window-position controller.
///
/// It uses ordinary view mouse events only: no event monitors, no accessibility
/// permission, and no system-wide input access. `acceptsFirstMouse` lets the
/// first click work when the accessory app is becoming active.
///
/// Accessibility note: the overlay exposes a labelled group and a help string,
/// but moving by pointer is its only built-in gesture. The panel's display and
/// size choices are fully keyboard accessible; if keyboard moving is required,
/// the app should add it as a menu command rather than trying to synthesize
/// drags here.
@MainActor
final class ArrangeDragOverlay: NSView {
    private let onStart: (CGPoint) -> Void
    private let onDrag: (CGPoint) -> Void

    private var isDragging = false
    private var isPressed = false

    init(onStart: @escaping (CGPoint) -> Void, onDrag: @escaping (CGPoint) -> Void) {
        self.onStart = onStart
        self.onDrag = onDrag
        super.init(frame: .zero)

        autoresizingMask = [.width, .height]
        toolTip = "Drag to move Nekomaci"
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Nekomaci clock")
        setAccessibilityHelp(
            "Drag to move the clock. Use the Arrange window to choose its display or size."
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        isPressed = true
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        onStart(NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        onDrag(NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        if isPressed {
            isPressed = false
            needsDisplay = true
        }
        window?.invalidateCursorRects(for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 8, bounds.height > 8 else { return }

        let lineWidth: CGFloat = 2
        let outline = bounds.insetBy(dx: lineWidth + 2, dy: lineWidth + 2)
        let radius = min(18, min(outline.width, outline.height) * 0.15)
        let path = NSBezierPath(roundedRect: outline, xRadius: radius, yRadius: radius)

        // A light wash makes the whole floating clock (including its mostly
        // transparent corners) readable as a single draggable surface.
        NSColor.white.withAlphaComponent(isPressed ? 0.24 : 0.16).setFill()
        path.fill()

        let dash: [CGFloat] = [7, 5]

        // Bright halo first, then dark dashes: the outline stays high-contrast
        // over light artwork, dark wallpaper, or a busy photograph.
        NSGraphicsContext.saveGraphicsState()
        path.setLineDash(dash, count: dash.count, phase: 0)
        path.lineWidth = lineWidth + 2
        NSColor.white.withAlphaComponent(0.92).setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        path.setLineDash(dash, count: dash.count, phase: 0)
        path.lineWidth = lineWidth
        (isPressed ? NSColor.controlAccentColor : NSColor.black.withAlphaComponent(0.82)).setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}
