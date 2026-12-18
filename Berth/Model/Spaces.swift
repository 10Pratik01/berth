import Foundation

/// Which desktop each display shows. macOS has no public API for this, so it is read from SkyLight;
/// if a macOS update removes it, `current()` returns nil and desktop rules stop hiding docks.
enum Spaces {
    struct Display: Equatable {
        /// Counted from 1; 0 while a full-screen app has the display.
        var desktop: Int
        var count: Int
    }

    private typealias Connection = @convention(c) () -> Int32
    private typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let functions: (Connection, Copy)? = {
        // AppKit has already loaded SkyLight, so its functions are found without naming where it lives.
        let loaded = UnsafeMutableRawPointer(bitPattern: -2)
        guard let connection = dlsym(loaded, "SLSMainConnectionID"),
              let copy = dlsym(loaded, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copy, to: Copy.self))
    }()

    /// Keyed by display UUID, or "Main" when all displays share one set of desktops.
    static func current() -> [String: Display]? {
        guard let (connection, copy) = functions,
              let list = copy(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return parse(list)
    }

    static func parse(_ list: [[String: Any]]) -> [String: Display] {
        var result: [String: Display] = [:]
        for entry in list {
            guard let display = entry["Display Identifier"] as? String,
                  let spaces = entry["Spaces"] as? [[String: Any]] else { continue }
            let desktops = spaces.filter { $0["type"] as? Int == 0 }.compactMap { $0["ManagedSpaceID"] as? Int }
            let current = (entry["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int
            result[display] = Display(desktop: current.flatMap { desktops.firstIndex(of: $0) }.map { $0 + 1 } ?? 0, count: desktops.count)
        }
        return result
    }

    static func display(_ screen: String?, in all: [String: Display]) -> Display? {
        screen.flatMap { all[$0] } ?? all["Main"] ?? (all.count == 1 ? all.first?.value : nil)
    }
}
