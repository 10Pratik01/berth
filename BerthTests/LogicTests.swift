import XCTest

final class LogicTests: XCTestCase {
    // A second screen to the left, so coordinates are negative.
    private let area = CGRect(x: -1000, y: 50, width: 1000, height: 800)
    private let size = CGSize(width: 200, height: 60)

    func testEdgesRoundTrip() {
        for edge in Edge.allCases {
            let frame = Geometry.fixedFrame(size: size, edge: edge, along: 0.25, margin: 5, in: area)
            XCTAssertTrue(area.contains(frame))
            let found = Geometry.nearestEdge(frame, in: area)
            XCTAssertEqual(found.edge, edge)
            XCTAssertEqual(found.along, 0.25, accuracy: 0.001)
        }
    }

    func testOversizedDockStaysAtStart() {
        let frame = Geometry.fixedFrame(size: CGSize(width: 2000, height: 60), edge: .bottom, along: 0.5, margin: 0, in: area)
        XCTAssertEqual(frame.minX, area.minX)
    }

    func testSnap() {
        XCTAssertEqual(Geometry.snap(CGRect(x: -992, y: 300, width: 200, height: 60), in: area).minX, -1000)
        XCTAssertEqual(Geometry.snap(CGRect(x: -900, y: 300, width: 200, height: 60), in: area).minX, -900)
    }

    func testClearMovesWindowOffDock() {
        let window = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let docks: [(Edge, CGRect)] = [(.bottom, CGRect(x: 300, y: 8, width: 400, height: 60)), (.top, CGRect(x: 300, y: 730, width: 400, height: 60)),
                                       (.left, CGRect(x: 8, y: 200, width: 60, height: 400)), (.right, CGRect(x: 930, y: 200, width: 60, height: 400))]
        for (edge, dock) in docks {
            let result = Geometry.clear(window, of: dock, edge: edge)
            XCTAssertNotNil(result)
            XCTAssertFalse(result!.intersects(dock))
            XCTAssertTrue(window.contains(result!))
            XCTAssertNil(Geometry.clear(result!, of: dock, edge: edge))
        }
        XCTAssertNil(Geometry.clear(CGRect(x: 300, y: 0, width: 300, height: 190), of: docks[0].1, edge: .bottom), "would become too small")
    }

    func testFlipIsItsOwnInverse() {
        let rect = CGRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(Geometry.flip(Geometry.flip(rect, primaryHeight: 900), primaryHeight: 900), rect)
    }

    func testTuckedIsJustPastTheEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let dock = CGRect(x: 300, y: 4, width: 400, height: 60)
        XCTAssertEqual(Geometry.tucked(dock, edge: .bottom, screen: screen), CGRect(x: 300, y: -60, width: 400, height: 60))
        XCTAssertEqual(Geometry.tucked(dock, edge: .top, screen: screen).minY, 800)
        XCTAssertEqual(Geometry.tucked(dock, edge: .left, screen: screen).maxX, 0)
        XCTAssertEqual(Geometry.tucked(dock, edge: .right, screen: screen).minX, 1000)
    }

    func testStripCoversTheWholeEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let dock = CGRect(x: 300, y: 8, width: 400, height: 60)
        XCTAssertEqual(Geometry.strip(dock, edge: .bottom, screen: screen), CGRect(x: 0, y: 0, width: 1000, height: 68))
        // A window beside the dock, not over it, is still kept off the edge.
        let window = CGRect(x: 0, y: 0, width: 250, height: 800)
        XCTAssertEqual(Geometry.clear(window, of: Geometry.strip(dock, edge: .bottom, screen: screen), edge: .bottom)?.minY, 74)
    }

    func testVisibility() {
        XCTAssertTrue(Visibility().isVisible)
        XCTAssertFalse(Visibility(autohide: true).isVisible)
        XCTAssertTrue(Visibility(autohide: true, revealed: true).isVisible)
        XCTAssertFalse(Visibility(fullscreen: true, autohide: true, revealed: true).isVisible)
        XCTAssertTrue(Visibility(fullscreen: true, hideInFullscreen: false).isVisible)
        XCTAssertTrue(Visibility(wanted: false, focusShows: true).isVisible)
        XCTAssertFalse(Visibility(focusShows: true, focusHides: true).isVisible)
        XCTAssertFalse(Visibility(screenConnected: false).isVisible)
    }

    func testIdenticalMonitors() {
        let a = ScreenID(id: "A", name: "Dell", vendor: 1, model: 2, serial: 0)
        let b = ScreenID(id: "B", name: "Dell", vendor: 1, model: 2, serial: 0)
        let old = ScreenID(id: "old", name: "Dell", vendor: 1, model: 2, serial: 0)
        XCTAssertEqual(b.match(in: [a, b]), b)
        XCTAssertEqual(old.match(in: [a]), a)
        XCTAssertNil(old.match(in: [a, b]), "ambiguous")
        XCTAssertNil(old.match(in: []))
    }

    func testStripeAmounts() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(Stripe.format(.init(amount: 123456, currency: "usd"), locale: us), "$1,234.56")
        XCTAssertEqual(Stripe.format(.init(amount: -50, currency: "usd"), locale: us), "-$0.50")
        XCTAssertEqual(Stripe.format(.init(amount: 1234, currency: "jpy"), locale: us), "¥1,234")
        XCTAssertTrue(Stripe.format(.init(amount: 1234, currency: "kwd"), locale: us).hasSuffix("1.234"))
        XCTAssertFalse(Stripe.isRestrictedKey("sk_live_x"))
    }

    func testPetAndBadge() {
        let now = Date()
        XCTAssertEqual(Pet.level(since: now.addingTimeInterval(-3600), now: now, hours: 2), 0.5, accuracy: 0.001)
        XCTAssertEqual(Pet.level(since: .distantPast, now: now, hours: 2), 0)
        XCTAssertEqual(Badge.text("120", full: false), "99+")
        XCTAssertEqual(Badge.text("120", full: true), "120")
        XCTAssertEqual(Badge.text("•", full: false), "•")
    }

    func testNativeDockSettingsComeBack() {
        let suite = "berth-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var dock: [String: Any] = ["autohide": false, "autohide-delay": 0.3]
        let prefs = NativeDockPrefs(defaults: defaults, read: { dock[$0] }, write: { dock[$0] = $1 })
        XCTAssertFalse(prefs.restore(), "nothing to restore yet")
        XCTAssertTrue(prefs.hide())
        XCTAssertEqual(dock["autohide"] as? Bool, true)
        XCTAssertFalse(prefs.hide(), "a second hide must not overwrite the saved values")
        XCTAssertTrue(prefs.restore())
        XCTAssertEqual(dock["autohide"] as? Bool, false)
        XCTAssertEqual(dock["autohide-delay"] as? Double, 0.3)
        XCTAssertNil(dock["autohide-time-modifier"])
        XCTAssertFalse(prefs.restore())
    }

    func testPetMovesSmoothlyAndRests() {
        let start = Date(timeIntervalSinceReferenceDate: 6000)
        func frame(_ seconds: Double, sad: Bool = false, still: Bool = false) -> Pet.Frame {
            Pet.frame(at: start.addingTimeInterval(seconds), playedAt: .distantPast, sad: sad, still: still)
        }
        XCTAssertEqual(frame(0).travel, 0)
        XCTAssertEqual(frame(6).travel, 1, accuracy: 0.001)
        XCTAssertEqual(frame(11.99).travel, 0, accuracy: 0.01)
        XCTAssertFalse(frame(3).mirrored)
        XCTAssertTrue(frame(9).mirrored)
        XCTAssertEqual(frame(20).pose.mood, .sitting)
        XCTAssertEqual(frame(40).pose.mood, .asleep)
        XCTAssertEqual(frame(3, sad: true).pose.mood, .sad)
        XCTAssertNil(frame(3, still: true).next)
        XCTAssertEqual(Pet.frame(at: start, playedAt: start.addingTimeInterval(-1), sad: true, still: false).pose.mood, .happy)
    }

    func testAppGroupHidesOnlyAppsOutsideTheGroup() {
        let apps = FileManager.default.temporaryDirectory
        let running = [apps.appending(path: "Safari.app"), apps.appending(path: "Mail.app", directoryHint: .isDirectory), apps.appending(path: "Notes.app")]
        let others = AppGroup.others(running, group: [apps.appending(path: "Mail.app", directoryHint: .notDirectory), apps.appending(path: "Xcode.app")])
        XCTAssertEqual(others.map(\.lastPathComponent), ["Safari.app", "Notes.app"])
    }

    func testTrackFromAnnouncementAndScript() {
        let playing = Track(player: "p", info: ["Player State": "Playing", "Name": "Song", "Artist": "Band"])
        XCTAssertEqual(playing, Track(player: "p", title: "Song", artist: "Band", playing: true))
        XCTAssertEqual(Track(player: "p", info: ["Player State": "Paused", "Name": "Song"])?.playing, false)
        XCTAssertNil(Track(player: "p", info: ["Player State": "Stopped", "Name": "Song"]))
        XCTAssertNil(Track(player: "p", info: ["Player State": "Playing"]))
        XCTAssertEqual(Track(player: "p", script: "playing\nSong\nBand"), playing)
        XCTAssertEqual(Track(player: "p", script: "paused\nSong\n")?.artist, "")
        XCTAssertNil(Track(player: "p", script: "stopped\n\n"))
        XCTAssertNil(Track(player: "p", script: ""))
    }

    func testStatsArithmetic() {
        XCTAssertEqual(Stats.delta(10, since: 4), 6)
        XCTAssertEqual(Stats.delta(5, since: UInt32.max - 4), 10, "counters wrap after 4 GB")
        XCTAssertEqual(Stats.percent(5, of: 0), 0)
        XCTAssertEqual(Stats.percent(15, of: 10), 1)
        XCTAssertEqual(Stats.speed(100), "0 KB/s")
        XCTAssertTrue(Stats.speed(2 * 1024 * 1024).hasPrefix("2"))
    }

    func testYouTubeMusicTab() {
        let b = "com.brave.Browser"
        XCTAssertEqual(Track(browser: b, output: "js\nplaying\nSong\nBand", sound: false), Track(player: b, title: "Song", artist: "Band", playing: true))
        XCTAssertEqual(Track(browser: b, output: "js\npaused\nSong\nBand", sound: true)?.playing, false)
        XCTAssertEqual(Track(browser: b, output: "js\nnone\n\n", sound: true), Track(player: b, title: "YouTube Music", artist: "", playing: true), "no media session yet")
        XCTAssertEqual(Track(browser: b, output: "title\nSong - YouTube Music", sound: true), Track(player: b, title: "Song", artist: "", playing: true))
        XCTAssertEqual(Track(browser: b, output: "title\nYouTube Music", sound: false)?.title, "YouTube Music")
        XCTAssertNil(Track(browser: b, output: "", sound: true), "no YouTube Music tab")
    }

    func testMagnificationPeaksUnderThePointerAndStaysPut() {
        let centers = [-112.0, -56, 0, 56, 112]
        let lengths = Array(repeating: 48.0, count: 5)
        let middle = Magnify.scales(centers: centers, lengths: lengths, pointer: 0, size: 48, top: 2)
        XCTAssertEqual(middle[2], 2, accuracy: 0.001)
        XCTAssertEqual(middle[1], middle[3], accuracy: 0.001, "symmetric")
        XCTAssertLessThan(middle[1], middle[2])
        XCTAssertEqual(Magnify.scale(distance: 500, size: 48, top: 2), 1)
        // Pointing at the second item of the magnified dock still magnifies that item most.
        let grown = Magnify.scales(centers: centers, lengths: lengths, pointer: -56, size: 48, top: 2)
        let growth = zip(grown, lengths).map { ($0 - 1) * $1 }
        let shownCenter = -56 - growth.reduce(0, +) / 2 + growth[0] + growth[1] / 2
        XCTAssertEqual(shownCenter, -56, accuracy: 6)
        XCTAssertEqual(grown.firstIndex(of: grown.max()!), 1)
        XCTAssertLessThanOrEqual(growth.reduce(0, +), Magnify.room(size: 48, top: 2))
    }

    func testSpreadPushesNeighboursApartEvenly() {
        let centers = [-112.0, -56, 0, 56, 112]
        let lengths = Array(repeating: 48.0, count: 5)
        let spread = Magnify.spread(centers: centers, lengths: lengths, pointer: 0, size: 48, top: 2, strength: 1)
        XCTAssertEqual(spread.shifts[2], 0, accuracy: 0.001, "the item under the pointer stays put")
        XCTAssertEqual(spread.shifts[0], -spread.shifts[4], accuracy: 0.001)
        XCTAssertLessThan(spread.shifts[0], spread.shifts[1])
        // The outer edges move out by half the growth each, so the row grows evenly.
        XCTAssertEqual(spread.shifts[4] + (spread.scales[4] - 1) * 24, spread.growth / 2, accuracy: 0.001)
        let rest = Magnify.spread(centers: centers, lengths: lengths, pointer: 0, size: 48, top: 2, strength: 0)
        XCTAssertEqual(rest.growth, 0)
        XCTAssertEqual(rest.scales, Array(repeating: 1, count: 5))
    }

    func testFitShrinksAtOnceAndGrowsBackOnlyWithRoom() {
        let shrunk = Geometry.fit(current: 1, length: 2000, room: 1000)
        XCTAssertLessThan(2000 * shrunk, 1000)
        XCTAssertEqual(Geometry.fit(current: shrunk, length: 990, room: 1000), shrunk, "close to the edge: leave it")
        XCTAssertEqual(Geometry.fit(current: 0.5, length: 300, room: 1000), 1, "items removed: back to full size")
        XCTAssertEqual(Geometry.fit(current: 1, length: 500, room: 1000), 1)
        XCTAssertEqual(Geometry.fit(current: 1, length: 100_000, room: 1000), 0.25, "never smaller than a quarter")
    }

    func testClipboardHistoryKeepsNewestOnceAndSkipsPasswords() {
        var list: [Clip] = []
        for text in ["a", "b", "a", "c"] { list = ClipHistory.adding(Clip(text: text), to: list, limit: 2) }
        XCTAssertEqual(list.map(\.text), ["c", "a"], "newest first, no duplicates, at most the limit")
        XCTAssertEqual(ClipHistory.adding(Clip(text: "  \n"), to: list, limit: 5), list, "blank copies are ignored")
        XCTAssertEqual(ClipHistory.adding(Clip(files: [FileManager.default.temporaryDirectory.appending(path: "x")]), to: [], limit: 5).count, 1)
        XCTAssertFalse(ClipHistory.shouldKeep(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        XCTAssertTrue(ClipHistory.shouldKeep(types: ["public.utf8-plain-text"]))
    }

    func testWeatherForecastAndCodes() throws {
        let json = """
        {"current":{"temperature_2m":21.6,"weather_code":2,"is_day":0},
         "daily":{"time":["2026-12-18","2026-12-19"],"weather_code":[61,95],"temperature_2m_max":[24.1,22],"temperature_2m_min":[15.5,14]}}
        """
        let forecast = try JSONDecoder().decode(Weather.Forecast.self, from: Data(json.utf8))
        XCTAssertEqual(Weather.degrees(forecast.current.temperature_2m), "22°")
        XCTAssertEqual(Weather.symbol(forecast.current.weather_code, day: false), "cloud.moon.fill")
        XCTAssertEqual(Weather.describe(forecast.daily.weather_code[1]), "Thunderstorm")
        XCTAssertEqual(Weather.describe(1000), "Unknown")
        var server = URLComponents()
        server.scheme = "https"
        server.host = "weather.test"
        let base = try XCTUnwrap(server.url)
        let url = Weather.forecastURL(base: base, latitude: 18.52, longitude: 73.86, fahrenheit: true)
        XCTAssertEqual(url.host(), "weather.test", "the configured service is used")
        XCTAssertTrue(url.absoluteString.contains("temperature_unit=fahrenheit") && url.absoluteString.contains("latitude=18.52"))
        XCTAssertEqual(Weather.Place(name: "Pune", latitude: 0, longitude: 0, country: "India", admin1: "Maharashtra").label, "Pune, Maharashtra, India")
        XCTAssertTrue(Weather.searchURL(base: base, name: "São Paulo").absoluteString.contains("S%C3%A3o"))
    }

    func testScriptsOnlyTargetKnownAppsWithFixedCommands() {
        XCTAssertNotNil(ScriptSource.player("com.spotify.client", PlayerCommand.next.rawValue))
        XCTAssertNotNil(ScriptSource.player("com.apple.Music", ScriptSource.nowPlaying))
        XCTAssertNil(ScriptSource.player("com.apple.Terminal", PlayerCommand.playPause.rawValue), "only known players")
        XCTAssertNil(ScriptSource.player("com.spotify.client", "do shell script \"rm -rf ~\""), "only fixed commands")
        XCTAssertNil(ScriptSource.player("com.spotify.client\" to quit\ntell application \"Finder", "playpause"), "an app id can't smuggle in code")
        XCTAssertNotNil(ScriptSource.web("com.brave.Browser", js: ScriptSource.readJS, fallback: .title))
        XCTAssertNil(ScriptSource.web("com.brave.Browser", js: "alert(document.cookie)", fallback: .title), "only fixed JavaScript")
        XCTAssertNil(ScriptSource.web("com.example.evil", js: ScriptSource.readJS, fallback: .title), "only known browsers")
    }

    func testReleaseVersionsCompareByNumber() {
        XCTAssertTrue(Release.isNewer("v1.5.0", than: "1.4.0"))
        XCTAssertTrue(Release.isNewer("1.10.0", than: "1.9.3"), "numbers, not text")
        XCTAssertTrue(Release.isNewer("1.4.1", than: "1.4"))
        XCTAssertFalse(Release.isNewer("1.4.0", than: "1.4.0"))
        XCTAssertFalse(Release.isNewer("1.3.9", than: "1.4.0"))
        XCTAssertFalse(Release.isNewer("v2.0-beta", than: "1.4.0"), "unreadable tags are never offered")
        XCTAssertEqual(Release.version("v1.5.0"), "1.5.0")
    }

    func testOnlyBerthsOwnReleaseFilesAreDownloaded() {
        XCTAssertTrue(Release.isOwnDownload(URL(string: "https://github.com/10Pratik01/berth/releases/download/v1.5.0/Berth.zip")!))
        XCTAssertFalse(Release.isOwnDownload(URL(string: "https://github.com/someone/berth/releases/download/v9.0.0/Berth.zip")!))
        XCTAssertFalse(Release.isOwnDownload(URL(string: "http://github.com/10Pratik01/berth/releases/download/v1.5.0/Berth.zip")!))
        XCTAssertFalse(Release.isOwnDownload(URL(string: "https://github.com/10Pratik01/berth/releases/download/../../evil/Berth.zip")!))
        XCTAssertFalse(Release.isOwnDownload(URL(string: "https://github.com.evil.example/10Pratik01/berth/releases/download/v1/Berth.zip")!))
    }
}
