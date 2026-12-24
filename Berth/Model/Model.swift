import CoreGraphics
import Foundation

protocol Choice: RawRepresentable, CaseIterable, Codable, Hashable where RawValue == String {}
extension Choice {
    /// "onlyFocus" -> "Only focus"
    var label: String {
        let words = rawValue.reduce(into: "") { $0 += $1.isUppercase ? " " + $1.lowercased() : String($1) }
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

enum Edge: String, Choice { case bottom, top, left, right
    var isVertical: Bool { self == .left || self == .right }
}
enum Placement: String, Choice { case fixed, floating }
enum HideStyle: String, Choice { case slide, fade }
enum Background: String, Choice { case blur, glass, solid }
enum Material: String, Choice { case light, medium, strong }
enum Effect: String, Choice { case none, snow, fireworks }
enum AppMode: String, Choice { case menuBar, dockIcon, both }
enum ClickAction: String, Choice { case focus, focusOrMinimize }
enum PreviewSort: String, Choice { case recent, title, position }
enum FolderView: String, Choice { case finder, stack }
enum ClockClick: String, Choice { case nothing, calendar }
enum LiveMode: String, Choice { case runningApps, wholeDock }
enum Stat: String, Choice { case processor, memory, battery, network, disk }

enum WidgetKind: String, Choice {
    case clock, spacer, divider, link, finder, trash, folderStack, shelf, publicIP, stripe, pet, liveDock, spaceApps, appGroup, nowPlaying, systemStats, privacy, clipboard, weather
    var title: String {
        switch self {
        case .link: "Website"
        case .folderStack: "Folder stack"
        case .publicIP: "Public IP"
        case .stripe: "Stripe balance"
        case .liveDock: "Live macOS Dock"
        case .spaceApps: "Apps in this Space"
        case .appGroup: "App group"
        case .nowPlaying: "Now playing"
        case .systemStats: "System stats"
        case .privacy: "Camera & mic"
        case .clipboard: "Clipboard history"
        default: label
        }
    }
    var symbol: String {
        switch self {
        case .clock: "clock"
        case .spacer: "arrow.left.and.right"
        case .divider: "line.diagonal"
        case .link: "globe"
        case .finder: "folder"
        case .trash: "trash"
        case .folderStack: "square.stack"
        case .shelf: "tray"
        case .publicIP: "network"
        case .stripe: "creditcard"
        case .pet: "cat"
        case .liveDock: "dock.rectangle"
        case .spaceApps: "macwindow.on.rectangle"
        case .appGroup: "square.grid.2x2"
        case .nowPlaying: "music.note"
        case .systemStats: "gauge.with.dots.needle.50percent"
        case .privacy: "video.badge.ellipsis"
        case .clipboard: "doc.on.clipboard"
        case .weather: "cloud.sun"
        }
    }
}

struct RGBA: Codable, Hashable {
    var r = 0.0
    var g = 0.0
    var b = 0.0
    var a = 1.0
}

struct WidgetConfig: Codable, Equatable {
    /// Kept as text so a widget from a newer version survives a load and save.
    var kind: String
    var type: WidgetKind? { WidgetKind(rawValue: kind) }

    var use24Hour = true
    var showSeconds = false
    var showDate = true
    var dateFormat = ""
    var timeZone = ""
    var clockClick = ClockClick.calendar

    var length = 0.5
    var thickness = 1.0
    var color = RGBA(r: 0.6, g: 0.6, b: 0.6)

    var link = ""
    var symbol = ""

    var folders: [URL] = []
    var alwaysNewWindow = false

    var showCount = true

    var files: [URL] = []
    var copyFiles = true
    var keepAfterQuit = true

    var refreshMinutes = 15.0

    var petStats = true
    var petName = "Miso"
    var fedAt = Date()
    var playedAt = Date()

    var liveMode = LiveMode.runningApps
    var excluded: [String] = []
    var click = ClickAction.focusOrMinimize
    var includeMinimized = true

    var apps: [URL] = []
    var hideOthers = false

    /// Now playing: also show every other app making sound, such as browsers.
    var allSources = false

    var historySize = 20.0
    /// Clipboard history: new screenshots go on the clipboard and into the history.
    var screenshots = true

    var place = ""
    var latitude = 0.0
    var longitude = 0.0
    var fahrenheit = false

    var stat = Stat.processor
    var statSeconds = 2.0

    init(kind: String) { self.kind = kind }
}

struct DockItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: URL?
    var widget: WidgetConfig?
    var customName = ""
    var icon = ""
    var showName = false
    var hideExtension = true
    var tint: RGBA?
    // Folders open as a stack of their files, like Downloads in the macOS Dock.
    var folderView = FolderView.stack

    var title: String {
        if !customName.isEmpty { return customName }
        if let widget { return widget.type?.title ?? "Unknown widget" }
        guard let url else { return "Missing item" }
        return hideExtension ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }
}

struct Hotkey: Codable, Equatable { var keyCode: UInt32; var modifiers: UInt32; var label: String }

struct ScreenID: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var vendor: UInt32 = 0
    var model: UInt32 = 0
    var serial: UInt32 = 0

    /// The display's UUID wins. If it changed, accept the same hardware only when that is unambiguous.
    func match(in connected: [ScreenID]) -> ScreenID? {
        if let exact = connected.first(where: { $0.id == id }) { return exact }
        let similar = connected.filter { $0.vendor == vendor && $0.model == model && $0.serial == serial }
        return similar.count == 1 ? similar[0] : nil
    }
}

struct Dock: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var items: [DockItem] = []
    var visible = true

    var iconSize = 48.0
    var spacing = 8.0
    var background = Background.blur
    var material = Material.medium
    var color = RGBA(r: 0.15, g: 0.15, b: 0.17)
    var opacity = 1.0
    var cornerRadius = 16.0
    var border = true
    var borderWidth = 1.0
    var borderColor = RGBA(r: 1, g: 1, b: 1, a: 0.25)
    var tint: RGBA?
    var showName = false
    var showHandle = true
    var effect = Effect.none
    var magnify = false
    /// How big the icon under the pointer grows, as a multiple of its size.
    var magnifyScale = 1.6

    var placement = Placement.floating
    var edge = Edge.bottom
    /// 0...1 along the edge.
    var along = 0.5
    var margin = 8.0
    var fullWidth = false
    var vertical = false
    var locked = false
    /// In order of preference; empty means the main screen.
    var screens: [ScreenID] = []
    /// Bottom-left corner in screen coordinates; nil means centred at the bottom of the main screen.
    var origin: CGPoint?
    var onDesktop = false

    var autohide = false
    var hideDelay = 0.6
    /// How the dock hides automatically.
    var hideStyle = HideStyle.slide
    /// When false, windows made large are kept off the dock's edge, like the macOS Dock.
    var windowsOverlap = true
    var collapsible = false
    var collapsed = false
    var expandOnHover = false
    var hideInFullscreen = true
    var hotkey: Hotkey?
    var hideAfterHotkey = false
    /// Desktop numbers on the dock's screen, counted from 1. Empty means every desktop.
    var desktops: [Int] = []
    /// Bundle identifiers. When not empty, the dock shows only while one of these apps is in front.
    var frontApps: [String] = []

    var isVertical: Bool { placement == .fixed ? edge.isVertical : vertical }
    var keepsWindowsClear: Bool { placement == .fixed && !autohide && !onDesktop && !windowsOverlap }

    /// A dropped document pins its folder, so clicking it goes back there; apps, folders and links are kept as they are.
    static func pinned(_ url: URL) -> URL {
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == false else { return url }
        return url.deletingLastPathComponent()
    }

    /// Returns false when the item is already in the dock.
    @discardableResult
    mutating func add(_ url: URL) -> Bool {
        if !url.isFileURL {
            guard Link.url(url.absoluteString) != nil else { return false }
            var widget = WidgetConfig(kind: WidgetKind.link.rawValue)
            widget.link = url.absoluteString
            items.append(DockItem(widget: widget))
            return true
        }
        guard !items.contains(where: { $0.url?.standardizedFileURL == url.standardizedFileURL }) else { return false }
        items.append(DockItem(url: url))
        return true
    }

    /// `desktop` is 0 for a full-screen app's Space and nil when unknown; unknown never hides a dock.
    func allowed(desktop: Int?, frontApp: String?) -> Bool {
        if !desktops.isEmpty, let desktop, !desktops.contains(desktop) { return false }
        if !frontApps.isEmpty, let frontApp, !frontApps.contains(frontApp) { return false }
        return true
    }

    mutating func move(_ id: UUID, by offset: Int) {
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        let to = min(max(from + offset, 0), items.count - 1)
        items.insert(items.remove(at: from), at: to)
    }

    mutating func move(_ id: UUID, onto target: UUID) {
        guard let from = items.firstIndex(where: { $0.id == id }), let to = items.firstIndex(where: { $0.id == target }) else { return }
        move(id, by: to - from)
    }
}

enum Link {
    static func url(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed.contains("://") ? trimmed : "https://" + trimmed),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else { return nil }
        return url
    }
}

struct AppSettings: Codable, Equatable {
    var mode = AppMode.menuBar
    var showManagerOnLaunch = true
    var click = ClickAction.focusOrMinimize
    var snapping = true
    var reserveOnMove = false
    var hideNativeDock = false

    var badges = false
    var fullBadgeCount = false
    var badgeExcluded: [String] = []

    var previews = false
    var previewDelay = 0.4
    var previewHideDelay = 0.3
    var previewWidth = 200.0
    var previewColumns = 4.0
    var compactThreshold = 8.0
    var forceCompact = false
    var previewTitles = true
    var previewMinimized = true
    var previewSort = PreviewSort.recent
    var previewExcluded: [String] = []
}

/// A named set of docks to show; every other dock is hidden when it is applied.
struct Profile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var shown: [UUID] = []
    var hotkey: Hotkey?
}

struct SavedState: Codable, Equatable {
    static let currentVersion = 1
    var version = currentVersion
    var docks: [Dock] = []
    var settings = AppSettings()
    var knownScreens: [ScreenID] = []
    /// Trash path -> original path, for files Berth put in the Trash.
    var trashOrigins: [String: String] = [:]
    var profiles: [Profile] = []

    @discardableResult
    mutating func saveProfile(named name: String) -> UUID {
        let profile = Profile(name: name, shown: docks.filter(\.visible).map(\.id))
        profiles.append(profile)
        return profile.id
    }

    mutating func apply(_ profile: Profile) {
        for index in docks.indices { docks[index].visible = profile.shown.contains(docks[index].id) }
    }

    func isActive(_ profile: Profile) -> Bool {
        Set(docks.filter(\.visible).map(\.id)) == Set(profile.shown.filter { id in docks.contains { $0.id == id } })
    }
}
