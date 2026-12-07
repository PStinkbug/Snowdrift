import AppKit

final class SnowView: NSView {
    private static let alphas: [CGFloat] = [0.5, 0.8, 0.96]

    private let sim: Simulation
    private let origin: CGPoint   // this screen's origin in global coordinates

    /// Called (with the global mouse position) when the bottom snow pile is clicked.
    var onClick: ((CGPoint) -> Void)?

    /// When true the view draws nothing (a window fills this screen).
    var suppressed = false {
        didSet { if suppressed != oldValue { needsDisplay = true } }
    }

    init(frame: NSRect, sim: Simulation, origin: CGPoint) {
        self.sim = sim
        self.origin = origin
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onClick?(NSEvent.mouseLocation)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        if suppressed { return }
        ctx.translateBy(x: -origin.x, y: -origin.y)

        drawPiles(ctx)
        drawSnowmobiles(ctx)
        drawFlakes(ctx)
    }

    // MARK: Piles

    private func drawPiles(_ ctx: CGContext) {
        for s in sim.allSurfaces {
            guard let tallest = s.heights.max(), tallest > 0.5 else { continue }
            let n = s.heights.count

            let path = CGMutablePath()
            path.move(to: CGPoint(x: s.minX, y: s.edgeY))
            for i in 0..<n {
                // Smooth neighbouring columns and taper toward the ends so the pile looks soft.
                let a = s.heights[max(0, i - 1)]
                let b = s.heights[i]
                let c = s.heights[min(n - 1, i + 1)]
                let h = (a + 2 * b + c) / 4
                let x = s.minX + (CGFloat(i) + 0.5) * Surface.colW
                let taper = min(1, min(x - s.minX, s.maxX - x) / 10)
                path.addLine(to: CGPoint(x: x, y: s.edgeY + h * taper))
            }
            path.addLine(to: CGPoint(x: s.maxX, y: s.edgeY))
            path.closeSubpath()

            ctx.saveGState()
            if s.isFloor, let region = sim.visibleRegion {
                ctx.addPath(region)   // keep the bottom pile behind any windows
                ctx.clip()
            }
            ctx.setFillColor(NSColor(white: 0.98, alpha: 1).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            // A thin outline instead of a blurred shadow: looks similar, costs almost nothing.
            ctx.setStrokeColor(NSColor(calibratedRed: 0.45, green: 0.55, blue: 0.72, alpha: 0.55).cgColor)
            ctx.setLineWidth(1.2)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: Snowmobile

    private func drawSnowmobiles(_ ctx: CGContext) {
        let visible = CGRect(origin: origin, size: bounds.size).insetBy(dx: -90, dy: -90)
        for m in sim.snowmobiles where m.floorIndex < sim.floors.count {
            let y = sim.floors[m.floorIndex].edgeY
            guard visible.contains(CGPoint(x: m.x, y: y)) else { continue }
            drawSnowmobile(ctx, x: m.x, y: y, dir: m.dir)
        }
    }

    private func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: a).cgColor
    }

    /// A little cartoon snowmobile. The artwork faces left; it is mirrored when driving right.
    private func drawSnowmobile(_ ctx: CGContext, x: CGFloat, y: CGFloat, dir: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        if dir > 0 { ctx.scaleBy(x: -1, y: 1) }

        // Track (rear) and ski (front)
        ctx.setFillColor(color(0.17, 0.17, 0.19))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 4, y: 0, width: 34, height: 9),
                           cornerWidth: 4.5, cornerHeight: 4.5, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(color(0.25, 0.25, 0.28))
        ctx.addPath(CGPath(roundedRect: CGRect(x: -35, y: 0, width: 28, height: 3.5),
                           cornerWidth: 1.7, cornerHeight: 1.7, transform: nil))
        ctx.fillPath()

        // Body
        ctx.setFillColor(color(0.85, 0.12, 0.12))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: -30, y: 7))
        ctx.addLine(to: CGPoint(x: -27, y: 14))
        ctx.addLine(to: CGPoint(x: -9, y: 17))
        ctx.addLine(to: CGPoint(x: -2, y: 25))
        ctx.addLine(to: CGPoint(x: 5, y: 25))
        ctx.addLine(to: CGPoint(x: 8, y: 18))
        ctx.addLine(to: CGPoint(x: 27, y: 18))
        ctx.addLine(to: CGPoint(x: 27, y: 7))
        ctx.closePath()
        ctx.fillPath()

        // Windshield
        ctx.setFillColor(color(0.75, 0.9, 1, 0.85))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: -8, y: 17.5))
        ctx.addLine(to: CGPoint(x: -2, y: 24))
        ctx.addLine(to: CGPoint(x: 3, y: 24))
        ctx.addLine(to: CGPoint(x: 4.5, y: 17.5))
        ctx.closePath()
        ctx.fillPath()

        // Seat
        ctx.setFillColor(color(0.12, 0.12, 0.14))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 10, y: 18, width: 15, height: 4),
                           cornerWidth: 2, cornerHeight: 2, transform: nil))
        ctx.fillPath()

        // Rider: torso, arm, helmet
        ctx.setFillColor(color(0.1, 0.2, 0.55))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 12, y: 21, width: 11, height: 12),
                           cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        ctx.setStrokeColor(color(0.1, 0.2, 0.55))
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 15, y: 29))
        ctx.addLine(to: CGPoint(x: 1, y: 22))
        ctx.strokePath()
        ctx.setFillColor(color(0.97, 0.78, 0.1))
        ctx.fillEllipse(in: CGRect(x: 12, y: 32.5, width: 11, height: 11))
        ctx.setFillColor(color(0.1, 0.1, 0.12))
        ctx.fill(CGRect(x: 11.5, y: 36.5, width: 5, height: 3))

        // Headlight
        ctx.setFillColor(color(1, 0.92, 0.4))
        ctx.fillEllipse(in: CGRect(x: -31.5, y: 8.5, width: 5, height: 5))

        ctx.restoreGState()
    }

    // MARK: Flakes

    private func drawFlakes(_ ctx: CGContext) {
        let visible = CGRect(origin: origin, size: bounds.size).insetBy(dx: -8, dy: -8)

        // Sort the flakes that are actually on this screen into their three depth layers.
        var buckets: [[Flake]] = [[], [], []]
        for f in sim.flakes where !f.hidden && visible.contains(CGPoint(x: f.x, y: f.y)) {
            buckets[f.layer].append(f)
        }

        for layer in 0..<3 {
            let list = buckets[layer]
            if list.isEmpty { continue }
            let round = (layer == 2)   // big flakes are round; the tiny ones are cheap little squares

            if layer > 0 {
                // Faint dark halo so flakes stay visible on white windows (far cheaper than a blur shadow).
                ctx.setFillColor(NSColor(white: 0.15, alpha: 0.25).cgColor)
                ctx.beginPath()
                for f in list { addShape(ctx, f, grow: 0.8, round: round) }
                ctx.fillPath()
            }

            ctx.setFillColor(NSColor(white: 1, alpha: SnowView.alphas[layer]).cgColor)
            ctx.beginPath()
            for f in list { addShape(ctx, f, grow: 0, round: round) }
            ctx.fillPath()
        }
    }

    private func addShape(_ ctx: CGContext, _ f: Flake, grow: CGFloat, round: Bool) {
        let r = f.r + grow
        let rect = CGRect(x: f.x - r, y: f.y - r, width: r * 2, height: r * 2)
        if round { ctx.addEllipse(in: rect) } else { ctx.addRect(rect) }
    }
}
