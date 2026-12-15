import Foundation
#if canImport(simd)
import simd
#endif

/// What a body draws with: world-space triangles, tubes and ellipsoids, projected by the camera, lit by
/// the room's light and put into the cell grid with a material and an object id.
struct Mesh {
    let buf: CellBuffer
    let cam: Camera
    /// where the light comes from (towards the light)
    let light: V3

    init(_ buf: CellBuffer, _ cam: Camera, light: V3) {
        self.buf = buf
        self.cam = cam
        self.light = light
    }

    /// How bright a surface with this normal is: some light from all round, the key light, a little from the eye.
    @inline(__always) func lum(_ n: V3) -> Float {
        let key = max(simd_dot(n, light), 0)
        let eye = max(-simd_dot(n, cam.fwd), 0)
        return 0.30 + 0.62 * key + 0.18 * eye
    }

    /// One lit triangle. `cull`: left out when it faces away from the eye.
    @inline(__always) func tri(_ a: V3, _ b: V3, _ c: V3, _ na: V3, _ nb: V3, _ nc: V3,
                               _ pa: V3, _ pb: V3, _ pc: V3, mat: UInt8, oid: UInt16, cull: Bool = true) {
        if cull {
            let n = simd_cross(b - a, c - a)
            if simd_dot(n, a - cam.pos) > 0 { return }
        }
        let sa = cam.project(a), sb = cam.project(b), sc = cam.project(c)
        buf.tri(Vtx(s: sa, lum: lum(na), p: pa), Vtx(s: sb, lum: lum(nb), p: pb), Vtx(s: sc, lum: lum(nc), p: pc),
                mat: mat, oid: oid)
    }

    /// A tube through `points`, each ring an ellipse of (side, up) radii around the line, `up` the way its
    /// second radius points. `par` gives a ring point's material parameters from (index along, angle round).
    /// Its ends are closed with a cap.
    func tube(_ points: [V3], radii: [(Float, Float)], up: V3, ring n: Int, mat: UInt8, oid: UInt16,
              par: (Int, Float) -> V3) {
        let m = points.count
        guard m >= 2 else { return }
        var pos = [V3](repeating: .zero, count: m * n)
        var nrm = pos
        var prm = pos
        for i in 0..<m {
            let t = norm(points[min(i + 1, m - 1)] - points[max(i - 1, 0)], V3(1, 0, 0))
            var side = simd_cross(t, up)
            if simd_length_squared(side) < 1e-6 { side = simd_cross(t, V3(0, 0, 1)) }
            side = norm(side)
            let u = simd_cross(side, t)
            let (rx, ry) = radii[i]
            for k in 0..<n {
                let a = Float(k) / Float(n) * TAU
                let c = cos(a), s = sin(a)
                pos[i * n + k] = points[i] + side * (c * rx) + u * (s * ry)
                nrm[i * n + k] = norm(side * (c / max(rx, 1e-4)) + u * (s / max(ry, 1e-4)))
                prm[i * n + k] = par(i, a)
            }
        }
        for i in 0..<(m - 1) {
            for k in 0..<n {
                let k1 = (k + 1) % n
                let a = i * n + k, b = i * n + k1, c = (i + 1) * n + k, d = (i + 1) * n + k1
                tri(pos[a], pos[c], pos[b], nrm[a], nrm[c], nrm[b], prm[a], prm[c], prm[b], mat: mat, oid: oid)
                tri(pos[b], pos[c], pos[d], nrm[b], nrm[c], nrm[d], prm[b], prm[c], prm[d], mat: mat, oid: oid)
            }
        }
        // caps, a little rounded
        for (i, dir) in [(0, Float(-1)), (m - 1, Float(1))] {
            let t = norm(points[i] - points[i == 0 ? 1 : m - 2], V3(1, 0, 0))
            let r = 0.6 * min(radii[i].0, radii[i].1)
            let tip = points[i] + t * r
            let pt = par(i, 0)
            for k in 0..<n {
                let k1 = (k + 1) % n
                let a = i * n + k, b = i * n + k1
                if dir < 0 {
                    tri(pos[b], tip, pos[a], nrm[b], t, nrm[a], prm[b], pt, prm[a], mat: mat, oid: oid)
                } else {
                    tri(pos[a], tip, pos[b], nrm[a], t, nrm[b], prm[a], pt, prm[b], mat: mat, oid: oid)
                }
            }
        }
    }

    /// An ellipsoid with half-axes `ax`, `ay`, `az` (vectors) around `c`. `par` gives the material parameters
    /// at a point of the unit sphere (x along `ax`, y along `ay`, z along `az`).
    func ellipsoid(_ c: V3, _ ax: V3, _ ay: V3, _ az: V3, lat: Int, lon: Int, mat: UInt8, oid: UInt16,
                   par: (V3) -> V3) {
        let ix = ax / max(simd_length_squared(ax), 1e-10)
        let iy = ay / max(simd_length_squared(ay), 1e-10)
        let iz = az / max(simd_length_squared(az), 1e-10)
        let rows = lat + 1
        var pos = [V3](repeating: .zero, count: rows * lon)
        var nrm = pos
        var prm = pos
        for i in 0...lat {
            let th = Float(i) / Float(lat) * .pi
            let y = cos(th), r = sin(th)
            for j in 0..<lon {
                let ph = Float(j) / Float(lon) * TAU
                let x = r * cos(ph), z = r * sin(ph)
                let k = i * lon + j
                pos[k] = c + ax * x + ay * y + az * z
                nrm[k] = norm(ix * x + iy * y + iz * z)
                prm[k] = par(V3(x, y, z))
            }
        }
        for i in 0..<lat {
            for j in 0..<lon {
                let j1 = (j + 1) % lon
                let a = i * lon + j, b = i * lon + j1, d = (i + 1) * lon + j, e = (i + 1) * lon + j1
                // wound so that the outside faces out whichever way round the axes are given
                tri(pos[a], pos[b], pos[d], nrm[a], nrm[b], nrm[d], prm[a], prm[b], prm[d], mat: mat, oid: oid, cull: false)
                tri(pos[b], pos[e], pos[d], nrm[b], nrm[e], nrm[d], prm[b], prm[e], prm[d], mat: mat, oid: oid, cull: false)
            }
        }
    }

    /// A thin line between two world points, of a material: for whatever is narrower than a cell.
    func thread(_ a: V3, _ b: V3, mat: UInt8, oid: UInt16, lum l: Float, par p: V3) {
        buf.thread(cam.project(a), cam.project(b), mat: mat, oid: oid, lumA: l, lumB: l, par: p)
    }

    /// A finished stroke between two world points, in a colour, drawn with the character that follows it.
    func stroke(_ a: V3, _ b: V3, _ color: V3) {
        buf.stroke(cam.project(a), cam.project(b), color)
    }
}
