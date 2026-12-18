import XCTest

final class ModelTests: XCTestCase {
    private var folder: URL!
    private var file: StateFile { StateFile(url: folder.appending(path: "state.json")) }

    override func setUp() { folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testAddSkipsDuplicatesAndMoveClamps() {
        var dock = Dock(name: "A")
        XCTAssertTrue(dock.add(URL(filePath: "/a")))
        XCTAssertFalse(dock.add(URL(filePath: "/a")))
        dock.add(URL(filePath: "/b"))
        dock.move(dock.items[0].id, by: 9)
        XCTAssertEqual(dock.items.map(\.url?.path), ["/b", "/a"])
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

    func testNewerFileIsNotOverwritten() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"version\":99}".utf8).write(to: file.url)
        XCTAssertEqual(try file.load(), SavedState())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.contains("unreadable") })
    }

    func testMoveOnto() {
        var dock = Dock(name: "A")
        ["/a", "/b", "/c"].forEach { dock.add(URL(filePath: $0)) }
        dock.move(dock.items[0].id, onto: dock.items[2].id)
        XCTAssertEqual(dock.items.map(\.url?.path), ["/b", "/c", "/a"])
        dock.move(dock.items[2].id, onto: dock.items[0].id)
        XCTAssertEqual(dock.items.map(\.url?.path), ["/a", "/b", "/c"])
    }

    func testLinksAcceptOnlyWebAddresses() {
        XCTAssertEqual(Link.url("example.com")?.absoluteString, "https://example.com")
        XCTAssertNil(Link.url("javascript://alert"))
        XCTAssertNil(Link.url("file:///etc/passwd"))
        XCTAssertNil(Link.url(""))
    }
}
