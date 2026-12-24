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
        contentView = host
    }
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

/// Gives SwiftUI a screen position to attach popups to, and hover events while Berth is inactive.
struct Anchor: NSViewRepresentable {
    final class Box { weak var view: NSView?
        @MainActor var frame: CGRect? { view.flatMap { view in view.window?.convertToScreen(view.convert(view.bounds, to: nil)) } }
    }
    final class HoverView: NSView {
        var hover: ((Bool) -> Void)?
        override func hitTest(_: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            // .inVisibleRect follows the view by itself; recreating it on every magnified frame was wasted work.
            if trackingAreas.isEmpty {
                addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
            }
            super.updateTrackingAreas()
        }
        override func mouseEntered(with _: NSEvent) { hover?(true) }
        override func mouseExited(with _: NSEvent) { hover?(false) }
    }
    let box: Box
    var hover: ((Bool) -> Void)?
    func makeNSView(context _: Context) -> HoverView { HoverView() }
    func updateNSView(_ view: HoverView, context _: Context) { box.view = view; view.hover = hover }
    // It fills whatever it is given, so SwiftUI need not ask AppKit for a size on every magnified frame.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: HoverView, context _: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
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
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() }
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
