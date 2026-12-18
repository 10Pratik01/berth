import Foundation

enum Stripe {
    static let zeroDecimal: Set = ["bif", "clp", "djf", "gnf", "jpy", "kmf", "krw", "mga", "pyg", "rwf", "vnd", "vuv", "xaf", "xof", "xpf"]
    static let threeDecimal: Set = ["bhd", "jod", "kwd", "omr", "tnd"]

    struct Amount: Decodable, Equatable { var amount: Int; var currency: String }
    struct Balance: Decodable { var available: [Amount]; var pending: [Amount] }

    static func format(_ value: Amount, locale: Locale = .current) -> String {
        let code = value.currency.lowercased()
        var digits = 2
        if zeroDecimal.contains(code) { digits = 0 } else if threeDecimal.contains(code) { digits = 3 }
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

enum AppGroup {
    /// Running apps to hide so only the group stays in view.
    static func others(_ running: [URL], group: [URL]) -> [URL] {
        let keep = Set(group.map(\.standardizedFileURL.path))
        return running.filter { !keep.contains($0.standardizedFileURL.path) }
    }
}

struct Track: Equatable {
    var player: String
    var title: String
    var artist: String
    var playing: Bool

    /// From the notification Music or Spotify posts when playback changes; nil once it stops.
    init?(player: String, info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String
        guard state == "Playing" || state == "Paused", let title = info["Name"] as? String, !title.isEmpty else { return nil }
        self.init(player: player, title: title, artist: info["Artist"] as? String ?? "", playing: state == "Playing")
    }

    /// From the script that asks a player what it is doing: state, title and artist on separate lines.
    init?(player: String, script output: String) {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 3, ["playing", "paused"].contains(lines[0]), !lines[1].isEmpty else { return nil }
        self.init(player: player, title: lines[1], artist: lines[2], playing: lines[0] == "playing")
    }

    init(player: String, title: String, artist: String, playing: Bool) {
        self.player = player; self.title = title; self.artist = artist; self.playing = playing
    }
}

enum Stats {
    static func percent(_ part: Double, of whole: Double) -> Double { whole > 0 ? min(max(part / whole, 0), 1) : 0 }

    /// Interface counters are 32-bit and wrap around after 4 GB.
    static func delta(_ now: UInt32, since before: UInt32) -> UInt64 { UInt64(now &- before) }

    static func speed(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1024 ? "0 KB/s" : ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .memory) + "/s"
    }
}

extension Track {
    /// What the browser script found in a YouTube Music tab: "js" plus state, title and artist when the
    /// browser lets Berth run JavaScript, otherwise "title" plus the tab's title. `sound` says whether the browser is playing.
    init?(browser: String, output: String, sound: Bool) {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2 else { return nil }
        let fallback = "YouTube Music"
        if lines[0] == "js", lines.count >= 4 {
            let state = lines[1]
            let playing = state == "playing" || (state != "paused" && sound)
            self.init(player: browser, title: lines[2].isEmpty ? fallback : lines[2], artist: lines[3], playing: playing)
        } else if lines[0] == "title" {
            var title = lines[1...].joined(separator: " ")
            for suffix in [" - YouTube Music", " – YouTube Music", fallback] where title.hasSuffix(suffix) { title.removeLast(suffix.count) }
            title = title.trimmingCharacters(in: .whitespaces)
            self.init(player: browser, title: title.isEmpty ? fallback : title, artist: "", playing: sound)
        } else { return nil }
    }
}

/// One clipboard entry: text, or files copied in Finder.
struct Clip: Equatable, Hashable {
    var text: String?
    var files: [URL] = []
}

enum ClipHistory {
    /// Markers password managers and other apps put on copies that must not be remembered (see nspasteboard.org).
    static let privateTypes: Set = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]

    static func shouldKeep(types: [String]) -> Bool { privateTypes.isDisjoint(with: types) }

    /// Newest first, each entry once, at most `limit` entries.
    static func adding(_ clip: Clip, to list: [Clip], limit: Int) -> [Clip] {
        guard clip.text.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? !clip.files.isEmpty else { return list }
        return Array(([clip] + list.filter { $0 != clip }).prefix(max(limit, 1)))
    }
}

/// Open-Meteo's forecast, and how to show its weather codes.
enum Weather {
    struct Forecast: Decodable, Equatable {
        struct Now: Decodable, Equatable {
            var temperature_2m: Double
            var weather_code: Int
            var is_day: Int
        }
        struct Days: Decodable, Equatable {
            var time: [String]
            var weather_code: [Int]
            var temperature_2m_max: [Double]
            var temperature_2m_min: [Double]
        }
        var current: Now
        var daily: Days
    }

    struct Place: Decodable, Hashable {
        var name: String
        var latitude: Double
        var longitude: Double
        var country: String?
        var admin1: String?
        var label: String { [name, admin1, country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }
    }
    struct Places: Decodable { var results: [Place]? }

    static func forecastURL(base: URL, latitude: Double, longitude: Double, fahrenheit: Bool) -> URL {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        parts.queryItems = [
            .init(name: "latitude", value: String(latitude)), .init(name: "longitude", value: String(longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "4"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
        ]
        return parts.url ?? base
    }

    static func searchURL(base: URL, name: String) -> URL {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        parts.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "6"), .init(name: "format", value: "json")]
        return parts.url ?? base
    }

    /// WMO weather interpretation codes, as Open-Meteo uses them.
    static func describe(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Overcast"
        case 45, 48: "Fog"
        case 51...57: "Drizzle"
        case 61...67, 80...82: "Rain"
        case 71...77, 85, 86: "Snow"
        case 95...99: "Thunderstorm"
        default: "Unknown"
        }
    }

    static func symbol(_ code: Int, day: Bool = true) -> String {
        switch code {
        case 0: day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "questionmark.circle"
        }
    }

    static func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }
}

/// Web services Berth uses, listed under BerthServices in Info.plist so they can be changed, for example to a
/// self-hosted Open-Meteo, without touching the code. The Stripe address is deliberately not here: keys only ever go to Stripe.
enum Services {
    static func url(_ name: String, in bundle: Bundle = .main) -> URL? {
        (bundle.object(forInfoDictionaryKey: "BerthServices") as? [String: String])?[name].flatMap(URL.init(string:))
    }
}

extension Error {
    /// True for a load that was stopped on purpose, which is not worth reporting.
    var isCancellation: Bool { self is CancellationError || (self as? URLError)?.code == .cancelled }
}
