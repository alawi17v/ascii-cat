// The frame packing, glow and status line follow ascii-reef's Scene.swift
// (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
import Foundation
#if canImport(simd)
import simd
#endif

/// The room, the yarn and the cat, stepped and drawn into a grid of character cells.
///
/// Each frame gives three layers the size of the grid, four bytes a cell: `cells` (the colour, and the
/// character less 32 in the fourth byte), `glow` (a soft halo around bright characters) and `backdrop` (the
/// colour behind each character). The front-end puts them on screen as `Compose` says.
final class CatScene {
    let cols: Int
    let rows: Int
    let seed: UInt64
    let density: Float
    private(set) var time: Float = 0
    var showHUD = false
    var fps: Float = 0

    private(set) var cells: [UInt8]
    private(set) var glow: [UInt8]
    private(set) var backdrop: [UInt8]
    /// the room behind everything: dusk at the top, the floor's shadow at the bottom
    let ambient = (top: rgb(20, 22, 30), deep: rgb(24, 16, 12))
    private(set) var hudLine: String?
    static let hudTint = V3(0.62, 0.58, 0.52)
    static let hudAt = (col: 4, row: 2)

    let buf: CellBuffer
    let cam: Camera
    let room: Room
    let yarn: Yarn
    let cat: Cat
    let brain: CatBrain
    let randomCoat: Coat
    let randomYarn: V3
    private(set) var charCount = 0

    private var borrow: [Int] = []
    @inline(__always) private func borrowing(_ j: Int) -> Bool { buf.mat[j] == Mat.direct || buf.mat[j] == Mat.strand }
    private var glowA: [V3]
    private var glowB: [V3]
    private var lit: [V3]
    private let blurAcross: (Int, Int)
    private let blurDown: Int

    init(cols: Int, rows: Int, cellAspect: Float, seed: UInt64, density: Float = 1) {
        self.cols = max(cols, 8)
        self.rows = max(rows, 4)
        self.seed = seed
        self.density = density
        blurAcross = (max(Int((3 * density).rounded()), 1), max(Int((2 * density).rounded()), 1))
        blurDown = max(Int(density.rounded()), 1)
        buf = CellBuffer(cols: self.cols, rows: self.rows)
        cells = [UInt8](repeating: 0, count: self.cols * self.rows * 4)
        glow = cells
        backdrop = cells
        glowA = [V3](repeating: .zero, count: self.cols * self.rows)
        glowB = glowA
        lit = glowA

        // a low eye, at a cat's height, looking a little down into the room; a narrow picture steps back
        let aspect = Float(self.cols) / (Float(self.rows) * cellAspect)
        let back = aspect < 1.4 ? (1.4 - aspect) * 1.2 : 0
        cam = Camera(pos: V3(0, 0.3 + back * 0.15, 1.05 + back), look: V3(0, -0.13, -1), fov: 0.74,
                     cols: self.cols, rows: self.rows, aspect: cellAspect)
        room = Room(seed: seed)
        var rng = RNG(seed)
        randomCoat = Coat.allCases[rng.int(Coat.allCases.count)]
        let yarns = YarnColor.allCases.compactMap { YarnColor.palette[$0] }
        randomYarn = yarns[rng.int(yarns.count)]
        yarn = Yarn(at: V3(rng.range(-0.3, 0.3), 0, rng.range(-0.6, -0.1)), rng: &rng)
        cat = Cat(at: V3(rng.range(-0.4, 0.4), 0, rng.range(-0.7, -0.2)), yaw: rng.range(-.pi, .pi), seed: seed)
        brain = CatBrain(seed: seed)
        bound()
        for _ in 0..<60 { tick(1 / 60) }
    }

    private func bound() {
        let cam = self.cam
        let zr = Room.playZ(cam)
        yarn.bounds = ((Room.wallZ + yarn.radius + 0.01)...(zr.upperBound + 0.1), { z in Room.playHalfWidth(cam, z: z) + 0.1 })
    }

    // MARK: time

    func advance(_ dt: Float) {
        let d = min(max(dt, 0), 0.1)
        let n = max(Int((d / (1 / 120)).rounded(.up)), 1)
        for _ in 0..<n { tick(d / Float(n)) }
    }

    private func tick(_ dt: Float) {
        time += dt
        brain.step(dt, cat: cat, yarn: yarn, cam: cam)
        cat.step(dt)
        keepIn()
        touch(dt)
        yarn.step(dt)
    }

    /// The cat stays where it can be seen, and out of the wall.
    private func keepIn() {
        let zr = Room.playZ(cam)
        let far = brain.visiting ? cam.pos.z - 0.35 : zr.upperBound
        cat.pos.z = clampf(cat.pos.z, zr.lowerBound - 0.1, far)
        let w = Room.playHalfWidth(cam, z: cat.pos.z) + 0.1
        cat.pos.x = clampf(cat.pos.x, -w, w)
    }

    /// The cat's paws and body against the ball.
    private func touch(_ dt: Float) {
        guard yarn.hug == nil else { return }
        let r = yarn.radius
        for i in 0..<4 {
            let f = cat.feet[i]
            let d = yarn.pos - f
            let l = simd_length(d)
            let reachR = r + 0.018 * cat.size
            if l < reachR && l > 1e-5 {
                let n = d / l
                yarn.pos += V3(n.x, 0, n.z) * (reachR - l)
                let v = cat.footVel[i]
                let into = simd_dot(v, n)
                if into > 0 { yarn.vel += V3(n.x, 0, n.z) * (into * 0.8) }
            }
        }
        // the body: a capsule from the hips to the chest
        if cat.spine.count >= 6 {
            let a = cat.spine[1], b = cat.spine[5]
            let ab = b - a
            let t = clampf(simd_dot(yarn.pos - a, ab) / max(simd_length_squared(ab), 1e-6), 0, 1)
            let c = a + ab * t
            let d = V3(yarn.pos.x - c.x, 0, yarn.pos.z - c.z)
            let l = simd_length(d)
            let reachR = r + 0.07 * cat.size
            if l < reachR && yarn.pos.y < c.y + 0.08 * cat.size {
                let n = l > 1e-5 ? d / l : cat.side
                yarn.pos += n * (reachR - l)
                let push = max(cat.speed, 0.1) * 0.9
                if simd_dot(yarn.vel, n) < push { yarn.vel += n * (push - simd_dot(yarn.vel, n)) * 0.5 }
            }
        }
    }

    // MARK: drawing

    func render() {
        room.shadows = [
            Room.Shadow(at: V3(cat.middle.x, 0, cat.middle.z), along: cat.forward, a: 0.24 * cat.size,
                        b: (0.09 + 0.06 * cat.pose.lie) * cat.size, dark: 0.55 - min(cat.leap.height * 3, 0.3)),
            Room.Shadow(at: V3(yarn.pos.x, 0, yarn.pos.z), along: V3(1, 0, 0), a: yarn.radius * 1.5, b: yarn.radius * 1.2,
                        dark: 0.5),
        ]
        room.fill(buf, cam)
        let mesh = Mesh(buf, cam, light: Room.key)
        yarn.draw(mesh, oid: 20)
        cat.draw(mesh, oid: 1)
        resolve()
        hudLine = nil
        if showHUD { drawHUD() }
        pack()
    }

    private func resolve() {
        var n = 0
        // how large an eye is on the grid: big ones get a pupil and a glint
        let eyeRows = 0.011 * cat.size * cam.focal / max(simd_dot(cat.eyes - cam.pos, cam.fwd), 0.05)
        let bigEyes = eyeRows > 1.2
        for r in 0..<rows {
            for c in 0..<cols {
                let i = r * cols + c
                var back = V3.zero
                let m = buf.mat[i]
                var drawn = false
                switch m {
                case Mat.empty:
                    drawn = false
                case Mat.direct:
                    drawn = true
                    back = lit[i] * 0
                case Mat.floor, Mat.rug, Mat.wall:
                    drawn = room.resolve(buf, cam, c, r, backdrop: &back)
                case Mat.fur:
                    let (g, col) = cat.furCell(buf.par[i], lum: buf.lum[i])
                    let rim = buf.rim(c, r)
                    buf.glyph[i] = rim.edge ? rimGlyph(rim.gx, rim.gy, round: true) : g
                    buf.color[i] = rim.edge ? col * 0.8 : col
                    back = col * 0.22
                    drawn = true
                case Mat.pink:
                    buf.glyph[i] = ch("v")
                    buf.color[i] = rgb(228, 140, 150) * clampf(0.5 + 0.6 * buf.lum[i], 0.4, 1.1)
                    back = buf.color[i] * 0.3
                    drawn = true
                case Mat.eye:
                    let (g, col) = cat.eyeCell(buf.par[i], big: bigEyes)
                    buf.glyph[i] = g
                    buf.color[i] = col
                    back = col * 0.15
                    drawn = true
                case Mat.wool:
                    let rim = buf.rim(c, r)
                    let (g, col) = yarn.woolCell(buf.par[i], lum: buf.lum[i])
                    buf.glyph[i] = rim.edge ? rimGlyph(rim.gx, rim.gy, round: true) : g
                    buf.color[i] = col
                    back = col * 0.25
                    drawn = true
                case Mat.strand:
                    let d = buf.par[i]
                    buf.glyph[i] = strokeGlyph(d.x, d.y)
                    buf.color[i] = yarn.color * 0.9
                    drawn = true
                default:
                    drawn = false
                }
                if drawn {
                    let col = buf.color[i]
                    if !(col.x.isFinite && col.y.isFinite && col.z.isFinite) { buf.glyph[i] = 0; buf.color[i] = .zero }
                    if buf.glyph[i] != 0 && buf.glyph[i] != 32 { n += 1 }
                } else {
                    buf.glyph[i] = 0
                }
                lit[i] = back.x.isFinite && back.y.isFinite && back.z.isFinite ? back : .zero
                if m == Mat.direct || m == Mat.strand { borrow.append(i) }
            }
        }
        // what is drawn as a line has nothing of its own behind it: it takes what is beside it
        for i in borrow {
            let c = i % cols
            var j = i
            while j > i - c && borrowing(j) { j -= 1 }
            if borrowing(j) { j = i; while j < i - c + cols - 1 && borrowing(j) { j += 1 } }
            lit[i] = borrowing(j) ? .zero : lit[j]
        }
        borrow.removeAll(keepingCapacity: true)
        charCount = n
    }

    private func drawHUD() {
        guard Float(rows) > 24 * density, Float(cols) > 60 * density else { return }
        let text = "chars \(charCount)" + (fps > 0 ? String(format: "   %.0f fps", fps) : "")
        let row = CatScene.hudAt.row
        var col = CatScene.hudAt.col
        if density != 1 {
            hudLine = text
            let c0 = max(Int(Float(col) * density) - 1, 0)
            let c1 = min(Int((Float(col + text.utf8.count) * density).rounded(.up)) + 1, cols)
            let r0 = max(Int(Float(row) * density) - 1, 0)
            let r1 = min(Int((Float(row + 1) * density).rounded(.up)) + 1, rows)
            for r in r0..<max(r1, r0) {
                for c in c0..<max(c1, c0) { buf.glyph[r * cols + c] = 0 }
            }
            return
        }
        let tint = CatScene.hudTint
        for b in text.utf8 {
            if col >= cols - 1 { break }
            let i = row * cols + col
            buf.glyph[i] = b == 32 ? 0 : b
            buf.color[i] = tint
            col += 1
        }
    }

    @inline(__always) private func ink(_ g: UInt8) -> Float {
        switch g {
        case 0, 32: return 0
        case 46, 44, 39, 96: return 0.3
        case 45, 95, 58, 59, 47, 92, 124, 40, 41, 43, 61, 42: return 0.6
        default: return 1
        }
    }

    private func pack() {
        let n = cols * rows
        for i in 0..<n {
            let g = buf.glyph[i]
            let c = buf.color[i]
            cells[i * 4] = UInt8(clamp01(c.x) * 255)
            cells[i * 4 + 1] = UInt8(clamp01(c.y) * 255)
            cells[i * 4 + 2] = UInt8(clamp01(c.z) * 255)
            cells[i * 4 + 3] = g > 32 && g < 127 ? g - 32 : 0
            let weight: Float = ink(g) * luma(c)
            glowA[i] = c * weight
        }
        blurH(&glowA, &glowB, blurAcross.0)
        blurH(&glowB, &glowA, blurAcross.1)
        blurV(&glowA, &glowB, blurDown)
        blurV(&glowB, &glowA, blurDown)
        for i in 0..<n {
            let c = glowA[i]
            glow[i * 4] = UInt8(clamp01(c.x) * 255)
            glow[i * 4 + 1] = UInt8(clamp01(c.y) * 255)
            glow[i * 4 + 2] = UInt8(clamp01(c.z) * 255)
            glow[i * 4 + 3] = 255
            let b = lit[i]
            backdrop[i * 4] = UInt8(clamp01(b.x) * 255)
            backdrop[i * 4 + 1] = UInt8(clamp01(b.y) * 255)
            backdrop[i * 4 + 2] = UInt8(clamp01(b.z) * 255)
            backdrop[i * 4 + 3] = 255
        }
    }

    @inline(__always) private func luma(_ c: V3) -> Float { 0.3 * c.x + 0.59 * c.y + 0.11 * c.z }

    private func blurH(_ src: inout [V3], _ dst: inout [V3], _ rad: Int) {
        let k = 1 / Float(2 * rad + 1)
        for r in 0..<rows {
            let o = r * cols
            var sum = V3.zero
            for c in -rad...rad { sum += src[o + min(max(c, 0), cols - 1)] }
            for c in 0..<cols {
                dst[o + c] = sum * k
                let step: V3 = src[o + min(c + rad + 1, cols - 1)] - src[o + max(c - rad, 0)]
                sum += step
            }
        }
    }

    private func blurV(_ src: inout [V3], _ dst: inout [V3], _ rad: Int) {
        let k = 1 / Float(2 * rad + 1)
        for c in 0..<cols {
            var sum = V3.zero
            for r in -rad...rad { sum += src[min(max(r, 0), rows - 1) * cols + c] }
            for r in 0..<rows {
                dst[r * cols + c] = sum * k
                let step: V3 = src[min(r + rad + 1, rows - 1) * cols + c] - src[max(r - rad, 0) * cols + c]
                sum += step
            }
        }
    }

    /// The frame as plain text.
    func text() -> String {
        var out = ""
        for r in 0..<rows {
            var line = [UInt8]()
            for c in 0..<cols {
                let g = buf.glyph[r * cols + c]
                line.append(g > 32 && g < 127 ? g : 32)
            }
            out += String(decoding: line, as: UTF8.self) + "\n"
        }
        return out
    }

    /// What the cat is doing, for the checks and the render tool.
    var doing: String { brain.act.rawValue }
}
