import Foundation
#if canImport(simd)
import simd
#endif

/// The room the cat lives in: floorboards running away from the eye, a braided rug, the back wall with
/// its skirting board and a window on the night, and the soft light of a lamp somewhere to the right.
///
/// The floor and the wall are planes, so each cell is cast against them directly; what stands in the
/// room is drawn over them with the depth they leave.
final class Room {
    /// the back wall, world z
    static let wallZ: Float = -1.25
    static let skirting: Float = 0.085
    /// the window in the back wall: left, right, bottom, top
    static let window = (x0: Float(-1.0), x1: Float(-0.35), y0: Float(0.4), y1: Float(1.15))
    /// the lamp: warm light falls off from here on the floor
    static let lamp = V3(1.3, 1.1, 0.1)
    /// the moonlight through the window, the way it travels
    static let moon = norm(V3(0.35, -0.55, 1))
    /// where the light that shades the bodies comes from
    static let key = norm(V3(0.55, 0.75, 0.45))

    static let rug = (x: Float(0.1), z: Float(-0.4), rx: Float(0.8), rz: Float(0.48))
    var showRug = true

    /// a soft shadow on the floor: centre, half-axes, the way the first runs, how dark
    struct Shadow {
        var at: V3
        var along: V3
        var a: Float
        var b: Float
        var dark: Float
    }
    var shadows: [Shadow] = []

    private let seed: UInt64
    private let stars: [(x: Float, y: Float, b: Float)]

    init(seed: UInt64) {
        self.seed = seed
        var rng = RNG(seed ^ 0x57A2)
        var s: [(Float, Float, Float)] = []
        for _ in 0..<26 {
            s.append((rng.range(Room.window.x0, Room.window.x1), rng.range(Room.window.y0 + 0.15, Room.window.y1), rng.range(0.3, 1)))
        }
        stars = s
    }

    /// Where on the floor a cat may go, as far as the eye can see it: x half-width at a given z, and z's range.
    static func playZ(_ cam: Camera) -> ClosedRange<Float> { (wallZ + 0.3)...(cam.pos.z - 1.05) }

    static func playHalfWidth(_ cam: Camera, z: Float) -> Float {
        min(cam.halfWidth(atWorldZ: z) * 0.82 - 0.1, 2.2)
    }

    /// Casts every cell against the floor and the wall.
    func fill(_ buf: CellBuffer, _ cam: Camera) {
        let cols = buf.cols, rows = buf.rows
        for r in 0..<rows {
            for c in 0..<cols {
                let d = cam.ray(Float(c) + 0.5, Float(r) + 0.5)
                var t = Float.greatestFiniteMagnitude
                var m = Mat.empty
                var p = V3.zero
                if d.y < -1e-5 {
                    let tf = -cam.pos.y / d.y
                    let q = cam.pos + d * tf
                    if q.z > Room.wallZ {
                        t = tf
                        p = q
                        m = Mat.floor
                        if showRug {
                            let dx = (q.x - Room.rug.x) / Room.rug.rx, dz = (q.z - Room.rug.z) / Room.rug.rz
                            if dx * dx + dz * dz < 1 { m = Mat.rug }
                        }
                    }
                }
                if m == Mat.empty && d.z < -1e-5 {
                    let tw = (Room.wallZ - cam.pos.z) / d.z
                    t = tw
                    p = cam.pos + d * tw
                    m = Mat.wall
                }
                let i = r * cols + c
                buf.depth[i] = m == Mat.empty ? .greatestFiniteMagnitude : t
                buf.mat[i] = m
                buf.oid[i] = 0
                buf.par[i] = p
                buf.glyph[i] = 0
                buf.color[i] = .zero
            }
        }
    }

    /// How much of the lamp reaches a point of the floor or wall.
    @inline(__always) private func lampLight(_ p: V3) -> Float {
        let d = p - Room.lamp
        let k = 1 / (1 + 0.28 * simd_length_squared(d))
        return 0.35 + 0.85 * k
    }

    /// Does the moonlight through the window reach this point of the floor? 0...1, soft at the edges.
    @inline(__always) private func moonlight(_ p: V3) -> Float {
        let t = (Room.wallZ - p.z) / Room.moon.z
        let q = p + Room.moon * t
        let w = Room.window
        let e: Float = 0.06
        let fx = smooth(w.x0 - e, w.x0 + e, q.x) * (1 - smooth(w.x1 - e, w.x1 + e, q.x))
        let fy = smooth(w.y0 - e, w.y0 + e, q.y) * (1 - smooth(w.y1 - e, w.y1 + e, q.y))
        // the frame's bars
        let mx = (w.x0 + w.x1) / 2, my = (w.y0 + w.y1) / 2
        let bar = (abs(q.x - mx) < 0.025 || abs(q.y - my) < 0.025) ? Float(0.25) : 1
        return fx * fy * bar
    }

    @inline(__always) private func shade(_ p: V3) -> Float {
        var s: Float = 0
        for sh in shadows {
            let d = p - sh.at
            let u = simd_dot(d, sh.along) / sh.a
            let side = V3(-sh.along.z, 0, sh.along.x)
            let v = simd_dot(d, side) / sh.b
            let r2 = u * u + v * v
            if r2 < 2.2 { s = max(s, sh.dark * (1 - smooth(0.25, 2.2, r2))) }
        }
        return 1 - s
    }

    /// The character and colour of a floor, rug or wall cell; false for any other.
    func resolve(_ buf: CellBuffer, _ cam: Camera, _ c: Int, _ r: Int, backdrop: inout V3) -> Bool {
        let i = r * buf.cols + c
        let p = buf.par[i]
        switch buf.mat[i] {
        case Mat.floor: return floor(buf, cam, i, p, &backdrop)
        case Mat.rug: return rug(buf, i, p, &backdrop)
        case Mat.wall: return wall(buf, i, p, c, r, &backdrop)
        default: return false
        }
    }

    private func floor(_ buf: CellBuffer, _ cam: Camera, _ i: Int, _ p: V3, _ backdrop: inout V3) -> Bool {
        let plankW: Float = 0.14
        let u = (p.x + 20) / plankW
        let plank = Int(u.rounded(.down))
        let fu = u - Float(plank)
        let tone = 0.82 + 0.3 * hash01(plank, 7)
        // each plank ends somewhere along its length
        let len: Float = 1.1
        let off = hash01(plank, 3) * len
        let fv = ((p.z + 20 + off) / len).truncatingRemainder(dividingBy: 1)
        let light = lampLight(p) * shade(p)
        let moon = moonlight(p) * shade(p)
        let wood = rgb(120, 74, 42) * tone
        var col = wood * light + rgb(120, 150, 210) * (0.3 * moon)
        backdrop = col * 0.42
        // further away the floor fades into the dusk
        let far = clampf(1.15 - (cam.pos.z - p.z) * 0.12, 0.55, 1)
        col *= far
        backdrop *= far
        let seamW: Float = 0.06 * max(1, (cam.pos.z - p.z) * 0.7)
        if fu < seamW || fu > 1 - seamW {
            // the seam runs away from the eye: the character that follows it on the grid
            let a = cam.project(p), b = cam.project(p + V3(0, 0, -0.05))
            buf.glyph[i] = strokeGlyph(b.x - a.x, b.y - a.y)
            buf.color[i] = col * 0.55
            return true
        }
        if fv < 0.012 {
            buf.glyph[i] = ch("_")
            buf.color[i] = col * 0.6
            return true
        }
        // the grain, faint
        let n = vnoise(u * 3.1, p.z * 9 + Float(plank) * 5.3)
        let ramp: [UInt8] = Array("  .,-~".utf8)
        let k = clampf(n * 1.5 - 0.55, 0, 0.999)
        buf.glyph[i] = ramp[min(Int(k * Float(ramp.count)), ramp.count - 1)]
        buf.color[i] = col * 0.95
        return buf.glyph[i] != 32
    }

    private func rug(_ buf: CellBuffer, _ i: Int, _ p: V3, _ backdrop: inout V3) -> Bool {
        let dx = (p.x - Room.rug.x) / Room.rug.rx, dz = (p.z - Room.rug.z) / Room.rug.rz
        let rr = (dx * dx + dz * dz).squareRoot()
        let rings: Float = 9
        let ring = Int(rr * rings)
        let palette = [rgb(168, 72, 52), rgb(196, 146, 70), rgb(92, 120, 112), rgb(150, 96, 60), rgb(176, 112, 74)]
        let base = palette[(ring * 3 + 1) % palette.count]
        let light = lampLight(p) * shade(p)
        let moon = moonlight(p) * shade(p)
        let col = base * light * 0.7 + rgb(120, 150, 210) * (0.25 * moon)
        backdrop = col * 0.38
        // the braid: plaits that lean one way and the other from ring to ring
        let ang = atan2(dz, dx)
        let along = ang * (14 + Float(ring) * 9) / TAU
        let f = along - along.rounded(.down)
        let edge = rr * rings - Float(ring)
        let g: UInt8
        if edge < 0.14 && ring > 0 {
            g = ch(".")
        } else if ring % 2 == 0 {
            g = f < 0.5 ? ch("/") : ch("(")
        } else {
            g = f < 0.5 ? ch("\\") : ch(")")
        }
        buf.glyph[i] = g
        buf.color[i] = col
        return true
    }

    private func wall(_ buf: CellBuffer, _ i: Int, _ p: V3, _ c: Int, _ r: Int, _ backdrop: inout V3) -> Bool {
        let w = Room.window
        let light = lampLight(p)
        if p.y < Room.skirting {
            let col = rgb(214, 200, 178) * light * 0.75
            backdrop = col * 0.3
            buf.glyph[i] = p.y > Room.skirting - 0.018 ? ch("_") : ch("=")
            buf.color[i] = col
            return true
        }
        let frame: Float = 0.035
        let inX = p.x > w.x0 - frame && p.x < w.x1 + frame, inY = p.y > w.y0 - frame && p.y < w.y1 + frame
        if inX && inY {
            let mx = (w.x0 + w.x1) / 2, my = (w.y0 + w.y1) / 2
            let onFrame = p.x < w.x0 || p.x > w.x1 || p.y < w.y0 || p.y > w.y1
            let onBar = abs(p.x - mx) < 0.018 || abs(p.y - my) < 0.016
            if onFrame || onBar {
                let col = rgb(222, 210, 190) * light * 0.8
                backdrop = col * 0.35
                let vertical = (p.x < w.x0 || p.x > w.x1 || abs(p.x - mx) < 0.018) && !(p.y < w.y0 || p.y > w.y1)
                buf.glyph[i] = vertical ? ch("|") : ch("=")
                if p.y < w.y0 && p.y > w.y0 - frame { buf.glyph[i] = ch("#") }
                buf.color[i] = col
                return true
            }
            // the night sky, deeper blue higher up, with stars and the moon
            let h = (p.y - w.y0) / (w.y1 - w.y0)
            let sky = lerp(rgb(36, 52, 92), rgb(12, 18, 44), h)
            backdrop = sky * 0.9
            let moonAt = V3(w.x0 + 0.22, w.y1 - 0.2, 0)
            let dm = ((p.x - moonAt.x) * (p.x - moonAt.x) + (p.y - moonAt.y) * (p.y - moonAt.y)).squareRoot()
            if dm < 0.075 {
                buf.glyph[i] = dm < 0.05 ? ch("@") : ch("O")
                buf.color[i] = rgb(236, 232, 206)
                backdrop = rgb(70, 80, 110)
                return true
            }
            if dm < 0.14 { backdrop += rgb(40, 46, 70) * (1 - dm / 0.14) }
            for s in stars where abs(s.x - p.x) < 0.012 && abs(s.y - p.y) < 0.02 {
                buf.glyph[i] = s.b > 0.8 ? ch("*") : ch(".")
                buf.color[i] = rgb(220, 226, 255) * s.b
                return true
            }
            buf.glyph[i] = 0
            return false
        }
        // wallpaper: faint stripes and a small sprig between them
        let base = rgb(78, 104, 92)
        let col = base * light
        backdrop = col * 0.4
        let sx = (p.x + 10) / 0.16
        let f = sx - sx.rounded(.down)
        if f < 0.08 {
            buf.glyph[i] = ch(":")
            buf.color[i] = col * 0.9
            return true
        }
        let row = Int(((p.y) / 0.2).rounded(.down)), colI = Int(sx.rounded(.down))
        let fy = p.y / 0.2 - Float(row)
        if (row + colI) % 2 == 0 && abs(f - 0.5) < 0.06 && abs(fy - 0.5) < 0.05 {
            buf.glyph[i] = ch("*")
            buf.color[i] = col * 1.1
            return true
        }
        buf.glyph[i] = 0
        return false
    }
}
