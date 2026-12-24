import AppKit

/// A preview never changes the saved home until Done. Losing a screen only
/// affects where a placement is drawn, not the placement stored here.
struct ArrangeSession {
    private(set) var home: DesktopPlacement
    private(set) var draft: DesktopPlacement?
    var current: DesktopPlacement { draft ?? home }
    var isEditing: Bool { draft != nil }

    init(home: DesktopPlacement = DesktopPlacement()) { self.home = home }

    mutating func begin() {
        if draft == nil { draft = home }
    }

    /// Returns true only if a change must be saved immediately.
    mutating func update(_ value: DesktopPlacement) -> Bool {
        if draft != nil { draft = value; return false }
        guard home != value else { return false }
        home = value
        return true
    }

    mutating func end(save: Bool) -> Bool {
        guard let draft else { return false }
        self.draft = nil
        return save && update(draft)
    }
}

@MainActor
final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func setArranging(_ arranging: Bool) {
        // Never order an input-blocking window at the normal desktop level.
        if !arranging { ignoresMouseEvents = true }
        level = arranging ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        if arranging { ignoresMouseEvents = false }
    }
}
