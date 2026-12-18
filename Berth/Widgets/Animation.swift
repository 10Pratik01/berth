import AppKit
import SwiftUI

/// A layer view that is told when it can actually be seen, so nothing animates in hidden docks or while the display sleeps.
class VisibleOnlyView: NSView {
    private(set) var isSeen = false
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder _: NSCoder) { fatalError("not used") }
    override func hitTest(_: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window { NotificationCenter.default.addObserver(self, selector: #selector(check), name: NSWindow.didChangeOcclusionStateNotification, object: window) }
        check()
    }
    @objc private func check() {
        let seen = window?.occlusionState.contains(.visible) ?? false
        if seen != isSeen { isSeen = seen; seenChanged() }
    }
    func seenChanged() {
        // Subclasses start or stop their animation here; a plain view has nothing to do.
    }
}

/// Moves a pre-drawn cat. Each picture is drawn once and reused, which costs far less than redrawing through SwiftUI.
struct PetSprite: NSViewRepresentable {
    let size: CGSize
    let sad: Bool
    let playedAt: Date
    let still: Bool

    func makeNSView(context _: Context) -> PetView { PetView(frame: .zero) }
    func updateNSView(_ view: PetView, context _: Context) { view.sprite = self }
}

final class PetView: VisibleOnlyView {
    var sprite: PetSprite? {
        didSet {
            if sprite?.size != oldValue?.size { pictures = [:] }
            step()
        }
    }
    private let cat = CALayer()
    private var pictures: [Pet.Pose: CGImage] = [:]
    private var timer: Timer?

    override func seenChanged() { step() }

    private func step() {
        timer?.invalidate()
        timer = nil
        guard isSeen, let sprite, sprite.size.height > 0 else { return }
        if cat.superlayer == nil { layer?.addSublayer(cat) }
        let now = Date()
        let frame = Pet.frame(at: now, playedAt: sprite.playedAt, sad: sprite.sad, still: sprite.still)
        let unit = sprite.size.height / 10
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let image = picture(frame.pose, unit: unit)
        if cat.contents == nil || (cat.contents as! CGImage) !== image { cat.contents = image }
        cat.bounds = CGRect(x: 0, y: 0, width: unit * 12, height: unit * 11)
        let x = unit * 4.5 + (sprite.size.width - unit * 9) * frame.travel
        cat.position = CGPoint(x: x, y: unit * (5.5 + frame.hop))
        cat.setAffineTransform(CGAffineTransform(scaleX: frame.mirrored ? -1 : 1, y: 1))
        CATransaction.commit()
        guard let wait = frame.next else { return }
        let next = Timer(timeInterval: wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        next.tolerance = wait * 0.2
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func picture(_ pose: Pet.Pose, unit: Double) -> CGImage? {
        if let image = pictures[pose] { return image }
        let renderer = ImageRenderer(content: Canvas { context, _ in
            var context = context
            context.translateBy(x: unit * 1.5, y: unit)
            PetDrawing.draw(context, unit: unit, pose: pose)
        }.frame(width: unit * 12, height: unit * 11))
        renderer.scale = window?.backingScaleFactor ?? 2
        let image = renderer.cgImage
        pictures[pose] = image
        return image
    }
}

enum PetDrawing {
    static func draw(_ draw: GraphicsContext, unit: Double, pose: Pet.Pose) {
        let turn = Double(pose.step) / 8 * 2 * .pi
        let asleep = pose.mood == .asleep
        let fur = GraphicsContext.Shading.color(Color(red: 0.95, green: 0.62, blue: 0.3))
        let dark = GraphicsContext.Shading.color(Color(red: 0.25, green: 0.15, blue: 0.1))
        var tail = Path()
        tail.move(to: CGPoint(x: unit * 1.6, y: unit * 7))
        tail.addQuadCurve(to: CGPoint(x: unit * (0.8 + sin(turn) * 0.6), y: unit * 3), control: CGPoint(x: -unit * 0.3, y: unit * 6))
        draw.stroke(tail, with: fur, style: StrokeStyle(lineWidth: unit, lineCap: .round))
        for (index, leg) in [2.0, 3.2, 5.0, 6.2].enumerated() where !asleep {
            let swing = pose.mood == .walking ? sin(turn + Double(index) * .pi / 2) * unit * 0.6 : 0
            draw.fill(Path(roundedRect: CGRect(x: unit * leg + swing, y: unit * 7.4, width: unit, height: unit * 2.4), cornerRadius: unit * 0.4), with: fur)
        }
        let drop = asleep ? unit * 1.6 : 0
        draw.fill(Path(ellipseIn: CGRect(x: unit, y: unit * 4.6 + drop, width: unit * 6.4, height: unit * 3.8)), with: fur)
        let head = CGRect(x: unit * 4.6, y: unit * 2 + drop * 1.4, width: unit * 4.2, height: unit * 3.8)
        for ear in [0.1, 0.62] {
            var path = Path()
            path.move(to: CGPoint(x: head.minX + head.width * ear, y: head.minY + unit))
            path.addLine(to: CGPoint(x: head.minX + head.width * (ear + 0.12), y: head.minY - unit * 1.1))
            path.addLine(to: CGPoint(x: head.minX + head.width * (ear + 0.3), y: head.minY + unit * 0.6))
            draw.fill(path, with: fur)
        }
        draw.fill(Path(ellipseIn: head), with: fur)
        for eye in [0.3, 0.68] {
            let height = asleep || pose.blink ? unit * 0.15 : unit * 0.7
            draw.fill(Path(ellipseIn: CGRect(x: head.minX + head.width * eye - unit * 0.25, y: head.midY - height / 2 - unit * 0.2, width: unit * 0.5, height: height)), with: dark)
        }
        var mouth = Path()
        mouth.move(to: CGPoint(x: head.midX - unit * 0.6, y: head.maxY - unit))
        mouth.addQuadCurve(to: CGPoint(x: head.midX + unit * 0.6, y: head.maxY - unit), control: CGPoint(x: head.midX, y: head.maxY - unit * (pose.mood == .sad ? 1.7 : 0.3)))
        draw.stroke(mouth, with: dark, lineWidth: max(1, unit * 0.2))
        if asleep { draw.draw(Text("z").font(.system(size: unit * 2.4)), at: CGPoint(x: head.maxX, y: unit * (2.4 - sin(turn) * 0.6))) }
    }
}

/// Snow and fireworks, drawn 12 times a second. Core Animation particles look free to Berth but make macOS redraw at full refresh rate.
struct EffectView: NSViewRepresentable {
    let effect: Effect
    func makeNSView(context _: Context) -> ParticleView { ParticleView(frame: .zero) }
    func updateNSView(_ view: ParticleView, context _: Context) { view.effect = effect }
}

final class ParticleView: VisibleOnlyView {
    var effect = Effect.none { didSet { if effect != oldValue { seenChanged() } } }
    private var timer: Timer?
    override var isFlipped: Bool { true }

    override func seenChanged() {
        timer?.invalidate()
        timer = nil
        guard isSeen, effect != .none else { return }
        let next = Timer(timeInterval: 1 / 12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.needsDisplay = true } }
        next.tolerance = 0.02
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let time = Date().timeIntervalSinceReferenceDate
        if effect == .snow { snow(context, time) } else if effect == .fireworks { fireworks(context, time) }
    }

    private func noise(_ seed: Int) -> Double { let x = sin(Double(seed) * 127.1) * 43758.5453; return x - floor(x) }

    private func snow(_ context: CGContext, _ time: Double) {
        context.setFillColor(gray: 1, alpha: 0.85)
        for flake in 0..<max(12, Int(bounds.width * bounds.height / 900)) {
            let speed = (8 + noise(flake + 500) * 8) / (bounds.height + 6)
            let fall = (noise(flake) + time * speed).truncatingRemainder(dividingBy: 1)
            let x = noise(flake + 1000) * bounds.width + sin(time + Double(flake)) * 5
            let size = 2 + noise(flake + 1500) * 3
            context.fillEllipse(in: CGRect(x: x, y: fall * (bounds.height + 6) - 3, width: size, height: size))
        }
    }

    private func fireworks(_ context: CGContext, _ time: Double) {
        for launcher in 0..<max(2, Int(max(bounds.width, bounds.height) / 140)) {
            let clock = time / 1.8 + noise(launcher)
            let burst = Int(clock) % 10_000 * 31 + launcher
            let age = clock - floor(clock)
            let center = CGPoint(x: noise(burst) * bounds.width, y: (0.2 + noise(burst + 7) * 0.5) * bounds.height)
            context.setFillColor(NSColor(hue: noise(burst + 3), saturation: 0.8, brightness: 1, alpha: 1 - age).cgColor)
            for spark in 0..<18 {
                let angle = Double(spark) / 18 * 2 * .pi
                let reach = age * 38 * (0.7 + noise(burst + spark) * 0.5)
                context.fillEllipse(in: CGRect(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach + age * age * 14, width: 2.5, height: 2.5))
            }
        }
    }
}
