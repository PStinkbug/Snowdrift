import AppKit

enum Intensity: Int, CaseIterable {
    case light, normal, blizzard

    var title: String { ["Light", "Normal", "Blizzard"][rawValue] }
    /// Flakes on screen per 1000 points of screen width.
    var density: CGFloat { [90, 220, 600][rawValue] }
}

enum WindStrength: Int, CaseIterable {
    case calm, breeze, windy, gale

    var title: String { ["Calm", "Breeze", "Windy", "Gale"][rawValue] }
    /// Sideways speed in points per second.
    var speed: CGFloat { [0, 20, 55, 110][rawValue] }
}

enum WindDirection: Int, CaseIterable {
    case right, left, shifting

    var title: String { ["Blowing Right", "Blowing Left", "Shifting"][rawValue] }
}

struct Flake {
    // Three depth layers: 0 = far (small, slow, faint), 1 = middle, 2 = near (big, fast, bright)
    static let windFactor: [CGFloat] = [0.5, 0.8, 1.15]
    static let wobble: [CGFloat] = [6, 10, 16]

    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat      // fall speed, points/second (positive = down)
    var r: CGFloat
    var phase: CGFloat
    var layer: Int
    /// 0 = ordinary snowflake, 1 = chunk of snow that fell off a window (drops fast, lands on the bottom pile),
    /// 2 = spray thrown up by the snowmobile (short lived)
    var kind = 0
    var life: CGFloat = 0
    var hidden = false   // inside a window's frame: not drawn, so snow never sits in front of a window
    var dead = false
}

struct Snowmobile {
    var x: CGFloat
    var dir: CGFloat     // -1 drives left, +1 drives right
    var floorIndex: Int
    var done = false
}

/// A horizontal edge that snow can pile up on (top of a window, or the line above the Dock).
final class Surface {
    static let colW: CGFloat = 4

    let minX: CGFloat
    let maxX: CGFloat
    let edgeY: CGFloat
    var z: Int                 // index in front-to-back window list; windows with a lower index cover this one
    var heights: [CGFloat]

    // The bottom pile builds up much higher and faster than piles on windows.
    // Raise `gain` for faster build-up, `maxH` for a taller pile.
    let isFloor: Bool          // true for the pile along the bottom of the screen
    var maxH: CGFloat
    let gain: CGFloat
    let slope: CGFloat
    private let weights: [CGFloat]

    init(minX: CGFloat, maxX: CGFloat, edgeY: CGFloat, z: Int, isFloor: Bool = false, floorMaxH: CGFloat = 60) {
        self.minX = minX
        self.maxX = maxX
        self.edgeY = edgeY
        self.z = z
        self.isFloor = isFloor
        self.heights = Array(repeating: 0, count: max(1, Int(ceil((maxX - minX) / Surface.colW))))
        if isFloor {
            maxH = floorMaxH
            gain = 18
            slope = 2.4
            weights = [1, 2, 3, 4, 5, 4, 3, 2, 1]
        } else {
            maxH = 16
            gain = 1
            slope = 1.5
            weights = [1, 2, 1]
        }
    }

    private func col(_ x: CGFloat) -> Int {
        min(max(Int((x - minX) / Surface.colW), 0), heights.count - 1)
    }

    func height(at x: CGFloat) -> CGFloat { heights[col(x)] }

    /// Adds snow around x as a soft mound. `scaled: false` skips the build-up gain.
    func add(at x: CGFloat, amount: CGFloat, scaled: Bool = true) {
        let c = col(x)
        let amt = amount * (scaled ? gain : 1)
        let total = weights.reduce(0, +)
        let half = weights.count / 2
        for (j, w) in weights.enumerated() {
            let k = c + j - half
            if k >= 0 && k < heights.count {
                heights[k] = min(heights[k] + amt * w / total, maxH)
            }
        }
        relax(around: c)
    }

    /// Lets steep spikes slump sideways so the pile looks like snow, not a bar chart.
    private func relax(around c: Int) {
        let lo = max(0, c - 8)
        let hi = min(heights.count - 2, c + 7)
        guard lo <= hi else { return }
        for _ in 0..<3 {
            for k in lo...hi {
                let d = heights[k] - heights[k + 1]
                if abs(d) > slope {
                    let m = (abs(d) - slope) * 0.4
                    if d > 0 { heights[k] -= m; heights[k + 1] += m }
                    else     { heights[k] += m; heights[k + 1] -= m }
                }
            }
        }
    }

    func clear() {
        for i in heights.indices { heights[i] = 0 }
    }
}

final class Simulation {
    var flakes: [Flake] = []
    var floors: [Surface] = []
    var windowSurfaces: [Surface] = []
    var snowmobiles: [Snowmobile] = []
    var intensity: Intensity = .normal
    var windStrength: WindStrength = .breeze
    var windDirection: WindDirection = .shifting
    var pilesEnabled = true

    /// How tall the bottom pile may get. When it gets there, the snowmobile comes on its own.
    var maxPileHeight: CGFloat = 60 {
        didSet {
            for f in floors {
                f.maxH = maxPileHeight
                for i in f.heights.indices { f.heights[i] = min(f.heights[i], maxPileHeight) }
            }
        }
    }

    /// When off, the bottom pile just stops growing at the max height and the snowmobile only comes when you ask.
    var autoSnowmobile = true

    /// Everything on screen that is not covered by a window. The bottom pile is clipped to this,
    /// so a window dragged into the pile hides it instead of wiping it out.
    private(set) var visibleRegion: CGPath?

    private var stepCount = 0
    private var snowmobileCooldown: CGFloat = 0   // seconds before it may come by itself again
    private let windowManagerDefaults = UserDefaults(suiteName: "com.apple.WindowManager")

    /// One entry per screen: true when windows cover (nearly) the whole visible area.
    private(set) var screenFilled: [Bool] = []

    private var visibleFrames: [CGRect] = []
    private var windowRects: [CGRect] = []          // front to back, AppKit coordinates
    private var byWindowID: [Int: Surface] = [:]
    private(set) var bounds: CGRect = .zero         // union of all screens
    private var time: CGFloat = 0

    var allSurfaces: [Surface] { pilesEnabled ? floors + windowSurfaces : [] }
    private var target: Int { Int(bounds.width / 1000 * intensity.density) }

    // MARK: Setup

    func setScreens(_ screens: [NSScreen]) {
        bounds = screens.reduce(CGRect.null) { $0.union($1.frame) }
        visibleFrames = screens.map { $0.visibleFrame }
        screenFilled = Array(repeating: false, count: screens.count)
        floors = visibleFrames.map { vf in
            // sits on top of the Dock
            Surface(minX: vf.minX, maxX: vf.maxX, edgeY: vf.minY, z: Int.max, isFloor: true, floorMaxH: maxPileHeight)
        }
        snowmobiles.removeAll()
        byWindowID.removeAll()
        windowSurfaces.removeAll()
    }

    func reseed() {
        flakes.removeAll()
        for _ in 0..<target { flakes.append(spawn(anywhere: true)) }
    }

    func clearSnow() {
        floors.forEach { $0.clear() }
        windowSurfaces.forEach { $0.clear() }
    }

    private func spawn(anywhere: Bool) -> Flake {
        let roll = CGFloat.random(in: 0...1)
        let layer = roll < 0.5 ? 0 : (roll < 0.85 ? 1 : 2)
        let r: CGFloat
        let speed: CGFloat
        switch layer {
        case 0:  r = CGFloat.random(in: 0.8...1.4); speed = CGFloat.random(in: 18...32)
        case 1:  r = CGFloat.random(in: 1.4...2.4); speed = CGFloat.random(in: 32...55)
        default: r = CGFloat.random(in: 2.4...3.8); speed = CGFloat.random(in: 55...85)
        }
        return Flake(
            x: CGFloat.random(in: (bounds.minX - 60)...(bounds.maxX + 60)),
            y: anywhere ? CGFloat.random(in: bounds.minY...bounds.maxY)
                        : bounds.maxY + CGFloat.random(in: 0...30),
            vx: CGFloat.random(in: -6...6),
            vy: speed,
            r: r,
            phase: CGFloat.random(in: 0...(2 * .pi)),
            layer: layer
        )
    }

    // MARK: Snowmobile

    /// Which screen's bottom pile (if any) is under the point. Used to decide if a click should hit the pile.
    func floorIndex(at p: CGPoint) -> Int? {
        guard pilesEnabled else { return nil }
        if windowRects.contains(where: { $0.contains(p) }) { return nil }   // pile is hidden behind a window here
        for (i, f) in floors.enumerated() {
            guard p.x >= f.minX, p.x <= f.maxX else { continue }
            let h = f.height(at: p.x)
            if h > 3, p.y >= f.edgeY - 4, p.y <= f.edgeY + h + 4,
               !snowmobiles.contains(where: { $0.floorIndex == i }) {
                return i
            }
        }
        return nil
    }

    func sendSnowmobile(floorIndex i: Int, fromRight: Bool) {
        guard i < floors.count, !snowmobiles.contains(where: { $0.floorIndex == i }) else { return }
        let f = floors[i]
        snowmobiles.append(Snowmobile(x: fromRight ? f.maxX + 70 : f.minX - 70,
                                      dir: fromRight ? -1 : 1,
                                      floorIndex: i))
    }

    /// Sends the snowmobile in from whichever side is nearer to the click.
    func sendSnowmobile(near p: CGPoint) {
        guard let i = floors.firstIndex(where: { p.x >= $0.minX && p.x <= $0.maxX }) else { return }
        sendSnowmobile(floorIndex: i, fromRight: p.x > (floors[i].minX + floors[i].maxX) / 2)
    }

    /// Sends the snowmobile by itself once the bottom pile has reached the max height.
    private func sendSnowmobilesIfFull() {
        guard pilesEnabled, autoSnowmobile, snowmobileCooldown <= 0 else { return }
        for (i, f) in floors.enumerated() {
            if (f.heights.max() ?? 0) >= f.maxH - 1 {
                sendSnowmobile(floorIndex: i, fromRight: Bool.random())
            }
        }
    }

    private func updateSnowmobiles(_ dt: CGFloat) {
        for i in snowmobiles.indices {
            var m = snowmobiles[i]
            guard m.floorIndex < floors.count else { m.done = true; snowmobiles[i] = m; continue }
            let floor = floors[m.floorIndex]

            m.x += m.dir * 280 * dt

            var cleared = false
            for k in floor.heights.indices where floor.heights[k] > 0 {
                let cx = floor.minX + (CGFloat(k) + 0.5) * Surface.colW
                if abs(cx - m.x) < 36 {
                    floor.heights[k] = 0
                    cleared = true
                }
            }
            // Piles on windows sitting near the bottom of the screen get plowed too
            // (e.g. a window pushed mostly off the bottom edge).
            for ws in windowSurfaces where ws.edgeY <= floor.edgeY + 250 {
                for k in ws.heights.indices where ws.heights[k] > 0 {
                    let cx = ws.minX + (CGFloat(k) + 0.5) * Surface.colW
                    if abs(cx - m.x) < 36 {
                        ws.heights[k] = 0
                        cleared = true
                    }
                }
            }

            if cleared {
                // Throw some snow up and forward from the front of the snowmobile.
                for _ in 0..<2 {
                    flakes.append(Flake(
                        x: m.x + m.dir * 34,
                        y: floor.edgeY + CGFloat.random(in: 4...16),
                        vx: m.dir * CGFloat.random(in: 30...150),
                        vy: -CGFloat.random(in: 80...240),
                        r: CGFloat.random(in: 1.5...3),
                        phase: 0,
                        layer: 2,
                        kind: 2,
                        life: 0.7
                    ))
                }
            }

            if (m.dir < 0 && m.x < floor.minX - 80) || (m.dir > 0 && m.x > floor.maxX + 80) {
                m.done = true
                floor.clear()              // make sure nothing is left behind
                snowmobileCooldown = 20
            }
            snowmobiles[i] = m
        }
        snowmobiles.removeAll { $0.done }
    }

    // MARK: Windows

    /// Reads on-screen window frames. This only needs window geometry, which macOS
    /// provides without any special permission (no titles, no contents).
    func refreshWindows(ownPID: Int32) {
        guard let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let stageManagerOn = windowManagerDefaults?.bool(forKey: "GlobalStageManagerEnabled") ?? false
        var rects: [CGRect] = []
        var seen = Set<Int>()

        for w in info {
            guard
                let layer = w[kCGWindowLayer as String] as? Int, layer == 0,
                let pid = w[kCGWindowOwnerPID as String] as? Int, pid != Int(ownPID),
                let id = w[kCGWindowNumber as String] as? Int,
                let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                let cg = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }

            let alpha = (w[kCGWindowAlpha as String] as? Double) ?? 1
            guard alpha > 0.05, cg.width >= 120, cg.height >= 60 else { continue }

            // Quartz coordinates have their origin top-left; AppKit's is bottom-left.
            let rect = CGRect(x: cg.minX, y: primaryHeight - cg.maxY, width: cg.width, height: cg.height)
            let z = rects.count
            rects.append(rect)

            // Stage Manager's side thumbnails are scaled and tilted, so their reported frames don't
            // match what you see. Snow can't sit on them properly, so they never get piles.
            if stageManagerOn && isStageThumbnail(rect) { continue }

            // Skip maximized / fullscreen windows whose top edge is off the visible area.
            guard rect.maxY < bounds.maxY - 40 else { continue }
            seen.insert(id)

            // Window corners are rounded, so keep the snow clear of them or it hangs in mid-air.
            let inset: CGFloat = 22
            let sMinX = rect.minX + inset
            let sMaxX = rect.maxX - inset

            if let s = byWindowID[id] {
                if abs(s.minX - sMinX) > 1 || abs(s.maxX - sMaxX) > 1 || abs(s.edgeY - rect.maxY) > 1 {
                    release(s)   // window moved or resized: the snow falls off
                    byWindowID[id] = Surface(minX: sMinX, maxX: sMaxX, edgeY: rect.maxY, z: z)
                } else {
                    s.z = z
                }
            } else {
                byWindowID[id] = Surface(minX: sMinX, maxX: sMaxX, edgeY: rect.maxY, z: z)
            }
        }

        for (id, s) in byWindowID where !seen.contains(id) {
            release(s)           // window closed: it all comes down
            byWindowID[id] = nil
        }

        windowRects = rects
        windowSurfaces = Array(byWindowID.values)

        if rects.isEmpty {
            visibleRegion = nil
        } else {
            let all = CGMutablePath()
            all.addRects(rects)
            visibleRegion = CGPath(rect: bounds.insetBy(dx: -200, dy: -200), transform: nil).subtracting(all)
        }

        clearBuriedSnow()
        updateFilled()
    }

    /// Small windows hugging the left or right edge of a screen are Stage Manager thumbnails.
    private func isStageThumbnail(_ rect: CGRect) -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) })
        else { return false }
        let f = screen.frame
        return rect.width <= 300 && (rect.minX - f.minX <= 70 || f.maxX - rect.maxX <= 70)
    }

    /// Snow that ends up underneath a window (e.g. you opened a window over it) is wiped out.
    private func clearBuriedSnow() {
        // Only piles on windows are wiped out. The bottom pile stays put (it just hides behind windows).
        // A window top that lies inside another window (a popup, a dropdown) can't hold snow either.
        for s in windowSurfaces {
            for i in s.heights.indices where s.heights[i] > 0 {
                let x = s.minX + (CGFloat(i) + 0.5) * Surface.colW
                if insideOtherWindow(x: x, y: s.edgeY + 1, except: s.z) { s.heights[i] = 0 }
            }
        }
    }

    /// A screen counts as "filled" when windows cover at least 97% of its visible area
    /// (one maximized window, a fullscreen app, or windows tiled side by side).
    private func updateFilled() {
        let cols = 24, rows = 14
        screenFilled = visibleFrames.map { vf in
            guard !windowRects.isEmpty else { return false }
            var covered = 0
            for r in 0..<rows {
                for c in 0..<cols {
                    let p = CGPoint(x: vf.minX + vf.width * (CGFloat(c) + 0.5) / CGFloat(cols),
                                    y: vf.minY + vf.height * (CGFloat(r) + 0.5) / CGFloat(rows))
                    if windowRects.contains(where: { $0.contains(p) }) { covered += 1 }
                }
            }
            return Double(covered) / Double(cols * rows) >= 0.97
        }
    }

    /// Turns a pile into chunks of snow that drop off the window and land on the bottom pile.
    private func release(_ s: Surface) {
        for (i, h) in s.heights.enumerated() where h > 1.5 && i % 2 == 0 {
            for _ in 0..<(Int(h / 4) + 1) {
                flakes.append(Flake(
                    x: s.minX + (CGFloat(i) + 0.5) * Surface.colW,
                    y: s.edgeY + h,
                    vx: CGFloat.random(in: -3...3),
                    vy: CGFloat.random(in: 0...20),
                    r: CGFloat.random(in: 1.5...3),
                    phase: 0,
                    layer: 2,
                    kind: 1
                ))
            }
        }
    }

    /// True if the point lies inside any window other than the one at index `z`.
    private func insideOtherWindow(x: CGFloat, y: CGFloat, except z: Int) -> Bool {
        let p = CGPoint(x: x, y: y)
        for (i, r) in windowRects.enumerated() where i != z && r.contains(p) { return true }
        return false
    }

    private func isInsideWindow(_ p: CGPoint) -> Bool {
        for r in windowRects where r.contains(p) { return true }
        return false
    }

    // MARK: Step

    func step(_ dt: CGFloat) {
        time += dt
        if snowmobileCooldown > 0 { snowmobileCooldown -= dt }

        // Wind: a base strength with slow gusts, optionally swinging between left and right.
        let gust = 0.8 + 0.2 * sin(time * 0.6) + 0.1 * sin(time * 1.7 + 1)
        let dir: CGFloat
        switch windDirection {
        case .right:    dir = 1
        case .left:     dir = -1
        case .shifting: dir = sin(time * 0.12)
        }
        let wind = windStrength.speed * gust * dir

        let wrapMin = bounds.minX - 60
        let wrapMax = bounds.maxX + 60

        for i in flakes.indices {
            var f = flakes[i]
            let oldY = f.y

            if f.kind == 0 {
                let sway = sin(time * 0.7 + f.phase) * Flake.wobble[f.layer]
                f.x += (f.vx + sway + wind * Flake.windFactor[f.layer]) * dt
                f.y -= f.vy * dt
                if f.x > wrapMax { f.x = wrapMin } else if f.x < wrapMin { f.x = wrapMax }
            } else {
                // Chunks and spray fall under gravity.
                f.vy = min(f.vy + 900 * dt, 650)
                if f.kind == 1 { f.vx *= max(0, 1 - 6 * dt) }   // drops straight down, no sideways drift
                f.x += f.vx * dt
                f.y -= f.vy * dt
                if f.kind == 2 {
                    f.life -= dt
                    if f.life <= 0 { f.dead = true }
                }
            }

            if f.y < bounds.minY - 10 {
                f.dead = true
            } else if pilesEnabled && !f.dead {
                if f.kind == 0 {
                    if land(&f, oldY: oldY, on: floors) == false {
                        _ = land(&f, oldY: oldY, on: windowSurfaces)
                    }
                } else if f.kind == 1 {
                    _ = land(&f, oldY: oldY, on: floors)   // chunks go all the way to the bottom
                }
            }

            f.hidden = isInsideWindow(CGPoint(x: f.x, y: f.y))
            flakes[i] = f
        }

        stepCount += 1
        if stepCount % 15 == 0 { sendSnowmobilesIfFull() }
        updateSnowmobiles(dt)
        flakes.removeAll { $0.dead }

        // Keep the number of ordinary flakes at the target (a few new ones per frame, so it eases in).
        let normal = flakes.reduce(0) { $0 + ($1.kind == 0 ? 1 : 0) }
        let diff = target - normal
        if diff > 0 {
            for _ in 0..<min(diff, 6) { flakes.append(spawn(anywhere: false)) }
        } else if diff < 0 {
            var toRemove = min(-diff, 10)
            var idx = flakes.count - 1
            while toRemove > 0 && idx >= 0 {
                if flakes[idx].kind == 0 { flakes.remove(at: idx); toRemove -= 1 }
                idx -= 1
            }
        }
    }

    @discardableResult
    private func land(_ f: inout Flake, oldY: CGFloat, on list: [Surface]) -> Bool {
        for s in list {
            guard f.x >= s.minX, f.x <= s.maxX else { continue }
            let line = s.edgeY + s.height(at: f.x)
            if oldY >= line && f.y < line && !insideOtherWindow(x: f.x, y: s.edgeY + 1, except: s.z) {
                if f.kind == 0 {
                    s.add(at: f.x, amount: 0.35 + f.r * 0.18)
                } else {
                    s.add(at: f.x, amount: 3, scaled: false)
                }
                f.dead = true
                return true
            }
        }
        return false
    }
}
