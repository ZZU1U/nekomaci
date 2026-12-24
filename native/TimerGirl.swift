import AppKit

/// A separate sign, not part of the user's saved clock cast.
struct TimerReading: Equatable {
    let seconds: Int
    var isDone: Bool { seconds == 0 }
    var status: String { isDone ? "Done" : String(format: "%02d:%02d", seconds / 60, seconds % 60) }
    var description: String {
        if isDone { return "Timer done" }
        let minutes = seconds / 60, remainder = seconds % 60
        return "Timer: \(minutes) minute\(minutes == 1 ? "" : "s"), \(remainder) second\(remainder == 1 ? "" : "s") left"
    }
}

/// A deadline, not a counter: neither sleep nor changing the wall clock can
/// add time to a session. The last reading remains until explicitly dismissed.
@MainActor
final class TimerGirl: NSObject {
    private static let presets = [5, 15, 25]
    private let now: () -> ContinuousClock.Instant
    private let onChange: (TimerReading?) -> Void
    private var deadline: ContinuousClock.Instant?
    private var tick: Timer?
    private weak var presetItem: NSMenuItem?
    private weak var clearItem: NSMenuItem?
    private(set) var reading: TimerReading?
    var isTicking: Bool { tick != nil }

    init(now: @escaping () -> ContinuousClock.Instant = { .now }, onChange: @escaping (TimerReading?) -> Void) {
        self.now = now
        self.onChange = onChange
    }

    func add(to menu: NSMenu) {
        let root = menu.addItem(withTitle: "Timer Girl", action: nil, keyEquivalent: "")
        let presets = NSMenu(title: root.title)
        for minutes in Self.presets {
            let item = presets.addItem(withTitle: "\(minutes) Minutes", action: #selector(start(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
        }
        root.submenu = presets
        presetItem = root
        let clear = menu.addItem(withTitle: "Cancel Timer", action: #selector(clearTimer), keyEquivalent: "")
        clear.target = self
        clearItem = clear
        updateMenu()
    }

    private func updateMenu() {
        presetItem?.title = reading?.isDone == false ? "Restart Timer Girl" : "Timer Girl"
        clearItem?.title = reading?.isDone == true ? "Dismiss Timer" : "Cancel Timer"
        clearItem?.isHidden = reading == nil
    }

    static func show(_ reading: TimerReading?, on button: NSButton) {
        let hasIcon = button.image != nil
        // Setting the title can reset AppKit's image position, even for "".
        button.title = reading?.status ?? (hasIcon ? "" : "Neko")
        button.imagePosition = hasIcon ? (reading == nil ? .imageOnly : .imageLeading) : .noImage
        let label = "Nekomaci" + (reading.map { ", " + $0.description } ?? "")
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    @objc private func start(_ item: NSMenuItem) {
        guard Self.presets.contains(item.tag) else { return }
        deadline = now().advanced(by: .seconds(item.tag * 60))
        refresh()
    }

    @objc private func clearTimer() {
        deadline = nil
        refresh()
    }

    func suspend() {
        tick?.invalidate()
        tick = nil
    }

    @objc private func tickElapsed(_ timer: Timer) { refresh() }

    /// Round up the seconds on the sign. Schedule the next change at the
    /// *deadline's* second boundary, so delayed callbacks don't accumulate drift.
    func refresh() {
        suspend()
        let next: TimerReading?
        if let deadline {
            let remaining = max(.zero, now().duration(to: deadline)).components
            let fraction = Double(remaining.attoseconds) / 1e18
            let seconds = Int(remaining.seconds) + (fraction > 0 ? 1 : 0)
            next = TimerReading(seconds: seconds)
            if seconds > 0 {
                let timer = Timer(timeInterval: fraction > 0 ? max(0.001, fraction) : 1,
                                  target: self, selector: #selector(tickElapsed(_:)), userInfo: nil, repeats: false)
                timer.tolerance = 0.04
                RunLoop.main.add(timer, forMode: .common)
                tick = timer
            }
        } else {
            next = nil
        }
        guard next != reading else { return }
        let changedState = next?.isDone != reading?.isDone
        reading = next
        if changedState { updateMenu() }
        onChange(next)
    }
}
