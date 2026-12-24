import XCTest

final class ModelTests: XCTestCase {
    private var folder: URL!
    private var file: StateFile { StateFile(url: folder.appending(path: "state.json")) }

    override func setUp() { folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }
    private func item(_ name: String) -> URL { folder.appending(path: name) }

    func testAddSkipsDuplicatesAndMoveClamps() {
        var dock = Dock(name: "A")
        XCTAssertTrue(dock.add(item("a")))
        XCTAssertFalse(dock.add(item("a")))
        dock.add(item("b"))
        dock.move(dock.items[0].id, by: 9)
        XCTAssertEqual(dock.items.map(\.url?.lastPathComponent), ["b", "a"])
    }

    func testRoundTrip() throws {
        XCTAssertEqual(try file.load(), SavedState())
        let state = SavedState(docks: [Dock(name: "A", origin: CGPoint(x: 1, y: 2))])
        try file.save(state)
        XCTAssertEqual(try file.load(), state)
    }

    func testCorruptFileIsKeptAndBackupUsed() throws {
        let first = SavedState(docks: [Dock(name: "A")])
        try file.save(first)
        try file.save(SavedState())
        try Data("broken".utf8).write(to: file.url)
        XCTAssertEqual(try file.load(), first)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("unreadable") }
        XCTAssertEqual(kept.count, 1)
    }

    func testOldFileGainsDefaultsAndUnknownWidgetSurvives() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let json = "{\"version\":1,\"docks\":[{\"id\":\"\(id)\",\"name\":\"Old\",\"iconSize\":60,\"items\":[{\"id\":\"\(id)\",\"widget\":{\"kind\":\"hologram\"}}]}]}"
        try Data(json.utf8).write(to: file.url)
        let state = try file.load()
        XCTAssertEqual(state.docks[0].iconSize, 60)
        XCTAssertTrue(state.docks[0].hideInFullscreen)
        XCTAssertNil(state.docks[0].items[0].widget?.type)
        try file.save(state)
        XCTAssertEqual(try file.load().docks[0].items[0].widget?.kind, "hologram")
    }

    func testOldKeepClearSwitchTurnsOverlapOff() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = "{\"version\":1,\"settings\":{\"reserveSpace\":true},\"docks\":[{\"id\":\"\(UUID().uuidString)\",\"name\":\"Old\",\"items\":[]}]}"
        try Data(json.utf8).write(to: file.url)
        XCTAssertFalse(try file.load().docks[0].windowsOverlap)
        XCTAssertTrue(Dock(name: "New").windowsOverlap)
    }

    func testDroppedFilePinsItsFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = item("note.txt")
        try Data().write(to: file)
        XCTAssertEqual(Dock.pinned(file).standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(Dock.pinned(folder), folder)
        XCTAssertEqual(Dock.pinned(URL(string: "https://example.com")!).absoluteString, "https://example.com")
    }

    func testNewerFileIsNotOverwritten() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"version\":99}".utf8).write(to: file.url)
        XCTAssertEqual(try file.load(), SavedState())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.contains("unreadable") })
    }

    func testMoveOnto() {
        var dock = Dock(name: "A")
        ["a", "b", "c"].forEach { dock.add(item($0)) }
        dock.move(dock.items[0].id, onto: dock.items[2].id)
        XCTAssertEqual(dock.items.map(\.url?.lastPathComponent), ["b", "c", "a"])
        dock.move(dock.items[2].id, onto: dock.items[0].id)
        XCTAssertEqual(dock.items.map(\.url?.lastPathComponent), ["a", "b", "c"])
    }

    func testLinksAcceptOnlyWebAddresses() {
        XCTAssertEqual(Link.url("example.com")?.absoluteString, "https://example.com")
        XCTAssertNil(Link.url("javascript://alert"))
        XCTAssertNil(Link.url("file:///etc/passwd"))
        XCTAssertNil(Link.url(""))
    }

    func testProfilesShowOnlyTheirDocksAndSurviveAReload() throws {
        var state = SavedState(docks: [Dock(name: "A"), Dock(name: "B", visible: false), Dock(name: "C")])
        let work = state.saveProfile(named: "Work")
        XCTAssertEqual(state.profiles[0].shown, [state.docks[0].id, state.docks[2].id])
        state.docks[1].visible = true
        XCTAssertFalse(state.isActive(state.profiles[0]))
        state.apply(state.profiles[0])
        XCTAssertEqual(state.docks.map(\.visible), [true, false, true])
        XCTAssertTrue(state.isActive(state.profiles[0]))
        // A deleted dock left in a profile does not make it look inactive.
        state.docks.remove(at: 2)
        XCTAssertTrue(state.isActive(state.profiles[0]))
        try file.save(state)
        XCTAssertEqual(try file.load().profiles.first?.id, work)

        // A profile saved without a field that a later version added still loads.
        let json = "{\"version\":1,\"docks\":[],\"profiles\":[{\"id\":\"\(work.uuidString)\",\"name\":\"Old\"}]}"
        try Data(json.utf8).write(to: file.url)
        XCTAssertEqual(try file.load().profiles.map(\.name), ["Old"])
    }

    func testDesktopAndAppRules() {
        var dock = Dock(name: "A")
        XCTAssertTrue(dock.allowed(desktop: 2, frontApp: "x"))
        dock.desktops = [1, 3]
        XCTAssertTrue(dock.allowed(desktop: 3, frontApp: nil))
        XCTAssertFalse(dock.allowed(desktop: 2, frontApp: nil))
        XCTAssertFalse(dock.allowed(desktop: 0, frontApp: nil), "a full-screen app's Space is not one of the chosen desktops")
        XCTAssertTrue(dock.allowed(desktop: nil, frontApp: nil), "unknown never hides")
        dock.frontApps = ["com.figma.Desktop"]
        XCTAssertTrue(dock.allowed(desktop: 1, frontApp: "com.figma.Desktop"))
        XCTAssertFalse(dock.allowed(desktop: 1, frontApp: "com.apple.Safari"))
        XCTAssertFalse(Visibility(context: false).isVisible)
    }

    func testSpacesNumbersDesktopsAndSkipsFullScreenApps() {
        let list: [[String: Any]] = [
            ["Display Identifier": "A", "Current Space": ["ManagedSpaceID": 9], "Spaces": [["ManagedSpaceID": 3, "type": 0], ["ManagedSpaceID": 7, "type": 4], ["ManagedSpaceID": 9, "type": 0]]],
            ["Display Identifier": "B", "Current Space": ["ManagedSpaceID": 7], "Spaces": [["ManagedSpaceID": 1, "type": 0], ["ManagedSpaceID": 7, "type": 4]]],
        ]
        let all = Spaces.parse(list)
        XCTAssertEqual(all["A"], Spaces.Display(desktop: 2, count: 2))
        XCTAssertEqual(all["B"], Spaces.Display(desktop: 0, count: 1))
        XCTAssertEqual(Spaces.display("B", in: all)?.desktop, 0)
        XCTAssertNil(Spaces.display("Z", in: all), "an unknown screen with several displays matches nothing")
        XCTAssertEqual(Spaces.display("Z", in: ["Main": Spaces.Display(desktop: 1, count: 3)])?.count, 3)
    }
}
