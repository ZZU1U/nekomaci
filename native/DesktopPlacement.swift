import AppKit
import CoreGraphics

// Nekomaci — where the desktop clock lives.
//
// This file deliberately contains no window or application code. It has three
// jobs:
//
//   1. `PlacementScreen` snapshots the connected displays with stable IDs.
//   2. `DesktopPlacement` stores the clock's home (display, normalized
//      position, scale) and implements the pure placement geometry.
//   3. `verifyDesktopPlacement()` is a deterministic local self-check that
//      uses an isolated `UserDefaults` suite and synthetic screens.
//
// Screen geometry uses AppKit's global coordinate space: the origin is the
// bottom-left corner of the primary display, secondary displays may have
// negative x/y, and y grows upward. A placement stores a display UUID rather
// than a screen index (so it survives reordering) and normalized coordinates
// rather than pixels (so it survives resolution changes).

// MARK: - Scale

/// The four sizes offered by the app. Raw values are multipliers for the
/// layout's native canvas, so they are also the values stored on disk.
enum DesktopScale: Double, CaseIterable {
    case small = 0.75
    case standard = 1
    case large = 1.25
    case extraLarge = 1.5

    /// The matching percentage, shown in menus and the settings window.
    var title: String {
        switch self {
        case .small: return "75%"
        case .standard: return "100%"
        case .large: return "125%"
        case .extraLarge: return "150%"
        }
    }

    /// Nearest supported scale for a value read from disk. Discrete scales
    /// are forgiving of tiny serialization drift, and a non-finite value
    /// falls back to the standard size instead of producing a bad frame.
    fileprivate static func closest(to value: Double) -> DesktopScale {
        guard value.isFinite else { return .standard }
        return allCases.min { lhs, rhs in
            abs(lhs.rawValue - value) < abs(rhs.rawValue - value)
        } ?? .standard
    }
}

// MARK: - Screens

/// An immutable snapshot of one connected display. `frame` is the full
/// display and `visibleFrame` excludes the menu bar and Dock, exactly as
/// AppKit reports them.
struct PlacementScreen: Equatable {
    let id: String
    let name: String
    let frame: CGRect
    let visibleFrame: CGRect

    /// Every connected display, primary first.
    ///
    /// The ID comes from the display's UUID so a saved placement can follow a
    /// physical screen across launches. If the UUID is unavailable (or the
    /// system reports an odd display), the display number—and finally the
    /// enumeration index—provide a stable-enough fallback. Human names are
    /// localized; duplicate names receive a numeric suffix.
    static func connected() -> [PlacementScreen] {
        var usedIDs: Set<String> = []
        var nameCounts: [String: Int] = [:]

        return NSScreen.screens.enumerated().map { index, screen in
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value
            let baseID = identifier(for: displayID, index: index)
            var id = baseID
            var suffix = 2
            while usedIDs.contains(id) {
                id = "\(baseID)#\(suffix)"
                suffix += 1
            }
            usedIDs.insert(id)

            let localizedName = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = localizedName.isEmpty ? "Display \(index + 1)" : localizedName
            let occurrence = (nameCounts[baseName] ?? 0) + 1
            nameCounts[baseName] = occurrence
            let name = occurrence == 1 ? baseName : "\(baseName) (\(occurrence))"

            return PlacementScreen(id: id, name: name, frame: screen.frame, visibleFrame: screen.visibleFrame)
        }
    }

    private static func identifier(for displayID: CGDirectDisplayID?, index: Int) -> String {
        if let displayID {
            if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID) {
                let string = CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
                if !string.isEmpty { return string }
            }
            return "display-\(displayID)"
        }
        return "screen-\(index)"
    }
}

// MARK: - Preference keys

/// Versionless names in the same plain style as the existing `clockCorner`
/// preference. `clockCorner` is read only once, to migrate installations that
/// predate free placement.
private enum PlacementKey {
    static let displayID = "desktopDisplayID"
    static let x = "desktopX"
    static let y = "desktopY"
    static let scale = "desktopScale"
    static let legacyCorner = "clockCorner"
}

// MARK: - Placement

/// The clock's remembered home: a stable display, a normalized position and a
/// scale. Position is stored over the span left after subtracting the clock,
/// so 0 is flush with the left/bottom safe edge and 1 is flush with the
/// right/top one at any clock size.
struct DesktopPlacement: Equatable {
    /// The stable ID of the home display. `nil` follows the primary display.
    /// A missing saved display also resolves to the primary display, but the
    /// stored ID is kept so the clock returns home when that display returns.
    var displayID: String?

    /// Normalized origin (bottom-left corner) inside the safe area.
    var x: Double
    var y: Double

    /// Scale relative to the layout's native canvas.
    var scale: DesktopScale

    /// Distance from the display's visible edge that the clock keeps clear.
    static let safeInset: CGFloat = 20

    /// How close the clock's computed origin must be to a safe edge to snap
    /// flush. Also used as the drag snap distance.
    static let edgeSnap: CGFloat = 22

    /// Smallest window the placement will produce when the screen can hold
    /// it. A degenerate canvas must still have a usable frame.
    static let minimumWindowSize = CGSize(width: 24, height: 24)

    init(displayID: String? = nil, x: Double = 0, y: Double = 0, scale: DesktopScale = .standard) {
        self.displayID = Self.cleanDisplayID(displayID)
        self.x = Self.clampPosition(x)
        self.y = Self.clampPosition(y)
        self.scale = scale
    }

    /// Loads a placement from preferences. When no free-placement coordinates
    /// have ever been saved, the legacy `clockCorner` preference is migrated
    /// ("right" means the right edge; anything else is the old left default).
    init(defaults: UserDefaults) {
        displayID = Self.cleanDisplayID(defaults.string(forKey: PlacementKey.displayID))

        let hasX = defaults.object(forKey: PlacementKey.x) != nil
        let hasY = defaults.object(forKey: PlacementKey.y) != nil
        if !hasX && !hasY {
            let legacyCorner = (defaults.string(forKey: PlacementKey.legacyCorner) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            x = legacyCorner == "right" ? 1 : 0
            y = 0
        } else {
            x = Self.clampPosition(Self.double(defaults, PlacementKey.x))
            y = Self.clampPosition(Self.double(defaults, PlacementKey.y))
        }

        scale = Self.scale(defaults, PlacementKey.scale)
    }

    /// Writes the sanitized placement to the supplied suite. It deliberately
    /// never touches `UserDefaults.standard` on its own.
    func save(to defaults: UserDefaults) {
        if let displayID = Self.cleanDisplayID(displayID) {
            defaults.set(displayID, forKey: PlacementKey.displayID)
        } else {
            defaults.removeObject(forKey: PlacementKey.displayID)
        }
        defaults.set(Self.clampPosition(x), forKey: PlacementKey.x)
        defaults.set(Self.clampPosition(y), forKey: PlacementKey.y)
        defaults.set(scale.rawValue, forKey: PlacementKey.scale)
    }

    /// The display this placement belongs on. A `nil` ID follows the primary
    /// display (the first entry in `screens`); a saved ID that is not present
    /// also falls back to the primary display without changing the home ID.
    func resolvedScreen(in screens: [PlacementScreen]) -> PlacementScreen? {
        if let displayID, let home = screens.first(where: { $0.id == displayID }) {
            return home
        }
        return screens.first
    }

    /// The window frame for a layout canvas, on a specific screen.
    ///
    /// The canvas is multiplied by the chosen scale, then reduced as a whole
    /// when it cannot fit the safe area, so a large scale is fitted rather
    /// than clipped. The result always lies inside the 20-point safe inset
    /// (or a smaller inset on tiny displays).
    func frame(for canvas: CGSize, on screen: PlacementScreen) -> CGRect {
        let safeArea = Self.safeArea(on: screen)
        let size = Self.windowSize(for: canvas, scale: scale, in: safeArea)
        guard size.width > 0, size.height > 0 else {
            return CGRect(origin: safeArea.origin, size: .zero)
        }

        let spanX = max(0, safeArea.width - size.width)
        let spanY = max(0, safeArea.height - size.height)
        return CGRect(
            x: safeArea.minX + CGFloat(Self.clampPosition(x)) * spanX,
            y: safeArea.minY + CGFloat(Self.clampPosition(y)) * spanY,
            width: size.width,
            height: size.height
        )
    }

    /// A new placement after dragging the clock with the pointer at `pointer`.
    ///
    /// `grab` is the fraction of the window held by the pointer (0...1 in each
    /// axis, normally the fraction at mouse-down). The display under the
    /// pointer wins; in the gap between displays the previously resolved
    /// display is kept so the clock does not jump across screens. The result
    /// is clamped inside the safe area, snaps flush near an edge, records the
    /// destination ID, and keeps the current scale.
    func dragged(pointer: CGPoint, grab: CGPoint, canvas: CGSize, screens: [PlacementScreen]) -> DesktopPlacement {
        guard pointer.x.isFinite, pointer.y.isFinite, !screens.isEmpty else { return self }
        guard let destination = Self.screen(under: pointer, in: screens, preferred: resolvedScreen(in: screens)) else {
            return self
        }

        let safeArea = Self.safeArea(on: destination)
        let size = Self.windowSize(for: canvas, scale: scale, in: safeArea)
        guard size.width > 0, size.height > 0 else { return self }

        let anchor = Self.clampedGrab(grab)
        let spanX = max(0, safeArea.width - size.width)
        let spanY = max(0, safeArea.height - size.height)

        var origin = CGPoint(
            x: pointer.x - anchor.x * size.width,
            y: pointer.y - anchor.y * size.height
        )
        origin.x = min(max(origin.x, safeArea.minX), safeArea.minX + spanX)
        origin.y = min(max(origin.y, safeArea.minY), safeArea.minY + spanY)

        if spanX > 0 {
            let threshold = min(Self.edgeSnap, spanX / 2)
            if origin.x <= safeArea.minX + threshold {
                origin.x = safeArea.minX
            } else if origin.x >= safeArea.minX + spanX - threshold {
                origin.x = safeArea.minX + spanX
            }
        }
        if spanY > 0 {
            let threshold = min(Self.edgeSnap, spanY / 2)
            if origin.y <= safeArea.minY + threshold {
                origin.y = safeArea.minY
            } else if origin.y >= safeArea.minY + spanY - threshold {
                origin.y = safeArea.minY + spanY
            }
        }

        let normalizedX = spanX > 0 ? Double((origin.x - safeArea.minX) / spanX) : 0.5
        let normalizedY = spanY > 0 ? Double((origin.y - safeArea.minY) / spanY) : 0.5
        return DesktopPlacement(displayID: destination.id, x: normalizedX, y: normalizedY, scale: scale)
    }

    // MARK: Geometry helpers

    /// The visible frame inset by the safe margin. The margin shrinks on tiny
    /// displays so a usable area still exists.
    private static func safeArea(on screen: PlacementScreen) -> CGRect {
        var rect = screen.visibleFrame
        if !isUsable(rect) { rect = screen.frame }
        guard isUsable(rect) else { return .zero }
        // A 20-point margin is the normal case. Below roughly 80 points in
        // either axis it shrinks to a quarter of the smaller dimension so a
        // usable area (and therefore a visible clock) still exists.
        let inset = min(safeInset, min(rect.width, rect.height) / 4)
        return rect.insetBy(dx: inset, dy: inset)
    }

    private static func windowSize(for canvas: CGSize, scale: DesktopScale, in safeArea: CGRect) -> CGSize {
        guard isUsable(safeArea) else { return .zero }

        let multiplier = CGFloat(scale.rawValue)
        var desired = CGSize(
            width: (canvas.width.isFinite ? max(0, canvas.width) : 0) * multiplier,
            height: (canvas.height.isFinite ? max(0, canvas.height) : 0) * multiplier
        )
        if desired.width <= 0 { desired.width = minimumWindowSize.width }
        if desired.height <= 0 { desired.height = minimumWindowSize.height }

        // At most fill the safe area. Applying one common factor preserves
        // the layout's aspect ratio instead of squashing it.
        let maximumFit = min(safeArea.width / desired.width, safeArea.height / desired.height)
        let fit = min(1, maximumFit)
        // A tiny canvas becomes a minimum viable window when there is room;
        // this can never exceed the safe area because `floorFit` is capped by
        // `maximumFit`.
        let floorFit = min(maximumFit, max(minimumWindowSize.width / desired.width,
                                           minimumWindowSize.height / desired.height))
        let applied = max(fit, floorFit)
        return CGSize(width: desired.width * applied, height: desired.height * applied)
    }

    private static func screen(under pointer: CGPoint, in screens: [PlacementScreen],
                               preferred: PlacementScreen?) -> PlacementScreen? {
        if let hit = screens.first(where: { $0.frame.contains(pointer) }) {
            return hit
        }
        // The pointer is outside every display. Staying on the previous
        // display is less surprising than jumping to a neighbor.
        if let preferred { return preferred }
        return screens.min {
            distanceSquared(from: pointer, to: $0.frame) < distanceSquared(from: pointer, to: $1.frame)
        }
    }

    private static func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return dx * dx + dy * dy
    }

    private static func isUsable(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0
    }

    // MARK: Input sanitizing

    private static func cleanDisplayID(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func clampPosition(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    private static func clampedGrab(_ point: CGPoint) -> CGPoint {
        func component(_ value: CGFloat) -> CGFloat {
            guard value.isFinite else { return 0.5 }
            return min(max(value, 0), 1)
        }
        return CGPoint(x: component(point.x), y: component(point.y))
    }

    private static func double(_ defaults: UserDefaults, _ key: String) -> Double {
        (defaults.object(forKey: key) as? NSNumber)?.doubleValue ?? 0
    }

    private static func scale(_ defaults: UserDefaults, _ key: String) -> DesktopScale {
        guard let number = defaults.object(forKey: key) as? NSNumber else { return .standard }
        return DesktopScale.closest(to: number.doubleValue)
    }
}

// MARK: - Verification

/// Error used by the deterministic placement self-check.
enum DesktopPlacementError: LocalizedError {
    case verificationFailed(String)

    var errorDescription: String? {
        switch self {
        case .verificationFailed(let reason): return reason
        }
    }
}

/// Deterministic self-check for this module. It uses a UUID-named,
/// throw-away `UserDefaults` suite and synthetic screens only; it never reads
/// or writes the running app's preferences. Call it from the app's local
/// smoke test (`--smoke-test`).
func verifyDesktopPlacement() throws {
    func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw DesktopPlacementError.verificationFailed(message) }
    }
    func near(_ lhs: CGFloat, _ rhs: CGFloat, tolerance: CGFloat = 0.01) -> Bool {
        abs(lhs - rhs) <= tolerance
    }
    func near(_ lhs: Double, _ rhs: Double, tolerance: Double = 0.001) -> Bool {
        abs(lhs - rhs) <= tolerance
    }

    // MARK: Choices and titles

    try require(DesktopScale.allCases.map(\.rawValue) == [0.75, 1, 1.25, 1.5],
                "The desktop scale choices or their raw values changed.")
    try require(DesktopScale.allCases.map(\.title) == ["75%", "100%", "125%", "150%"],
                "The desktop scale titles no longer show their percentages.")

    // MARK: Preferences, migration and round-trip

    let suite = "local.nekomaci.desktop-placement-test.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else {
        throw DesktopPlacementError.verificationFailed("Could not create an isolated preferences suite.")
    }
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    defaults.set("right", forKey: PlacementKey.legacyCorner)
    let migratedRight = DesktopPlacement(defaults: defaults)
    try require(migratedRight.displayID == nil && migratedRight.x == 1 && migratedRight.y == 0
                && migratedRight.scale == .standard,
                "The legacy right-corner preference did not migrate to the right edge.")

    defaults.removeObject(forKey: PlacementKey.legacyCorner)
    let migratedLeft = DesktopPlacement(defaults: defaults)
    try require(migratedLeft.x == 0 && migratedLeft.y == 0,
                "The missing legacy corner preference did not migrate to the left edge.")

    let saved = DesktopPlacement(displayID: "home-id", x: 0.25, y: 0.7, scale: .large)
    saved.save(to: defaults)
    // Coordinates now exist, so the old corner preference must be ignored.
    defaults.set("right", forKey: PlacementKey.legacyCorner)
    let restored = DesktopPlacement(defaults: defaults)
    try require(restored == saved, "A saved placement did not round-trip exactly.")
    try require(restored.displayID == "home-id" && restored.scale == .large
                && near(restored.x, 0.25) && near(restored.y, 0.7),
                "A saved placement restored the wrong display, position or scale.")

    DesktopPlacement().save(to: defaults)
    try require(defaults.object(forKey: PlacementKey.displayID) == nil,
                "Following the primary display did not clear the saved display ID.")

    let sanitized = DesktopPlacement(displayID: "  ", x: .nan, y: 4, scale: .small)
    try require(sanitized.displayID == nil && sanitized.x == 0 && sanitized.y == 1 && sanitized.scale == .small,
                "Invalid placement inputs were not sanitized.")
    let infinite = DesktopPlacement(x: .infinity, y: -.infinity)
    try require(infinite.x == 0 && infinite.y == 0,
                "Non-finite placement inputs were not sanitized.")

    defaults.removePersistentDomain(forName: suite)
    defaults.set(0.8, forKey: PlacementKey.x)
    defaults.set(0.3, forKey: PlacementKey.y)
    defaults.set(1.3, forKey: PlacementKey.scale)
    let remapped = DesktopPlacement(defaults: defaults)
    try require(remapped.scale == .large && near(remapped.x, 0.8) && near(remapped.y, 0.3),
                "An unsupported saved scale was not mapped to the nearest supported scale.")
    defaults.set(4, forKey: PlacementKey.x)
    defaults.set(-2, forKey: PlacementKey.y)
    let clamped = DesktopPlacement(defaults: defaults)
    try require(clamped.x == 1 && clamped.y == 0,
                "Out-of-range saved positions were not clamped.")

    // MARK: Screen resolution

    let primary = PlacementScreen(id: "primary", name: "Built-in",
                                  frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                  visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 850))
    let studio = PlacementScreen(id: "studio", name: "Studio",
                                 frame: CGRect(x: -1920, y: -120, width: 1920, height: 1080),
                                 visibleFrame: CGRect(x: -1920, y: -120, width: 1920, height: 1055))
    let screens = [primary, studio]

    let absentHome = DesktopPlacement(displayID: "travelling", x: 0.25, y: 0.4, scale: .large)
    try require(absentHome.resolvedScreen(in: screens) == primary,
                "A missing home display did not fall back to the primary display.")
    try require(absentHome.displayID == "travelling",
                "Resolving a missing home display mutated the saved display ID.")
    let returnedHome = PlacementScreen(id: "travelling", name: "Returned",
                                       frame: CGRect(x: 1440, y: 0, width: 1280, height: 800),
                                       visibleFrame: CGRect(x: 1440, y: 0, width: 1280, height: 800))
    try require(absentHome.resolvedScreen(in: [primary, returnedHome]) == returnedHome,
                "The original home display was not restored when it returned.")
    try require(DesktopPlacement().resolvedScreen(in: screens) == primary,
                "A primary-following placement did not resolve to the primary display.")
    try require(DesktopPlacement().resolvedScreen(in: []) == nil,
                "An empty screen list did not resolve to no screen.")

    // MARK: Frame math

    let primarySafe = primary.visibleFrame.insetBy(dx: 20, dy: 20)
    let studioSafe = studio.visibleFrame.insetBy(dx: 20, dy: 20)

    let bottomRight = DesktopPlacement(x: 1, y: 0)
    let bottomRightFrame = bottomRight.frame(for: CGSize(width: 400, height: 200), on: primary)
    try require(near(bottomRightFrame.maxX, primarySafe.maxX)
                && near(bottomRightFrame.minY, primarySafe.minY)
                && near(bottomRightFrame.width, 400) && near(bottomRightFrame.height, 200),
                "A right/bottom placement did not sit against the safe edges.")

    let centered = DesktopPlacement(displayID: "studio", x: 0.5, y: 0.5)
    let centeredFrame = centered.frame(for: CGSize(width: 400, height: 300), on: studio)
    try require(near(centeredFrame.midX, studioSafe.midX) && near(centeredFrame.midY, studioSafe.midY),
                "A centered placement was not centered in a negatively positioned display.")

    let bottomLeft = DesktopPlacement(displayID: "studio", x: 0, y: 0)
    let bottomLeftFrame = bottomLeft.frame(for: CGSize(width: 400, height: 300), on: studio)
    try require(near(bottomLeftFrame.minX, studioSafe.minX) && near(bottomLeftFrame.minY, studioSafe.minY)
                && bottomLeftFrame.minX < 0 && bottomLeftFrame.minY < 0,
                "The negative-coordinate display math did not use its negative origin.")

    let topRight = DesktopPlacement(displayID: "studio", x: 1, y: 1)
    let topRightFrame = topRight.frame(for: CGSize(width: 400, height: 300), on: studio)
    try require(near(topRightFrame.maxX, studioSafe.maxX) && near(topRightFrame.maxY, studioSafe.maxY),
                "A right/top placement did not reach the safe corner of a secondary display.")

    // A tiny display: the inset shrinks, the scale is fitted, never clipped.
    let tiny = PlacementScreen(id: "tiny", name: "Tiny",
                               frame: CGRect(x: 300, y: 200, width: 120, height: 90),
                               visibleFrame: CGRect(x: 300, y: 200, width: 120, height: 90))
    let tinySafe = tiny.visibleFrame.insetBy(dx: 20, dy: 20)
    let oversized = DesktopPlacement(displayID: "tiny", x: 1, y: 1, scale: .extraLarge)
    let tinyFrame = oversized.frame(for: CGSize(width: 800, height: 600), on: tiny)
    try require(tinyFrame.width > 0 && tinyFrame.height > 0,
                "A tiny display produced an empty clock frame.")
    try require(tinyFrame.minX >= tinySafe.minX - 0.001 && tinyFrame.maxX <= tinySafe.maxX + 0.001
                && tinyFrame.minY >= tinySafe.minY - 0.001 && tinyFrame.maxY <= tinySafe.maxY + 0.001,
                "A large scale was clipped instead of fitted into a tiny display.")
    try require(near(tinyFrame.width / tinyFrame.height, 800 / 600, tolerance: 0.002),
                "Fitting the clock to a tiny display changed its aspect ratio.")
    try require(near(tinyFrame.maxX, tinySafe.maxX) && near(tinyFrame.maxY, tinySafe.maxY),
                "A top-right placement on a tiny display was not flush with the safe corner.")

    let degenerateFrame = DesktopPlacement(displayID: "tiny")
        .frame(for: CGSize(width: 1, height: 1), on: tiny)
    try require(degenerateFrame.width >= DesktopPlacement.minimumWindowSize.width
                && degenerateFrame.height >= DesktopPlacement.minimumWindowSize.height
                && degenerateFrame.width <= tinySafe.width + 0.001
                && degenerateFrame.height <= tinySafe.height + 0.001,
                "A degenerate canvas did not receive a minimum viable, unclipped frame.")

    // MARK: Drag behavior

    let dragA = PlacementScreen(id: "drag-a", name: "Drag A",
                                frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800))
    let dragB = PlacementScreen(id: "drag-b", name: "Drag B",
                                frame: CGRect(x: 1500, y: 0, width: 1000, height: 800),
                                visibleFrame: CGRect(x: 1500, y: 0, width: 1000, height: 800))
    let dragScreens = [dragA, dragB]
    let canvas = CGSize(width: 200, height: 100)
    let aSafe = dragA.visibleFrame.insetBy(dx: 20, dy: 20)
    let bSafe = dragB.visibleFrame.insetBy(dx: 20, dy: 20)

    let homeB = DesktopPlacement(displayID: "drag-b", x: 0.5, y: 0.5, scale: .large)
    let moved = homeB.dragged(pointer: CGPoint(x: 2000, y: 400),
                              grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(moved.displayID == "drag-b" && moved.scale == .large,
                "Dragging did not record the display under the pointer or keep the scale.")
    let movedFrame = moved.frame(for: canvas, on: dragB)
    try require(near(movedFrame.midX, 2000, tolerance: 0.5) && near(movedFrame.midY, 400, tolerance: 0.5),
                "A grabbed drag did not keep the pointer on the same spot of the clock.")

    let jumped = homeB.dragged(pointer: CGPoint(x: 500, y: 400),
                               grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(jumped.displayID == "drag-a",
                "Dragging over another display did not follow the pointer.")
    try require(near(jumped.frame(for: canvas, on: dragA).midX, 500, tolerance: 0.5),
                "The clock did not land under the pointer on the new display.")

    let homeA = DesktopPlacement(displayID: "drag-a", x: 0.5, y: 0.5)
    let inGapB = homeB.dragged(pointer: CGPoint(x: 1200, y: 400),
                               grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(inGapB.displayID == "drag-b",
                "A pointer in the gap jumped away from the previous display.")
    try require(near(inGapB.frame(for: canvas, on: dragB).minX, bSafe.minX, tolerance: 0.5) && inGapB.x == 0,
                "A drag into the display gap was not clamped and snapped to the safe edge.")
    let inGapA = homeA.dragged(pointer: CGPoint(x: 1200, y: 400),
                               grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(inGapA.displayID == "drag-a",
                "The previous display was not preferred while the pointer was in a gap.")

    let snapped = homeA.dragged(pointer: CGPoint(x: 125, y: 400),
                                grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(snapped.x == 0 && near(snapped.frame(for: canvas, on: dragA).minX, aSafe.minX),
                "A drag within the snap threshold did not snap to the safe edge.")
    let free = homeA.dragged(pointer: CGPoint(x: 155, y: 400),
                             grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(free.x > 0 && near(free.frame(for: canvas, on: dragA).minX, aSafe.minX + 35, tolerance: 0.5),
                "A drag just outside the snap threshold was still snapped.")
    let rightSnapped = homeA.dragged(pointer: CGPoint(x: 890, y: 400),
                                     grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(near(rightSnapped.x, 1) && near(rightSnapped.frame(for: canvas, on: dragA).maxX, aSafe.maxX),
                "A drag near the right edge did not snap flush.")

    let clampedDrag = homeA.dragged(pointer: CGPoint(x: -400, y: -400),
                                    grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    let clampedDragFrame = clampedDrag.frame(for: canvas, on: dragA)
    try require(clampedDrag.x == 0 && clampedDrag.y == 0
                && near(clampedDragFrame.minX, aSafe.minX) && near(clampedDragFrame.minY, aSafe.minY),
                "A drag far outside the displays was not clamped into the safe area.")

    let invalidPointer = homeB.dragged(pointer: CGPoint(x: CGFloat.nan, y: 400),
                                       grab: CGPoint(x: 0.5, y: 0.5), canvas: canvas, screens: dragScreens)
    try require(invalidPointer == homeB, "A non-finite pointer moved the clock.")
    let invalidGrab = homeB.dragged(pointer: CGPoint(x: 2000, y: 400),
                                    grab: CGPoint(x: CGFloat.nan, y: 2), canvas: canvas, screens: dragScreens)
    try require(invalidGrab.x.isFinite && invalidGrab.y.isFinite
                && (0...1).contains(invalidGrab.x) && (0...1).contains(invalidGrab.y),
                "Invalid grab fractions produced an invalid placement.")
}
