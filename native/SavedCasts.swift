import Foundation

/// Persists one distinct, validated cast per layout. Missing or malformed entries
/// fall back to that layout's ClockFace default; strings, booleans and floats are rejected.
struct SavedCasts {
    private let defaults: UserDefaults
    private let poseCount: Int
    private var casts: [ClockLayout: [Int]]
    private static let defaultsByLayout: [ClockLayout: [Int]] = [.gang: [4, 0, 2, 6, 5], .clock: [0, 2, 6, 5], .small: [4], .desk: [0, 2, 9, 8, 5, 7]]

    /// `poseCount` must supply a pose for every slot; the renderer provides ten.
    init(defaults: UserDefaults, poseCount: Int) {
        precondition(poseCount >= ClockLayout.allCases.map(\.spriteCount).max() ?? 0, "SavedCasts needs one pose per layout slot.")
        self.defaults = defaults
        self.poseCount = poseCount
        casts = Dictionary(uniqueKeysWithValues: ClockLayout.allCases.map { layout in
            let stored = defaults.object(forKey: Self.key(layout))
            return (layout, stored.flatMap { Self.validate($0, layout: layout, poseCount: poseCount) }
                          ?? Self.fallback(layout, poseCount: poseCount))
        })
    }

    subscript(_ layout: ClockLayout) -> [Int] {
        casts[layout] ?? Self.fallback(layout, poseCount: poseCount)
    }

    /// Replaces and saves `layout`'s cast. Whenever another valid cast exists the
    /// result differs from the previous one, even when every pose is in use.
    mutating func shuffle(_ layout: ClockLayout) {
        let previous = casts[layout] ?? Self.fallback(layout, poseCount: poseCount)
        guard let next = Self.shuffled(previous, count: layout.spriteCount, poseCount: poseCount) else { return }
        casts[layout] = next
        defaults.set(next, forKey: Self.key(layout))
    }

    fileprivate static func key(_ layout: ClockLayout) -> String { "clockCast.\(layout.rawValue)" }
    private static func fallback(_ layout: ClockLayout, poseCount: Int) -> [Int] {
        let ported = defaultsByLayout[layout] ?? []
        return isValid(ported, count: layout.spriteCount, poseCount: poseCount) ? ported : Array(0..<layout.spriteCount)
    }
    private static func isValid(_ cast: [Int], count: Int, poseCount: Int) -> Bool {
        cast.count == count && Set(cast).count == count && cast.allSatisfy { $0 >= 0 && $0 < poseCount }
    }
    private static func validate(_ stored: Any, layout: ClockLayout, poseCount: Int) -> [Int]? {
        guard let array = stored as? [Any], array.count == layout.spriteCount else { return nil }
        var cast: [Int] = [], seen = Set<Int>()
        for element in array {
            // Booleans bridge to NSNumber; intValue would also truncate floats.
            guard let number = element as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
                  !CFNumberIsFloatType(number), number.compare(NSNumber(value: 0)) != .orderedAscending,
                  number.compare(NSNumber(value: poseCount)) == .orderedAscending,
                  seen.insert(number.intValue).inserted else { return nil }
            cast.append(number.intValue)
        }
        return cast
    }
    private static func shuffled(_ previous: [Int], count: Int, poseCount: Int) -> [Int]? {
        var poses: [Int]
        if poseCount > count {
            poses = Array((0..<poseCount).shuffled().prefix(count))
            if poses == previous, let unseen = (0..<poseCount).first(where: { !previous.contains($0) }) {
                poses[Int.random(in: 0..<count)] = unseen // changes the cast without a repeat
            }
        } else {
            guard count > 1 else { return nil } // one pose, one possible cast
            poses = Array(0..<poseCount).shuffled()
            if poses == previous { poses.swapAt(0, 1) }
        }
        return poses != previous && isValid(poses, count: count, poseCount: poseCount) ? poses : nil
    }
}

/// Uses throw-away preferences suites only; never the app's real defaults.
func verifySavedCasts() throws {
    let suite = "local.nekomaci.saved-casts-test.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { throw PrototypeError("Could not create isolated test preferences.") }
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite)
    let poseCount = 10
    let expected: [ClockLayout: [Int]] = [.gang: [4, 0, 2, 6, 5], .clock: [0, 2, 6, 5], .small: [4], .desk: [0, 2, 9, 8, 5, 7]]
    func require(_ condition: Bool, _ message: String) throws { guard condition else { throw PrototypeError(message) } }
    func relaunch() -> SavedCasts { SavedCasts(defaults: UserDefaults(suiteName: suite) ?? defaults, poseCount: poseCount) }

    var saved = SavedCasts(defaults: defaults, poseCount: poseCount)
    for layout in ClockLayout.allCases {
        try require(saved[layout] == expected[layout], "Fresh \(layout.rawValue) cast \(saved[layout]) is not the ported default.")
        var previous = saved[layout]
        for round in 0..<12 {
            let before = Dictionary(uniqueKeysWithValues: ClockLayout.allCases.map { ($0, saved[$0]) })
            saved.shuffle(layout)
            let next = saved[layout]
            try require(next.count == layout.spriteCount && Set(next).count == next.count && next.allSatisfy { (0..<poseCount).contains($0) },
                        "\(layout.rawValue) shuffle \(round) produced an invalid cast \(next).")
            try require(next != previous, "\(layout.rawValue) shuffle \(round) was a no-op.")
            let restored = relaunch()
            for other in ClockLayout.allCases {
                if other != layout { try require(saved[other] == before[other], "Shuffling \(layout.rawValue) changed \(other.rawValue).") }
                try require(restored[other] == saved[other], "\(layout.rawValue) shuffle \(round): \(other.rawValue) did not persist intact.")
            }
            previous = next
        }
    }

    let kept = Dictionary(uniqueKeysWithValues: ClockLayout.allCases.filter { $0 != .clock }.map { ($0, saved[$0]) })
    let bad: [(String, Any)] = [
        ("string", "0,2,6,5"), ("number", 6), ("dictionary", ["poses": [0, 2, 6, 5]]), ("wrong count", [0, 2, 6]),
        ("duplicate", [0, 2, 2, 5]), ("negative", [0, 2, -1, 5]), ("out of range", [0, 2, 6, 10]),
        ("numeric strings", ["0", "2", "6", "5"]), ("mixed string", [0, "2", 6, 5] as [Any]),
        ("booleans", [true, false, true, false]), ("mixed boolean", [0, true, 6, 5] as [Any]),
        ("floats", [0.0, 2.0, 6.0, 5.0]), ("mixed float", [0, 2, 6.0, 5] as [Any]),
        ("nested arrays", [[0, 2], [6, 5]] as [Any])
    ]
    for (name, value) in bad {
        defaults.set(value, forKey: SavedCasts.key(.clock))
        let loaded = relaunch()
        try require(loaded[.clock] == expected[.clock], "Bad clock data (\(name)) was accepted as \(loaded[.clock]).")
        for (layout, cast) in kept {
            try require(loaded[layout] == cast, "Bad clock data (\(name)) disturbed \(layout.rawValue).")
        }
    }
    var healed = relaunch()
    healed.shuffle(.clock)
    try require(healed[.clock] != expected[.clock] && healed[.clock].count == 4 && Set(healed[.clock]).count == 4,
                "Shuffling after bad clock data did not produce a new valid cast: \(healed[.clock]).")
    let restored = relaunch()
    try require(restored[.clock] == healed[.clock], "The healed clock cast did not persist.")
    for (layout, cast) in kept {
        try require(restored[layout] == cast, "Healing clock disturbed \(layout.rawValue).")
    }
}
