import Foundation

enum Stripe {
    static let zeroDecimal: Set = ["bif", "clp", "djf", "gnf", "jpy", "kmf", "krw", "mga", "pyg", "rwf", "vnd", "vuv", "xaf", "xof", "xpf"]
    static let threeDecimal: Set = ["bhd", "jod", "kwd", "omr", "tnd"]

    struct Amount: Decodable, Equatable { var amount: Int; var currency: String }
    struct Balance: Decodable { var available: [Amount]; var pending: [Amount] }

    static func format(_ value: Amount, locale: Locale = .current) -> String {
        let code = value.currency.lowercased()
        let digits = zeroDecimal.contains(code) ? 0 : threeDecimal.contains(code) ? 3 : 2
        let amount = Decimal(value.amount) / pow(Decimal(10), digits)
        return amount.formatted(.currency(code: code.uppercased()).precision(.fractionLength(digits)).locale(locale))
    }

    static func isRestrictedKey(_ key: String) -> Bool { key.hasPrefix("rk_live_") || key.hasPrefix("rk_test_") }
}

enum Pet {
    /// 1 right after care, 0 once `hours` have passed.
    static func level(since date: Date, now: Date, hours: Double) -> Double {
        min(max(1 - now.timeIntervalSince(date) / (hours * 3600), 0), 1)
    }

    enum Mood { case walking, sitting, asleep, happy, sad }
    struct Pose: Hashable { var mood: Mood; var step = 0; var blink = false }
    struct Frame {
        var pose: Pose
        /// 0...1 across the widget.
        var travel = 0.0
        var hop = 0.0
        var mirrored = false
        /// Seconds until the picture changes; nil when it never does.
        var next: Double?
    }

    /// Once a minute: a 12-second walk, a sit, then a nap. Slower moods need fewer pictures per second.
    static func frame(at date: Date, playedAt: Date, sad: Bool, still: Bool) -> Frame {
        if still { return Frame(pose: Pose(mood: sad ? .sad : .sitting)) }
        let time = date.timeIntervalSinceReferenceDate
        func step(_ perSecond: Double) -> Int { Int((time * perSecond).rounded(.down).truncatingRemainder(dividingBy: 8)) }
        if (0..<3).contains(date.timeIntervalSince(playedAt)) {
            return Frame(pose: Pose(mood: .happy, step: step(10)), hop: abs(sin(time * 9)) * 1.6, next: 0.1)
        }
        if sad { return Frame(pose: Pose(mood: .sad, step: step(1)), next: 1) }
        let cycle = time.truncatingRemainder(dividingBy: 60)
        if cycle < 12 {
            return Frame(pose: Pose(mood: .walking, step: step(8)), travel: 1 - abs(1 - cycle / 6), mirrored: cycle >= 6, next: 0.125)
        }
        if cycle < 32 {
            let beat = step(2)
            return Frame(pose: Pose(mood: .sitting, step: beat, blink: beat == 5), next: 0.5)
        }
        return Frame(pose: Pose(mood: .asleep, step: step(1)), next: 1)
    }
}

enum Badge {
    static func text(_ raw: String, full: Bool) -> String {
        guard !full, let number = Int(raw.filter(\.isNumber)), number > 99 else { return raw }
        return "99+"
    }
}

/// Changes the macOS Dock's auto-hide settings, remembering the user's own values first.
struct NativeDockPrefs {
    static let keys = ["autohide", "autohide-delay", "autohide-time-modifier"]
    static let snapshotKey = "nativeDockSnapshot"
    var defaults: UserDefaults
    var read: (String) -> Any?
    var write: (String, Any?) -> Void

    var isHidden: Bool { defaults.dictionary(forKey: Self.snapshotKey) != nil }

    /// Returns true when the Dock must restart.
    func hide() -> Bool {
        guard !isHidden else { return false }
        var snapshot: [String: Any] = [:]
        for key in Self.keys { snapshot[key] = read(key) }
        defaults.set(snapshot, forKey: Self.snapshotKey)
        write("autohide", true)
        write("autohide-delay", 1000.0)
        write("autohide-time-modifier", 0.0)
        return true
    }

    func restore() -> Bool {
        guard let snapshot = defaults.dictionary(forKey: Self.snapshotKey) else { return false }
        for key in Self.keys { write(key, snapshot[key]) }
        defaults.removeObject(forKey: Self.snapshotKey)
        return true
    }
}
