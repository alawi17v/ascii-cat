import Foundation
#if canImport(simd)
import simd
#endif

/// A ball of yarn and the loose end that has come off it.
///
/// The ball rolls on the floor without slipping: its turn follows its speed, so the wound strands on it roll
/// with it. It bounces a little off the skirting board and off the edges of what can be seen. The loose end is
/// a chain of points held a strand's length apart, lying on the floor with friction; one end is fixed to the
/// ball and turns with it, so rolling one way winds it up and the other way lets more of it out.
final class Yarn {
    var pos: V3
    var vel = V3.zero
    /// the ball's turn, from its own frame to the room's
    var turn = simd_quatf(angle: 0, axis: V3(0, 1, 0))
    let radius: Float = 0.042
    var color = rgb(196, 58, 52)

    /// the loose strand, from the ball outwards
    private(set) var strand: [V3]
    private var prev: [V3]
    let segment: Float = 0.028
    static let fewest = 10
    static let most = 46
    /// where on the ball the strand comes off, in the ball's own frame
    private var anchor = norm(V3(0.3, -0.2, 0.93))
    /// a point of the strand held by a paw, and where
    var held: (index: Int, at: V3)?
    /// the ball is held between paws: pulled towards here
    var hug: V3?
    /// what the eye sees of the floor, for keeping the ball in sight
    var bounds: (z: ClosedRange<Float>, halfWidth: (Float) -> Float) = (-1...1, { _ in 1 })

    init(at p: V3, rng: inout RNG) {
        pos = V3(p.x, 0.042, p.z)
        strand = []
        let dir = norm(V3(rng.range(-1, 1), 0, rng.range(-1, 1)), V3(1, 0, 0))
        for k in 0..<22 {
            var q = pos + dir * (radius + Float(k) * segment)
            q.x += sin(Float(k) * 0.7) * 0.02
            q.y = 0.003
            strand.append(q)
        }
        prev = strand
    }

    var speed: Float { simd_length(V3(vel.x, 0, vel.z)) }
    var onFloor: Bool { pos.y <= radius + 0.002 }

    /// A push, as of a paw: `v` is added to the ball's velocity.
    func push(_ v: V3) {
        vel += v
        let s = simd_length(V3(vel.x, 0, vel.z))
        if s > 2.2 { vel *= 2.2 / s }
    }

    /// The loose end's farthest point, and one along it.
    var tail: V3 { strand.last ?? pos }

    func step(_ dt: Float) {
        // the ball
        if let h = hug {
            let d = h - pos
            vel = V3(d.x, 0, d.z) * 6
        }
        vel.y -= 9.8 * dt
        var p = pos + vel * dt
        if p.y < radius {
            p.y = radius
            if vel.y < -0.25 { vel.y = -vel.y * 0.35 } else { vel.y = 0 }
        }
        if p.y <= radius + 0.001 {
            // rolling: friction slows it, more on the rug's pile
            let s = simd_length(V3(vel.x, 0, vel.z))
            if s > 0 {
                let ns = max(s - 0.55 * dt, 0)
                vel.x *= ns / s
                vel.z *= ns / s
            }
        }
        // the skirting board and what is out of sight
        let z = bounds.z
        if p.z < z.lowerBound { p.z = z.lowerBound; if vel.z < 0 { vel.z = -vel.z * 0.5 } }
        if p.z > z.upperBound { p.z = z.upperBound; if vel.z > 0 { vel.z = -vel.z * 0.5 } }
        let w = bounds.halfWidth(p.z)
        if p.x < -w { p.x = -w; if vel.x < 0 { vel.x = -vel.x * 0.5 } }
        if p.x > w { p.x = w; if vel.x > 0 { vel.x = -vel.x * 0.5 } }
        let moved = p - pos
        pos = p
        // rolls without slipping on the floor
        let flat = V3(moved.x, 0, moved.z)
        let dist = simd_length(flat)
        if dist > 1e-6 && pos.y <= radius + 0.01 {
            let axis = norm(simd_cross(V3(0, 1, 0), flat))
            turn = simd_normalize(simd_quatf(angle: dist / radius, axis: axis) * turn)
        }
        stepStrand(dt)
    }

    private func stepStrand(_ dt: Float) {
        let n = strand.count
        // where it leaves the ball, close to the floor where it can
        var a = turn.act(anchor)
        a.y = min(a.y, -0.2)
        let fixed = pos + norm(a) * radius
        // let out more where it is pulled, and take some back where it lies slack
        let pull = simd_length(strand[1] - fixed)
        if pull > segment * 1.6 && n < Yarn.most {
            strand.insert(fixed, at: 1)
            prev.insert(fixed, at: 1)
            if let h = held { held = (h.index + 1, h.at) }
        } else if pull < segment * 0.5 && n > Yarn.fewest && speed > 0.05 && (held?.index ?? 99) > 2 {
            strand.remove(at: 1)
            prev.remove(at: 1)
            if let h = held { held = (h.index - 1, h.at) }
        }
        let m = strand.count
        for k in 1..<m {
            let p = strand[k]
            var v = (p - prev[k])
            // the floor holds it back
            if p.y < 0.006 { v.x *= 0.86; v.z *= 0.86 }
            prev[k] = p
            var q = p + v
            q.y -= 9.8 * dt * dt
            strand[k] = q
        }
        strand[0] = fixed
        for _ in 0..<6 {
            strand[0] = fixed
            if let h = held, h.index < m { strand[h.index] = h.at }
            for k in 0..<(m - 1) {
                let d = strand[k + 1] - strand[k]
                let l = simd_length(d)
                guard l > 1e-6 else { continue }
                let e = (l - segment) / l
                if k == 0 {
                    strand[k + 1] -= d * e
                } else if let h = held, h.index == k + 1 {
                    strand[k] += d * e
                } else if let h = held, h.index == k {
                    strand[k + 1] -= d * e
                } else {
                    strand[k] += d * (0.5 * e)
                    strand[k + 1] -= d * (0.5 * e)
                }
            }
            for k in 1..<m {
                if strand[k].y < 0.003 { strand[k].y = 0.003 }
                // not through the ball
                let d = strand[k] - pos
                let l = simd_length(d)
                if l < radius + 0.003 && k > 1 { strand[k] = pos + d / max(l, 1e-5) * (radius + 0.003) }
            }
        }
        // the strand is dragged back by the ball when it is pulled tight
        let tight = simd_length(strand[m - 1] - strand[0]) - segment * Float(m - 1) * 0.98
        if tight > 0, held != nil { vel += norm(strand[1] - strand[0]) * tight * 4 }
    }

    func draw(_ mesh: Mesh, oid: UInt16) {
        let r = radius
        let inv = turn.inverse
        mesh.ellipsoid(pos, V3(r, 0, 0), V3(0, r, 0), V3(0, 0, r), lat: 9, lon: 14, mat: Mat.wool, oid: oid) { u in
            inv.act(u)
        }
        // the loose end, as threads on the floor
        let l: Float = 0.9
        for k in 0..<(strand.count - 1) {
            let a = mesh.cam.project(strand[k]), b = mesh.cam.project(strand[k + 1])
            mesh.buf.thread(a, b, mat: Mat.strand, oid: oid + 1, lumA: l, lumB: l, par: V3(b.x - a.x, b.y - a.y, 0))
        }
    }

    /// The character and colour of a cell of the ball.
    func woolCell(_ p: V3, lum: Float) -> (UInt8, V3) {
        // strands wound round several ways: where they cross, the ball is knotted and heavy
        let a = sin(simd_dot(p, V3(0.8, 0.5, 0.33)) * 15)
        let b = sin(simd_dot(p, V3(-0.3, 0.7, -0.64)) * 15)
        let c = sin(simd_dot(p, V3(0.2, -0.4, 0.89)) * 13)
        let w = a + b + c
        let g: UInt8
        if w > 1.2 { g = ch("@") } else if w > 0.3 { g = ch("%") } else if w > -0.6 { g = ch("&") } else { g = ch("S") }
        return (g, color * clampf(0.35 + 0.85 * lum, 0, 1.4) * (0.85 + 0.12 * w / 3))
    }
}
