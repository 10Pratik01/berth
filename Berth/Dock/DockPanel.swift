import AppKit
import SwiftUI

/// Accepts the first click while another app is active.
final class DockHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

final class DockPanel: NSPanel {
    init(content: some View) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        allowsToolTipsWhenApplicationIsInactive = true
        animationBehavior = .none
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = DockHostingView(rootView: content)
        host.sizingOptions = []
        // The SwiftUI view sits in a plain container, so a dock can place it itself and keep its bar still
        // while the window around it grows and shrinks. Everything else simply fills the window.
        let container = NSView()
        container.wantsLayer = true
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        contentView = container
    }
    var host: NSView? { contentView?.subviews.first }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_: Any?) { Popup.shared.close() }
}

/// Reports a view's natural size so its window can follow it.
struct SizeReader: ViewModifier {
    let report: (CGSize) -> Void
    func body(content: Content) -> some View {
        content.fixedSize()
            .background(GeometryReader { proxy in
                Color.clear.onAppear { report(proxy.size) }.onChange(of: proxy.size) { report($1) }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Remembers where a view is on screen, so popups can attach to it.
/// Plain SwiftUI on purpose: an AppKit view in every icon had to be moved by hand on every magnified frame.
struct Anchor: View {
    final class Box {
        /// The view's frame in its window's content, top-left origin.
        var local: CGRect?
        var dockID: UUID?
        /// Usually read on a click or hover, so the Berth window under the pointer is the view's window.
        /// Opened from the keyboard or VoiceOver, the pointer may be anywhere: then it is the dock's own panel.
        @MainActor var frame: CGRect? {
            guard let local else { return nil }
            let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
            let screen: CGRect? = if let window = NSApp.window(withWindowNumber: number), let host = (window as? DockPanel)?.host ?? window.contentView {
                window.convertToScreen(host.convert(host.bounds, to: nil))
            } else { dockID.flatMap { DockController.shared.contentFrame($0) } }
            guard let screen else { return nil }
            return CGRect(x: screen.minX + local.minX, y: screen.maxY - local.maxY, width: local.width, height: local.height)
        }
    }
    let box: Box
    let dockID: UUID
    var body: some View {
        Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.local = $0; box.dockID = dockID }
    }
}

/// Drags the whole dock.
struct DragHandle: NSViewRepresentable {
    let dockID: UUID
    final class HandleView: NSView {
        var dockID = UUID()
        private var offset = CGPoint.zero
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with _: NSEvent) {
            guard let window else { return }
            offset = CGPoint(x: NSEvent.mouseLocation.x - window.frame.minX, y: NSEvent.mouseLocation.y - window.frame.minY)
            DockController.shared.beginDrag(dockID)
        }
        override func mouseDragged(with _: NSEvent) {
            let mouse = NSEvent.mouseLocation
            DockController.shared.drag(dockID, to: CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y))
        }
        override func mouseUp(with _: NSEvent) { DockController.shared.endDrag(dockID) }
    }
    func makeNSView(context _: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context _: Context) { view.dockID = dockID }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: HandleView, context _: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

/// The single floating panel used for previews, folder stacks, the shelf and the trash.
@MainActor
final class Popup {
    static let shared = Popup()
    private(set) var owner: UUID?
    private(set) var dockID: UUID?
    private var panel: DockPanel?
    private var anchor = CGRect.zero
    private var clicks: Any?
    private var timer: Timer?
    private var outsideSince: Date?
    private var pressedAt: CGPoint?
    /// Opened by a click (shelf, stack, trash) rather than by hovering: its dock stays shown until it closes.
    private(set) var pinned = false

    var frame: CGRect? { panel?.frame }

    func toggle(_ owner: UUID, dock: UUID, at anchor: CGRect?, content: some View) {
        if self.owner == owner { close() } else { show(owner, dock: dock, at: anchor, content: content) }
    }

    /// `hoverDelay` makes the popup close itself once the pointer has left it and its icon.
    func show(_ owner: UUID, dock: UUID, at anchor: CGRect?, hoverDelay: Double? = nil, content: some View) {
        close()
        guard let anchor else { return }
        self.owner = owner
        self.anchor = anchor
        dockID = dock
        let panel = DockPanel(content: content
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.12)))
            .modifier(SizeReader { [weak self] in self?.place($0) }))
        panel.level = .popUpMenu
        self.panel = panel
        panel.setFrame(CGRect(origin: anchor.origin, size: CGSize(width: 10, height: 10)), display: true)
        panel.orderFrontRegardless()
        pinned = hoverDelay == nil
        // A press that turns into a drag (a file on its way to the shelf) keeps the popup open; only a plain click elsewhere closes it.
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self] event in
            guard let self else { return }
            switch event.type {
            case .leftMouseDown: pressedAt = NSEvent.mouseLocation
            case .leftMouseUp:
                if let at = pressedAt, hypot(NSEvent.mouseLocation.x - at.x, NSEvent.mouseLocation.y - at.y) < 5 { close() }
                pressedAt = nil
            default: close()
            }
        }
        if let hoverDelay {
            timer = .scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkHover(hoverDelay) }
            }
        }
    }

    func close() {
        panel?.close()
        panel = nil
        owner = nil
        dockID = nil
        timer?.invalidate()
        outsideSince = nil
        pressedAt = nil
        pinned = false
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
    }

    private func checkHover(_ delay: Double) {
        guard let panel else { return }
        let bridge = panel.frame.union(anchor).insetBy(dx: -2, dy: -2)
        let mouse = NSEvent.mouseLocation
        let inside = panel.frame.insetBy(dx: -4, dy: -4).contains(mouse) || anchor.contains(mouse)
            || (bridge.contains(mouse) && !panel.frame.intersects(anchor) && DockController.shared.frame(of: dockID)?.contains(mouse) != true)
        if inside { outsideSince = nil } else if outsideSince == nil { outsideSince = Date() }
        if let outsideSince, Date().timeIntervalSince(outsideSince) >= delay { close() }
    }

    private func place(_ size: CGSize) {
        guard let panel, size.width > 1 else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let dock = DockController.shared.state.docks.first { $0.id == dockID }
        var origin: CGPoint
        if dock?.isVertical == true {
            let right = anchor.midX < area.midX
            origin = CGPoint(x: right ? anchor.maxX + 14 : anchor.minX - 14 - size.width, y: anchor.midY - size.height / 2)
        } else {
            let above = anchor.midY < area.midY
            origin = CGPoint(x: anchor.midX - size.width / 2, y: above ? anchor.maxY + 14 : anchor.minY - 14 - size.height)
        }
        origin.x = min(max(origin.x, area.minX + 4), max(area.minX + 4, area.maxX - size.width - 4))
        origin.y = min(max(origin.y, area.minY + 4), max(area.minY + 4, area.maxY - size.height - 4))
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }
}
