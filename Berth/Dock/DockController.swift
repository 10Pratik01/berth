import AppKit
import SwiftUI

@MainActor
final class DockController: NSObject, ObservableObject {
    static var shared: DockController!

    @Published var state: SavedState { didSet { if state != oldValue { stateChanged(from: oldValue) } } }
    /// Not @Published: every dock and item view observes this controller, so announcing each reveal redrew them all.
    /// Only a collapsed dock that expands on hover shows the difference, so only that change is announced.
    private(set) var hovered: Set<UUID> = [] {
        didSet {
            let changed = hovered.symmetricDifference(oldValue)
            if state.docks.contains(where: { changed.contains($0.id) && $0.collapsible && $0.collapsed && $0.expandOnHover }) { objectWillChange.send() }
        }
    }
    @Published private(set) var rejectedHotkeys: [String] = []
    @Published var draggedItem: UUID?
    /// Icon-size factor for docks that would not fit on their screen otherwise.
    @Published private(set) var fit: [UUID: Double] = [:]

    /// Window space for magnified icons while the pointer is over a dock: `along` the dock and `across`, away from its edge.
    struct Reserve: Equatable { var along = 0.0; var across = 0.0 }

    @MainActor private final class Window {
        let panel: DockPanel
        var size = CGSize.zero
        var revealed = false
        var shown = false
        /// Where the window sits while showing; an auto-hidden dock is parked off screen.
        var home = CGRect.zero
        /// Counts slides, so a finished slide that has been overtaken by a newer one does nothing.
        var slide = 0
        var sliding = false
        var dragging = false
        var leftAt: Date?
        var reserve = Reserve()
        /// The reserve included in the window's current frame.
        var applied = Reserve()
        init(panel: DockPanel) { self.panel = panel }
    }

    private let file: StateFile
    private var windows: [UUID: Window] = [:]
    private var focusShow: Set<UUID> = []
    private var focusHide: Set<UUID> = []
    private var fullscreenScreens: Set<String> = []
    private var desktops: [String: Spaces.Display] = [:]
    private var frontApp: String?
    private var monitors: [Any] = []
    private var pointerCheckPending = false
    /// Magnifying docks, told of every pointer move. SwiftUI's own hover updates arrive only about 30 times a second,
    /// which made icons trail the pointer.
    var magnifiers: [UUID: () -> Void] = [:]
    private var leaveTimer: Timer?
    private let frontWindow = FrontWindowWatcher()
    private var saveFailed = false

    init(state: SavedState, file: StateFile) {
        self.state = state
        self.file = file
        super.init()
    }

    func start() {
        rememberScreens()
        syncWindows()
        registerHotkeys()
        NativeDock.apply(hidden: state.settings.hideNativeDock)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(frontChanged), name: name, object: nil)
        }
        frontWindow.changed = { [weak self] in self?.scheduleKeepClear() }
        watchPointer()
        frontChanged()
        // Full screen normally changes the Space, which is an event. This catches games that only cover the screen.
        let slow = Timer.scheduledTimer(timeInterval: 15, target: self, selector: #selector(checkFullscreen), userInfo: nil, repeats: true)
        slow.tolerance = 5
    }

    /// Mouse movement wakes the app, so it is followed only while a dock needs it.
    private func watchPointer() {
        let needed = state.docks.contains { $0.autohide || $0.expandOnHover }
        guard needed == monitors.isEmpty else { return }
        guard needed else {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            return
        }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in self?.pointerEvent() }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] in self?.pointerEvent(); return $0 }) { monitors.append(local) }
    }

    // MARK: Editing

    func dock(_ id: UUID) -> Dock? { state.docks.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout Dock) -> Void) {
        guard let index = state.docks.firstIndex(where: { $0.id == id }) else { return }
        var dock = state.docks[index]
        change(&dock)
        state.docks[index] = dock
    }

    func updateItem(_ item: UUID, in dock: UUID, _ change: (inout DockItem) -> Void) {
        update(dock) { dock in
            if let index = dock.items.firstIndex(where: { $0.id == item }) { change(&dock.items[index]) }
        }
    }

    func updateWidget(_ item: UUID, in dock: UUID, _ change: (inout WidgetConfig) -> Void) {
        updateItem(item, in: dock) { item in
            guard var widget = item.widget else { return }
            change(&widget)
            item.widget = widget
        }
    }

    @discardableResult
    func addDock() -> UUID {
        let dock = Dock(name: "Dock \(state.docks.count + 1)")
        state.docks.append(dock)
        return dock.id
    }

    func duplicate(_ id: UUID) {
        guard var copy = dock(id) else { return }
        copy.id = UUID()
        copy.name += " copy"
        copy.hotkey = nil
        copy.origin = copy.origin.map { CGPoint(x: $0.x + 24, y: $0.y + 24) }
        // Stored keys and shelf files belong to the original widgets.
        copy.items = copy.items.map { var item = $0; item.id = UUID(); item.widget?.files = []; return item }
        state.docks.append(copy)
    }

    func removeDock(_ id: UUID) {
        guard let dock = dock(id), confirm("Remove “\(dock.name)”?", "The apps and files in it are not deleted.", "Remove") else { return }
        dock.items.forEach(cleanUp)
        state.docks.removeAll { $0.id == id }
    }

    func removeItem(_ item: DockItem, from dock: UUID) {
        if item.widget?.type == .shelf, item.widget?.files.isEmpty == false,
           !confirm("Remove the shelf?", "Copies kept on it are moved to the Trash. Original files stay where they are.", "Remove") { return }
        cleanUp(item)
        update(dock) { $0.items.removeAll { $0.id == item.id } }
    }

    private func cleanUp(_ item: DockItem) {
        if item.widget?.type == .stripe { Keychain.delete(item.id.uuidString) }
        if item.widget?.type == .shelf { Shelf.discard(item.widget?.files ?? []) }
    }

    func chooseItems(for id: UUID) {
        let open = NSOpenPanel()
        open.directoryURL = Places.applications
        open.canChooseDirectories = true
        open.allowsMultipleSelection = true
        open.treatsFilePackagesAsDirectories = false
        NSApp.activate()
        guard open.runModal() == .OK else { return }
        update(id) { dock in open.urls.forEach { dock.add($0) } }
    }

    func confirm(_ title: String, _ detail: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    func report(_ error: Error) {
        NSApp.activate()
        NSAlert(error: error).runModal()
    }

    // MARK: Saving

    private func stateChanged(from old: SavedState) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(save), object: nil)
        perform(#selector(save), with: nil, afterDelay: 0.3)
        if old.docks != state.docks { _ = readContext(); syncWindows(); watchPointer(); LiveState.shared.refresh(); followFrontWindow() }
        if old.settings != state.settings { LiveState.shared.refresh(); frontChanged() }
        if old.docks.map(\.hotkey) != state.docks.map(\.hotkey) || old.profiles.map(\.hotkey) != state.profiles.map(\.hotkey) { registerHotkeys() }
        if old.settings.hideNativeDock != state.settings.hideNativeDock { NativeDock.apply(hidden: state.settings.hideNativeDock) }
    }

    @objc func save() {
        do {
            try file.save(state)
            saveFailed = false
        } catch {
            if !saveFailed { saveFailed = true; report(error) }
        }
    }

    // MARK: Windows

    private func syncWindows() {
        for id in windows.keys where dock(id) == nil { windows.removeValue(forKey: id)?.panel.close() }
        for dock in state.docks {
            if windows[dock.id] == nil {
                let id = dock.id
                let view = DockView(dockID: id).environmentObject(self).environmentObject(LiveState.shared)
                    .modifier(SizeReader { [weak self] size in
                        // Resizing the window inside SwiftUI's own layout pass is not allowed.
                        DispatchQueue.main.async { self?.windows[id]?.size = size; self?.layout(id) }
                    })
                windows[id] = Window(panel: DockPanel(content: view))
                windows[id]?.panel.setFrame(CGRect(x: 0, y: 0, width: 10, height: 10), display: false)
                windows[id]?.panel.alphaValue = 0
                windows[id]?.panel.orderFrontRegardless()
            }
            windows[dock.id]?.panel.title = dock.name
            windows[dock.id]?.panel.level = dock.onDesktop ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1) : .floating
            layout(dock.id)
        }
    }

    func screen(for dock: Dock) -> NSScreen? {
        guard !dock.screens.isEmpty else { return NSScreen.screens.first }
        let connected = NSScreen.screens.compactMap(\.identity)
        guard let found = dock.screens.lazy.compactMap({ $0.match(in: connected) }).first else { return nil }
        return NSScreen.screens.first { $0.identity?.id == found.id }
    }

    /// Length of a dock that fills its edge, or nil when it hugs its items.
    func fullLength(_ dock: Dock) -> CGFloat? {
        guard dock.placement == .fixed, dock.fullWidth, !isCollapsed(dock), let area = screen(for: dock)?.visibleFrame else { return nil }
        return (dock.edge.isVertical ? area.height : area.width) - dock.margin * 2
    }

    func iconSize(_ dock: Dock) -> Double { dock.iconSize * (fit[dock.id] ?? 1) }

    /// The side magnified icons grow away from.
    func growEdge(_ dock: Dock) -> Edge {
        if dock.placement == .fixed { return dock.edge }
        return dock.isVertical ? .left : .bottom
    }

    func reserve(_ dock: Dock) -> Reserve {
        guard dock.magnify else { return Reserve() }
        let size = iconSize(dock)
        // Whole points, halved evenly, so the bar can't shift by a fraction of a pixel.
        return Reserve(along: (Magnify.room(size: size, top: dock.magnifyScale) / 2).rounded(.up) * 2, across: ((dock.magnifyScale - 1) * size).rounded(.up))
    }

    /// Grows or shrinks the window at once, in the same moment the icons change, so nothing jumps.
    /// Making room only while magnifying keeps the rest of the time click-through and costs nothing.
    func setMagnifying(_ id: UUID, _ on: Bool) {
        guard let dock = dock(id), let window = windows[id] else { return }
        // The dock's view is always laid out with this room, so only the window changes, and in the same moment.
        window.reserve = on ? reserve(dock) : Reserve()
        layout(id)
    }

    /// The window's frame on screen while it is showing.
    func windowFrame(_ id: UUID) -> CGRect? { frame(of: id) }

    /// While sliding, the window is larger than the bar, so pointer positions measured against it are wrong.
    func isSliding(_ id: UUID) -> Bool { windows[id]?.sliding == true }

    /// Where the dock's whole view is on screen, including room for magnified icons the window may be cutting off.
    func contentFrame(_ id: UUID) -> CGRect? {
        guard let window = windows[id], let host = window.panel.host else { return nil }
        return window.panel.convertToScreen(host.convert(host.bounds, to: nil))
    }

    /// Puts the dock's view so its bar sits at the window's grow edge, centred along the dock: where the bar is
    /// whether or not the window has room for magnified icons. During a slide it is placed in the home-sized
    /// area at the window's top-left, which the slide then moves.
    private func placeContent(_ dock: Dock, _ window: Window) {
        guard let host = window.panel.host, let container = window.panel.contentView else { return }
        let home = window.home.size == .zero ? container.bounds.size : window.home.size
        let size = window.size
        var origin = CGPoint(x: (home.width - size.width) / 2, y: (home.height - size.height) / 2)
        switch growEdge(dock) {
        case .bottom: origin.y = 0
        case .top: origin.y = home.height - size.height
        case .left: origin.x = 0
        case .right: origin.x = home.width - size.width
        }
        origin.y += container.bounds.height - home.height
        host.autoresizingMask = []
        let frame = CGRect(origin: origin, size: size)
        if host.frame != frame { host.frame = frame }
    }

    /// Where the bar itself is on screen, without the room kept for magnified icons.
    func barFrame(_ id: UUID) -> CGRect? {
        guard let dock = dock(id), let window = windows[id] else { return nil }
        return Self.grow(window.panel.frame, by: window.applied, edge: growEdge(dock), vertical: dock.isVertical, sign: -1)
    }

    private static func grow(_ frame: CGRect, by reserve: Reserve, edge: Edge, vertical: Bool, sign: Double) -> CGRect {
        var frame = frame
        let along = reserve.along * sign
        let across = reserve.across * sign
        if vertical { frame.origin.y -= along / 2; frame.size.height += along } else { frame.origin.x -= along / 2; frame.size.width += along }
        switch edge {
        case .bottom: frame.size.height += across
        case .top: frame.origin.y -= across; frame.size.height += across
        case .left: frame.size.width += across
        case .right: frame.origin.x -= across; frame.size.width += across
        }
        return frame
    }

    private func updateFit(_ dock: Dock, length: Double, area: CGRect) {
        let margin = dock.placement == .fixed ? dock.margin : 8
        var room = (dock.isVertical ? area.height : area.width) - margin * 2
        // A dock that fills its edge is always that long, so only real overflow counts for it.
        if dock.magnify, !dock.fullWidth { room -= Magnify.room(size: iconSize(dock), top: dock.magnifyScale) }
        let current = fit[dock.id] ?? 1
        let next = Geometry.fit(current: current, length: length, room: room)
        if next != current { fit[dock.id] = next == 1 ? nil : next }
    }

    func isCollapsed(_ dock: Dock) -> Bool {
        dock.collapsible && dock.collapsed && !(dock.expandOnHover && hovered.contains(dock.id))
    }

    func frame(of id: UUID?) -> CGRect? { id.flatMap { windows[$0]?.shown == true ? windows[$0]?.panel.frame : nil } }

    private func target(_ dock: Dock, size: CGSize) -> CGRect? {
        guard let screen = screen(for: dock) else { return nil }
        let area = screen.visibleFrame
        if dock.placement == .fixed {
            return Geometry.fixedFrame(size: size, edge: dock.edge, along: dock.along, margin: dock.margin, in: area)
        }
        if let origin = dock.origin {
            let frame = CGRect(origin: origin, size: size)
            let allowed = dock.screens.isEmpty ? NSScreen.screens : [screen]
            if allowed.contains(where: { $0.frame.intersects(frame) }) { return frame }
        }
        return Geometry.fixedFrame(size: size, edge: .bottom, along: 0.5, margin: 12, in: area)
    }

    private func layout(_ id: UUID) {
        guard let dock = dock(id), let window = windows[id], window.size.width > 0, !window.dragging else { return }
        let screen = screen(for: dock)
        let visible = Visibility(
            wanted: dock.visible, focusShows: focusShow.contains(id), focusHides: focusHide.contains(id),
            screenConnected: screen != nil, fullscreen: screen?.identity.map { fullscreenScreens.contains($0.id) } ?? false,
            hideInFullscreen: dock.hideInFullscreen, autohide: dock.autohide, revealed: window.revealed,
            context: dock.allowed(desktop: Spaces.display(screen?.identity?.id, in: desktops)?.desktop, frontApp: frontApp)).isVisible
        // The view always includes the full room for magnified icons; the window shows it only while magnifying.
        let room = self.reserve(dock)
        let reserve = window.reserve
        let base = CGSize(width: window.size.width - (dock.isVertical ? room.across : room.along),
                          height: window.size.height - (dock.isVertical ? room.along : room.across))
        if let area = screen?.visibleFrame { updateFit(dock, length: dock.isVertical ? base.height : base.width, area: area) }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // A dock that hides automatically slides off its screen edge, like the macOS Dock, unless set to fade.
        let slide = dock.autohide && dock.hideStyle == .slide && !reduceMotion && screen != nil
        let target = target(dock, size: base).map { Self.grow($0, by: reserve, edge: growEdge(dock), vertical: dock.isVertical, sign: 1) }
        if let target { window.home = target }
        let tucked = target.flatMap { target in screen.map { Geometry.tucked(target, edge: hideEdge(dock, frame: target, screen: $0.frame), screen: $0.frame) } }
        let place = slide && !visible ? tucked : target
        // A slide in progress owns the window's frame until it ends.
        if !window.sliding, visible == window.shown || !slide, let place, window.panel.frame != place {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            window.panel.setFrame(place, display: true)
            placeContent(dock, window)
            CATransaction.commit()
        } else if !window.sliding { placeContent(dock, window) }
        window.applied = reserve
        guard visible != window.shown else {
            // A dock that starts hidden is only on screen, fully transparent, until it has been measured.
            if !visible { window.panel.orderOut(nil) }
            return
        }
        window.shown = visible
        if !visible, Popup.shared.dockID == id { Popup.shared.close() }
        window.panel.ignoresMouseEvents = !visible
        if slide, let target, let tucked {
            return self.slide(id, window, home: target, tucked: tucked, showing: visible)
        }
        if visible { window.panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.18
            window.panel.animator().alphaValue = visible ? 1 : 0
        } completionHandler: {
            // Ordered out so VoiceOver does not find invisible docks.
            MainActor.assumeIsolated {
                guard !window.shown else { return }
                window.panel.orderOut(nil)
                // Later shows may fade in rather than slide, so they need to start from transparent.
                window.panel.alphaValue = 0
            }
        }
    }

    /// Slides the dock's content with Core Animation inside a window that covers both its place and its parking spot.
    /// Moving the window instead made SwiftUI lay out and redraw the dock on every frame; this lays it out twice.
    private func slide(_ id: UUID, _ window: Window, home: CGRect, tucked: CGRect, showing: Bool) {
        guard let host = window.panel.contentView else { return }
        host.wantsLayer = true
        guard let layer = host.layer else { return }
        let cover = home.union(tucked)
        // The content is pinned to the window's top-left corner, so each place is an offset from that corner.
        func offset(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.minX - cover.minX, y: frame.maxY - cover.maxY) }
        let from = window.sliding ? (layer.presentation()?.value(forKeyPath: "transform.translation") as? NSValue).map { CGPoint(x: $0.sizeValue.width, y: $0.sizeValue.height) } ?? offset(showing ? tucked : home)
                                  : offset(showing ? tucked : home)
        let to = offset(showing ? home : tucked)
        window.slide += 1
        let number = window.slide
        window.sliding = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.panel.setFrame(cover, display: false)
        if let dock = dock(id) { placeContent(dock, window) }
        let animation = CABasicAnimation(keyPath: "transform.translation")
        animation.fromValue = NSValue(size: CGSize(width: from.x, height: from.y))
        animation.toValue = NSValue(size: CGSize(width: to.x, height: to.y))
        animation.duration = 0.25
        animation.timingFunction = CAMediaTimingFunction(name: showing ? .easeOut : .easeIn)
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard window.slide == number else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                window.sliding = false
                if !window.shown {
                    // Ordered out so VoiceOver does not find invisible docks; later fades start from transparent.
                    window.panel.orderOut(nil)
                    window.panel.alphaValue = 0
                }
                self?.layout(id)
                layer.removeAnimation(forKey: "slide")
                CATransaction.commit()
            }
        }
        layer.add(animation, forKey: "slide")
        if showing {
            window.panel.alphaValue = 1
            window.panel.orderFrontRegardless()
        }
        CATransaction.commit()
    }

    /// The edge an auto-hidden dock slides behind and is brought back from.
    private func hideEdge(_ dock: Dock, frame: CGRect, screen: CGRect) -> Edge {
        dock.placement == .fixed ? dock.edge : Geometry.nearestEdge(frame, in: screen).edge
    }

    // MARK: Dragging

    func beginDrag(_ id: UUID) {
        guard dock(id)?.locked == false else { return }
        Popup.shared.close()
        windows[id]?.dragging = true
    }

    func drag(_ id: UUID, to origin: CGPoint) {
        guard let window = windows[id], window.dragging else { return }
        var frame = CGRect(origin: origin, size: window.panel.frame.size)
        if state.settings.snapping, let area = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.visibleFrame {
            frame = Geometry.snap(frame, in: area)
        }
        window.panel.setFrameOrigin(frame.origin)
    }

    func endDrag(_ id: UUID) {
        guard let window = windows[id], window.dragging else { return }
        window.dragging = false
        guard let frame = barFrame(id) else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        update(id) { dock in
            dock.origin = frame.origin
            guard let screen else { return }
            if dock.placement == .fixed { (dock.edge, dock.along) = Geometry.nearestEdge(frame, in: screen.visibleFrame) }
            if let identity = screen.identity, dock.placement == .fixed || !dock.screens.isEmpty {
                dock.screens.removeAll { $0.id == identity.id }
                dock.screens.insert(identity, at: 0)
            }
        }
        layout(id)
    }

    // MARK: Hiding

    /// Mice report up to 1,000 moves a second; 20 checks are enough.
    private func pointerEvent() {
        magnifiers.values.forEach { $0() }
        guard !pointerCheckPending else { return }
        pointerCheckPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.pointerCheckPending = false
            self?.checkPointer()
        }
    }

    private func checkPointer() {
        leaveTimer?.invalidate()
        leaveTimer = nil
        var wait: Double?
        let mouse = NSEvent.mouseLocation
        for dock in state.docks where dock.autohide || dock.expandOnHover {
            guard let window = windows[dock.id], let screen = screen(for: dock) else { continue }
            let frame = window.home
            let zone = Geometry.revealZone(frame, edge: hideEdge(dock, frame: frame, screen: screen.frame), screen: screen.frame)
            let inside: Bool
            if !dock.autohide || window.revealed {
                inside = frame.insetBy(dx: -8, dy: -8).contains(mouse)
                    || (Popup.shared.dockID == dock.id && (Popup.shared.pinned || Popup.shared.frame?.insetBy(dx: -8, dy: -16).contains(mouse) == true))
                    || (dock.autohide && zone.contains(mouse))
            } else if dock.placement == .fixed {
                inside = zone.contains(mouse)
            } else {
                inside = frame.contains(mouse) || zone.contains(mouse)
            }
            if inside {
                window.leftAt = nil
                if !window.revealed { window.revealed = true; layout(dock.id) }
                if window.shown, !hovered.contains(dock.id) { hovered.insert(dock.id) }
            } else if window.revealed || hovered.contains(dock.id) {
                let left = window.leftAt ?? Date()
                window.leftAt = left
                if Date().timeIntervalSince(left) >= dock.hideDelay, NSEvent.pressedMouseButtons == 0 {
                    window.revealed = false
                    window.leftAt = nil
                    hovered.remove(dock.id)
                    layout(dock.id)
                } else {
                    wait = min(wait ?? .infinity, max(0.1, dock.hideDelay - Date().timeIntervalSince(left)))
                }
            }
        }
        if let wait {
            leaveTimer = .scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.checkPointer() } }
        }
    }

    @objc private func frontChanged() {
        if readContext() { state.docks.forEach { layout($0.id) } }
        checkFullscreen()
        // The window is still animating when the event arrives, so look again once it has settled.
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(checkFullscreen), object: nil)
        perform(#selector(checkFullscreen), with: nil, afterDelay: 1)
        followFrontWindow()
    }

    private var keepsWindowsClear: Bool { state.docks.contains(where: \.keepsWindowsClear) }

    private func followFrontWindow() {
        frontWindow.follow(keepsWindowsClear ? NSWorkspace.shared.frontmostApplication : nil)
        if keepsWindowsClear { scheduleKeepClear() }
    }

    /// Reads the current desktops and front app for docks limited to them. Returns true when either changed.
    private func readContext() -> Bool {
        let spaces = state.docks.contains { !$0.desktops.isEmpty } ? Spaces.current() ?? [:] : [:]
        // Using Berth's own windows must not hide a dock that is limited to another app.
        let front = NSWorkspace.shared.frontmostApplication.map { $0.processIdentifier == getpid() ? frontApp : $0.bundleIdentifier } ?? frontApp
        guard spaces != desktops || front != frontApp else { return false }
        desktops = spaces
        frontApp = front
        return true
    }

    func applyProfile(_ id: UUID) {
        if let profile = state.profiles.first(where: { $0.id == id }) { state.apply(profile) }
    }

    @objc private func checkFullscreen() {
        let full = state.docks.contains { $0.hideInFullscreen && $0.visible } ? Fullscreen.screens() : []
        if full != fullscreenScreens { fullscreenScreens = full; state.docks.forEach { layout($0.id) } }
    }

    private func scheduleKeepClear() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(keepClear), object: nil)
        perform(#selector(keepClear), with: nil, afterDelay: 0.3)
    }

    func toggle(_ id: UUID) {
        guard let dock = dock(id), let window = windows[id] else { return }
        if dock.autohide && dock.visible {
            window.revealed.toggle()
            // A dock opened from the keyboard stays for a moment even though the pointer is elsewhere.
            window.leftAt = window.revealed ? Date().addingTimeInterval(3) : nil
            layout(id)
            checkPointer()
        } else {
            update(id) { $0.visible.toggle() }
        }
        guard window.shown else { return }
        window.panel.makeKey()
        if dock.hideAfterHotkey, !dock.autohide {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3 + dock.hideDelay) { [weak self] in
                guard window.shown, !window.panel.frame.contains(NSEvent.mouseLocation) else { return }
                self?.update(id) { $0.visible = false }
            }
        }
    }

    func applyFocus(show: Set<UUID>, hide: Set<UUID>) {
        focusShow = show
        focusHide = hide
        state.docks.forEach { layout($0.id) }
    }

    private func registerHotkeys() {
        let docks: [(Hotkey, () -> Void)] = state.docks.compactMap { dock in dock.hotkey.map { ($0, { [weak self] in self?.toggle(dock.id) }) } }
        let profiles: [(Hotkey, () -> Void)] = state.profiles.compactMap { profile in profile.hotkey.map { ($0, { [weak self] in self?.applyProfile(profile.id) }) } }
        rejectedHotkeys = Hotkeys.shared.register(docks + profiles)
    }

    // MARK: Screens

    @objc private func screensChanged() {
        rememberScreens()
        _ = readContext()
        objectWillChange.send()
        state.docks.forEach { layout($0.id) }
    }

    private func rememberScreens() {
        for screen in NSScreen.screens.compactMap(\.identity) where !state.knownScreens.contains(where: { $0.id == screen.id }) {
            state.knownScreens.append(screen)
        }
    }

    func forget(_ screen: ScreenID) {
        state.knownScreens.removeAll { $0.id == screen.id }
        for index in state.docks.indices { state.docks[index].screens.removeAll { $0.id == screen.id } }
    }

    /// shortcut: only the front window is adjusted; observe every app if background windows need it too.
    @objc private func keepClear() {
        guard keepsWindowsClear, Permission.accessibility else { return }
        guard NSEvent.pressedMouseButtons == 0 else { return scheduleKeepClear() }
        guard
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              let window = AX.app(app.processIdentifier).child(kAXFocusedWindowAttribute),
              window.isStandardWindow, !window.fullscreen, let raw = window.frame else { return }
        let height = NSScreen.primaryHeight
        var frame = Geometry.flip(raw, primaryHeight: height)
        let original = frame
        // Each dock takes its whole edge; with several on one edge the window ends up clear of the thickest.
        for dock in state.docks where dock.keepsWindowsClear {
            guard self.frame(of: dock.id) != nil, let bar = barFrame(dock.id), let display = screen(for: dock) else { continue }
            let screen = display.visibleFrame
            let expanded = frame.width > screen.width * 0.9 || frame.height > screen.height * 0.9
            guard expanded || state.settings.reserveOnMove else { continue }
            frame = Geometry.clear(frame, of: Geometry.strip(bar, edge: dock.edge, screen: display.frame), edge: dock.edge) ?? frame
        }
        if frame != original { window.frame = Geometry.flip(frame, primaryHeight: height) }
    }
}

enum Fullscreen {
    @MainActor static func screens() -> Set<String> {
        var result: Set<String> = []
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        func frames(_ keep: ([String: Any]) -> Bool) -> [CGRect] {
            list.filter(keep).compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
                .map { Geometry.flip($0, primaryHeight: NSScreen.primaryHeight) }
        }
        let windows = frames { $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowOwnerPID as String] as? pid_t != getpid() }
        let menuBars = frames { $0[kCGWindowName as String] as? String == "Menubar" }
        for screen in NSScreen.screens {
            // On displays with a notch, full-screen windows stop below it; the hidden menu bar tells them from a zoomed window.
            var belowNotch = screen.frame
            belowNotch.size.height -= screen.safeAreaInsets.top
            let notched = screen.safeAreaInsets.top > 0 && !menuBars.contains { $0.intersects(screen.frame) }
            if windows.contains(where: { $0 == screen.frame || (notched && $0 == belowNotch) }), let id = screen.identity?.id { result.insert(id) }
        }
        return result
    }
}

/// Reports when the front app's windows move, resize or change focus.
@MainActor
final class FrontWindowWatcher {
    var changed: (() -> Void)?
    private var observer: AXObserver?
    private var pid: pid_t?

    func follow(_ app: NSRunningApplication?) {
        let target = Permission.accessibility && app?.processIdentifier != getpid() ? app?.processIdentifier : nil
        guard target != pid || (target != nil && observer == nil) else { return }
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        pid = target
        guard let target else { return }
        var created: AXObserver?
        AXObserverCreate(target, { _, _, _, context in
            guard let context else { return }
            let watcher = Unmanaged<FrontWindowWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed?() }
        }, &created)
        guard let created else { return }
        // Unretained is safe: the controller owns this object for the whole life of the app.
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXFocusedWindowChangedNotification] {
            AXObserverAddNotification(created, AX.app(target).element, name as CFString, context)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
    }
}

