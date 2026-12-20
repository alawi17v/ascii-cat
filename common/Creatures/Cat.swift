import Foundation
#if canImport(simd)
import simd
#endif

/// The cat's coat.
enum Coat: String, CaseIterable {
    case orangeTabby, greyTabby, black, white, tuxedo, calico

    var title: String {
        switch self {
        case .orangeTabby: return "Orange tabby"
        case .greyTabby: return "Grey tabby"
        case .black: return "Black"
        case .white: return "White"
        case .tuxedo: return "Tuxedo"
        case .calico: return "Calico"
        }
    }

    var eye: V3 {
        switch self {
        case .black: return rgb(214, 186, 60)
        case .white: return rgb(110, 170, 220)
        case .greyTabby: return rgb(150, 190, 90)
        default: return rgb(190, 170, 70)
        }
    }
}

/// The body of the cat: where it is, which way it faces, how it holds itself, and its skeleton worked out from
/// that each frame. What it does is decided by `CatBrain`; this file only moves and draws the body.
///
/// The skeleton is worked out at the cat's own size with the cat at the origin, then scaled and moved to `pos`.
final class Cat {
    /// the point on the floor under the middle of the body
    var pos: V3
    /// which way it faces, radians in the floor's plane: forward is (cos, 0, sin)
    var yaw: Float
    /// forward speed, world units a second at the cat's own size of 1
    var speed: Float = 0
    var turnRate: Float = 0
    /// how large, 1 the size of a house cat
    var size: Float = 1
    var coat = Coat.orangeTabby

    /// How it holds itself: everything here eases towards what `want` says.
    struct Pose {
        var crouch: Float = 0
        var sit: Float = 0
        var lie: Float = 0
        var loaf: Float = 0
        var stretch: Float = 0
        /// which side it lies on
        var side: Float = 1
        /// the tail: how far up from level, how far it hooks over at the end, how far it wraps round to one side
        var tailUp: Float = 1.0
        var tailCurl: Float = 0.8
        var tailWrap: Float = 0
        var swish: Float = 0.15
        var swishRate: Float = 1.2
        var earsBack: Float = 0
        /// pupils: 0 slits, 1 round and black
        var pupil: Float = 0.45
        /// the eyelids: 0 open, 1 shut
        var lid: Float = 0
        var tilt: Float = 0
        var wiggle: Float = 0
        var kick: Float = 0
        var groom: Float = 0
    }
    var pose = Pose()
    var want = Pose()

    /// where it looks, a point in the room; nil: ahead
    var look: V3?
    /// a front paw reaching for a point: how far (0...1), the point, which paw (-1 left, 1 right)
    var reach: (amount: Float, at: V3, side: Float) = (0, .zero, 1)
    /// both front paws held round a point (the ball, when wrestling)
    var hold: (amount: Float, at: V3) = (0, .zero)
    /// how high the body is off the floor in a leap, and how far through the leap (0...1)
    var leap: (height: Float, amount: Float) = (0, 0)

    private var phase: Float = 0
    private var time: Float = 0
    private var blinkIn: Float = 3
    private var blinking: Float = 0
    private var breath: Float = 0

    // the skeleton, in the room
    private(set) var spine: [V3] = []
    private(set) var neck: [V3] = []
    private(set) var head = V3.zero
    private(set) var headF = V3(1, 0, 0)
    private(set) var headU = V3(0, 1, 0)
    private(set) var headS = V3(0, 0, 1)
    private(set) var legs: [[V3]] = []
    /// the feet: left front, right front, left hind, right hind
    private(set) var feet: [V3] = [.zero, .zero, .zero, .zero]
    private(set) var footVel: [V3] = [.zero, .zero, .zero, .zero]
    private(set) var tail: [V3] = []
    private var tailLocal: [V3] = []
    private var headDir = V3(1, 0, 0)

    var forward: V3 { V3(cos(yaw), 0, sin(yaw)) }
    var side: V3 { V3(-sin(yaw), 0, cos(yaw)) }

    init(at p: V3, yaw: Float, seed: UInt64) {
        pos = p
        self.yaw = yaw
        var rng = RNG(seed ^ 0xCA7)
        blinkIn = rng.range(1, 4)
        phase = rng.uni()
        rig(1 / 60, settle: true)
    }

    /// Where the eyes are, between the two.
    var eyes: V3 { head + headF * (0.046 * size) + headU * (0.012 * size) }
    /// the middle of the body, in the room
    var middle: V3 { spine.count > 3 ? spine[2] : pos }
    /// the reach of the body around its middle on the floor
    var bodyRadius: Float { 0.11 * size }

    func step(_ dt: Float) {
        time += dt
        ease(dt)
        // move
        yaw = wrapAngle(yaw + turnRate * dt)
        pos += forward * (speed * dt)
        // blinking now and then, quickly
        blinkIn -= dt
        if blinkIn <= 0 {
            blinking = 0.16
            blinkIn = 2.5 + 4 * hash01(Int(time * 10), 77)
        }
        blinking = max(blinking - dt, 0)
        breath += dt * TAU * (pose.loaf > 0.5 || pose.lie > 0.5 ? 0.32 : 0.5)
        // the gait: a cycle of four feet, faster as it goes faster
        let moving = max(abs(speed), abs(turnRate) * 0.12)
        let stride = clampf(moving * 0.42, 0.02, 0.17)
        phase += dt * moving / (stride / 0.62) * (moving > 0.01 ? 1 : 0)
        phase = phase.truncatingRemainder(dividingBy: 1000)
        rig(dt, settle: false)
    }

    private func ease(_ dt: Float) {
        func go(_ a: inout Float, _ b: Float, _ rate: Float) { a += (b - a) * (1 - exp(-rate * dt)) }
        go(&pose.crouch, want.crouch, 5)
        go(&pose.sit, want.sit, 3.2)
        go(&pose.lie, want.lie, 2.4)
        go(&pose.loaf, want.loaf, 2)
        go(&pose.stretch, want.stretch, 2.5)
        if want.lie < 0.05 || pose.lie < 0.05 { pose.side = want.side }
        go(&pose.tailUp, want.tailUp, 2.5)
        go(&pose.tailCurl, want.tailCurl, 2.5)
        go(&pose.tailWrap, want.tailWrap, 1.5)
        go(&pose.swish, want.swish, 3)
        go(&pose.swishRate, want.swishRate, 3)
        go(&pose.earsBack, want.earsBack, 6)
        go(&pose.pupil, want.pupil, 2)
        go(&pose.lid, want.lid, 4)
        go(&pose.tilt, want.tilt, 3)
        go(&pose.wiggle, want.wiggle, 6)
        go(&pose.kick, want.kick, 4)
        go(&pose.groom, want.groom, 4)
    }

    // MARK: the skeleton

    private static func ik(_ a: V3, _ t: V3, _ l1: Float, _ l2: Float, pole: V3) -> V3 {
        let d0 = t - a
        let d = clampf(simd_length(d0), abs(l1 - l2) + 1e-3, l1 + l2 - 1e-3)
        let dir = norm(d0, V3(0, -1, 0))
        let cosA = clampf((l1 * l1 + d * d - l2 * l2) / (2 * l1 * d), -1, 1)
        let along = l1 * cosA, h = l1 * (1 - cosA * cosA).squareRoot()
        let pd = norm(pole - dir * simd_dot(pole, dir), V3(0, 1, 0))
        return a + dir * along + pd * h
    }

    /// Works the skeleton out from where the cat is and how it holds itself.
    private func rig(_ dt: Float, settle: Bool) {
        let p = pose
        let U = V3(0, 1, 0)
        let F = forward, S = side
        let roll = p.lie * p.side * 1.3
        let Ur = U * cos(roll) + S * sin(roll)
        let Sr = norm(simd_cross(F, Ur))
        let k = size
        @inline(__always) func w(_ v: V3) -> V3 { pos + v * k }

        // the hips and shoulders, forward and up from the middle
        var hip = (f: Float(-0.13), h: Float(0.2)), sh = (f: Float(0.13), h: Float(0.195))
        func mix(_ a: inout (f: Float, h: Float), _ b: (Float, Float), _ t: Float) { a.f = lerp(a.f, b.0, t); a.h = lerp(a.h, b.1, t) }
        mix(&hip, (-0.15, 0.13), p.crouch); mix(&sh, (0.13, 0.095), p.crouch)
        mix(&hip, (-0.13, 0.085), p.loaf); mix(&sh, (0.12, 0.09), p.loaf)
        mix(&hip, (-0.14, 0.22), p.stretch); mix(&sh, (0.16, 0.085), p.stretch)
        mix(&hip, (-0.06, 0.07), p.sit); mix(&sh, (0.07, 0.19), p.sit)
        mix(&hip, (-0.15, 0.075), p.lie); mix(&sh, (0.15, 0.075), p.lie)
        let moving = min(abs(speed) * 3, 1) * (1 - p.sit) * (1 - p.lie)
        let bob = 0.006 * sin(phase * TAU * 2) * moving
        let lift = leap.height
        let hipUp: Float = hip.h + bob + lift
        let wiggle: Float = p.wiggle * sin(time * 15) * 0.014
        let hipL: V3 = F * hip.f + U * hipUp + S * wiggle
        let shUp: Float = sh.h + bob * 0.6 + lift
        let shL: V3 = F * sh.f + U * shUp
        let d = shL - hipL
        let Fs = norm(d, F)
        let Ub = norm(Ur - Fs * simd_dot(Ur, Fs), U)
        let arch = lerp(0.012, -0.006, p.crouch) * (1 - p.sit)
        let tailEnd: V3 = hipL - Fs * 0.07 - Ub * 0.008
        let back1: V3 = hipL + d * 0.33 + Ub * arch
        let back2: V3 = hipL + d * 0.66 + Ub * arch
        let withers: V3 = shL + Fs * 0.045 + Ub * 0.02
        let spineL: [V3] = [tailEnd, hipL, back1, back2, shL, withers]
        spine = spineL.map(w)
        let neckBase = shL + Fs * 0.045 + Ub * 0.025

        // the head: held up, or low and forward when it crouches
        var hv = norm(F * 0.5 + U * 0.86)
        hv = norm(lerp(hv, norm(F * 0.95 + U * 0.25), p.crouch * (1 - p.sit)))
        hv = norm(lerp(hv, norm(F * 0.8 + U * 0.45), p.loaf))
        hv = norm(lerp(hv, norm(F * 0.9 - U * 0.1), p.stretch))
        hv = norm(hv - U * (0.5 * p.groom))
        let headL = neckBase + hv * 0.058
        head = w(headL)
        // which way it looks, kept to what a neck can do
        var want = F - U * 0.12
        if let t = look { want = norm(t - head) }
        let flat = norm(V3(want.x, 0, want.z), F)
        var rel = atan2(simd_dot(flat, S), simd_dot(flat, F))
        rel = clampf(rel, -1.35, 1.35)
        let pitch = clampf(asin(clampf(want.y, -1, 1)), -0.9, 0.75)
        let dirFlat = F * cos(rel) + S * sin(rel)
        let target = dirFlat * cos(pitch) + U * sin(pitch)
        headDir = settle ? target : norm(lerp(headDir, target, 1 - exp(-7 * dt)), target)
        headF = headDir
        var hs = norm(simd_cross(headF, U), S)
        var hu = simd_cross(hs, headF)
        let tilt = p.tilt + roll * 0.45
        let ct = cos(tilt), st = sin(tilt)
        (hu, hs) = (hu * ct + hs * st, hs * ct - hu * st)
        headU = hu
        headS = hs
        neck = [shL + Fs * 0.01 + Ub * 0.01, neckBase, headL - headDir * 0.022].map(w)

        // the feet: where they would stand, stepping in turn when it moves
        let fwdOff: [Float] = abs(speed) > 0.45 ? [0, 0.5, 0.5, 0] : [0.25, 0.75, 0, 0.5]
        var targets = [V3](repeating: .zero, count: 4)
        var anchors = [V3](repeating: .zero, count: 4)
        let gaitAmt = min(max(abs(speed), abs(turnRate) * 0.12) * 6, 1)
        let stride = clampf(abs(speed) * 0.42, 0.02, 0.17) * (speed < 0 ? -1 : 1)
        for i in 0..<4 {
            let front = i < 2
            let s: Float = i % 2 == 0 ? -1 : 1
            var f: V3
            if front {
                anchors[i] = shL + Sr * (s * 0.042) - Ub * 0.035
                f = F * (sh.f + 0.01) + S * (s * 0.042)
            } else {
                anchors[i] = hipL + Sr * (s * 0.048) - Ub * 0.02
                f = F * hip.f + S * (s * 0.05)
            }
            // stepping
            let ph = (phase + fwdOff[i]).truncatingRemainder(dividingBy: 1)
            let swing: Float = 0.36
            var x: Float, up: Float = 0
            if ph < swing {
                let t = ph / swing
                x = -0.5 + smooth(0, 1, t)
                up = sin(.pi * t) * min(0.022 + abs(speed) * 0.05, 0.06)
            } else {
                x = 0.5 - (ph - swing) / (1 - swing)
            }
            // turning on the spot: the feet step round
            let turnStep = turnRate * 0.03 * (front ? 1 : -1)
            let onSpot: Float = abs(speed) < 0.05 ? 1 : 0
            let step: V3 = F * (x * stride) + S * (x * turnStep * onSpot) + U * up
            f += step * gaitAmt
            // a play bow
            if front { f += F * (0.14 * p.stretch) }
            // sitting
            let sitF: V3
            if front { sitF = F * 0.1 + S * (s * 0.032) } else { sitF = F * 0.01 + S * (s * 0.066) }
            f = lerp(f, sitF, p.sit)
            // a loaf: tucked under
            let loafF: V3
            if front {
                loafF = F * 0.11 + S * (s * 0.028) + U * 0.018
            } else {
                loafF = F * -0.07 + S * (s * 0.075) + U * 0.02
            }
            f = lerp(f, loafF, p.loaf)
            // lying on its side: the legs out to the side, the hind ones kicking
            let lieOut: Float = front ? 0.05 : -0.03
            var lieF: V3 = anchors[i] - Ur * 0.15 + F * lieOut
            if !front {
                let kickPhase: Float = time * 15 + s
                let kickF: Float = 0.07 * p.kick * sin(kickPhase)
                let kickU: Float = 0.03 * p.kick * cos(kickPhase)
                lieF += F * kickF - Ur * kickU
            }
            lieF.y = max(lieF.y, 0.02)
            f = lerp(f, lieF, p.lie)
            // in the air: stretched out
            if leap.amount > 0 {
                let stretchOut: V3
                if front { stretchOut = F * 0.13 - U * 0.08 } else { stretchOut = F * -0.13 - U * 0.07 }
                let air: V3 = anchors[i] + stretchOut
                f = lerp(f, air, sin(.pi * leap.amount))
            }
            targets[i] = f
        }
        // a paw reaching out, both held round something, one at the mouth
        if reach.amount > 0 {
            let i = reach.side < 0 ? 0 : 1
            targets[i] = lerp(targets[i], (reach.at - pos) / k, reach.amount)
        }
        if hold.amount > 0 {
            let at = (hold.at - pos) / k
            targets[0] = lerp(targets[0], at - S * 0.02 + U * 0.03, hold.amount)
            targets[1] = lerp(targets[1], at + S * 0.02 + U * 0.03, hold.amount)
        }
        if p.groom > 0 {
            let mouth = headL + headDir * 0.035 - headU * 0.03
            let lick = mouth + headU * (0.012 * sin(time * 9))
            targets[1] = lerp(targets[1], lick, p.groom)
        }

        // the legs, each from its shoulder or hip to its foot
        var newLegs: [[V3]] = []
        for i in 0..<4 {
            let front = i < 2
            var f = targets[i]
            f.y = max(f.y, 0.012)
            let a = anchors[i]
            if front {
                let toward = norm(a - f, U)
                let wrist = f + norm(lerp(U, toward, max(p.lie, p.groom, reach.amount)), U) * 0.028
                let elbow = Cat.ik(a, wrist, 0.105, 0.1, pole: -F - Ub * 0.3)
                newLegs.append([a, elbow, wrist, f].map(w))
            } else {
                var hd = norm(-F * 0.55 + U * 0.8)
                hd = norm(lerp(hd, norm(-F + U * 0.15), max(p.sit, p.loaf)))
                hd = norm(lerp(hd, norm(a - f), p.lie * 0.7))
                let hock = f + hd * 0.065
                let knee = Cat.ik(a, hock, 0.105, 0.105, pole: F + Ub * 0.2)
                newLegs.append([a, knee, hock, f].map(w))
            }
            let wf = w(f)
            if !settle && dt > 0 { footVel[i] = (wf - feet[i]) / dt }
            feet[i] = wf
        }
        legs = newLegs

        // the tail: a curve from the rump, swishing, and following a little behind
        let n = 12
        let seg: Float = 0.024
        var pts: [V3] = [spineL[0]]
        var at = spineL[0]
        let base = -Fs
        let bflat = norm(V3(base.x, 0, base.z), -F)
        let bside = simd_cross(U, bflat)
        for i in 0..<n {
            let t = Float(i + 1) / Float(n)
            let pitch = p.tailUp * (1 - 0.3 * t) + p.tailCurl * t * t
            let yaw = p.tailWrap * p.side * t + p.swish * sin(time * p.swishRate * TAU - Float(i) * 0.5) * (0.25 + t)
            let flat = bflat * cos(yaw) + bside * sin(yaw)
            var dir = flat * cos(pitch) + U * sin(pitch)
            if p.lie > 0 { dir = norm(lerp(dir, flat * cos(yaw) - Ur * 0.1, p.lie * 0.6)) }
            at += dir * seg
            at.y = max(at.y, 0.014)
            pts.append(at)
        }
        if tailLocal.count != pts.count || settle {
            tailLocal = pts
        } else {
            tailLocal[0] = pts[0]
            for i in 1..<pts.count {
                let rate = 14 - Float(i) * 0.8
                tailLocal[i] = lerp(tailLocal[i], pts[i], 1 - exp(-rate * dt))
                // keep the length of each piece
                let dd = tailLocal[i] - tailLocal[i - 1]
                tailLocal[i] = tailLocal[i - 1] + norm(dd, base) * seg
                tailLocal[i].y = max(tailLocal[i].y, 0.014)
            }
        }
        tail = tailLocal.map(w)
    }

    // MARK: drawing

    /// object ids: body 1, head 2, legs 3...6, tail 7, ears 8, face 9
    func draw(_ mesh: Mesh, oid: UInt16) {
        let k = size
        let breathe = 1 + 0.035 * sin(breath)
        let torsoR: [(Float, Float)] = [(0.042, 0.048), (0.066, 0.076), (0.07 * breathe, 0.084 * breathe),
                                       (0.066 * breathe, 0.08 * breathe), (0.06, 0.072), (0.048, 0.056)]
        let Ub = norm(headU * 0.2 + V3(0, 1, 0) * cos(pose.lie * pose.side * 1.3) + side * sin(pose.lie * pose.side * 1.3))
        mesh.tube(spine, radii: torsoR.map { ($0.0 * k, $0.1 * k) }, up: Ub, ring: 12, mat: Mat.fur, oid: oid) { i, a in
            V3(Float(i) * 0.06, -sin(a), 0)
        }
        mesh.tube(neck, radii: [(0.046 * k, 0.05 * k), (0.042 * k, 0.044 * k), (0.036 * k, 0.036 * k)], up: headU,
                  ring: 10, mat: Mat.fur, oid: oid) { i, a in V3(0.36 + Float(i) * 0.03, -sin(a) * 0.8 + 0.2, 0) }
        // legs
        for (i, leg) in legs.enumerated() {
            let front = i < 2
            let r: [(Float, Float)] = front ? [(0.034, 0.038), (0.023, 0.024), (0.017, 0.018), (0.015, 0.015)]
                : [(0.046, 0.056), (0.028, 0.03), (0.018, 0.018), (0.015, 0.015)]
            mesh.tube(leg, radii: r.map { ($0.0 * k, $0.1 * k) }, up: forward, ring: 7, mat: Mat.fur, oid: oid + 2 + UInt16(i)) { j, a in
                V3(Float(j) * 0.045, Float(j) >= 2 ? 0.7 : 0.1, 2)
            }
            let f = leg[3]
            let toe = norm(V3(forward.x, 0, forward.z))
            mesh.ellipsoid(f + V3(0, 0.008 * k, 0) + toe * (0.008 * k), toe * (0.02 * k), V3(0, 0.012 * k, 0),
                           side * (0.016 * k), lat: 4, lon: 7, mat: Mat.fur, oid: oid + 2 + UInt16(i)) { _ in V3(0, 0.8, 4) }
        }
        // tail
        let n = tail.count
        mesh.tube(tail, radii: (0..<n).map { j in
            let t = Float(j) / Float(max(n - 1, 1))
            let r = lerp(0.021, 0.012, t) * k
            return (r, r)
        }, up: V3(0, 1, 0), ring: 6, mat: Mat.fur, oid: oid + 6) { j, a in V3(Float(j) * 0.024, -sin(a) * 0.3, 3) }
        drawHead(mesh, oid: oid)
    }

    private func drawHead(_ mesh: Mesh, oid: UInt16) {
        let k = size * 1.18
        let c = head, F = headF, U = headU, S = headS
        mesh.ellipsoid(c, S * (0.05 * k), U * (0.044 * k), F * (0.046 * k), lat: 8, lon: 12, mat: Mat.fur, oid: oid + 1) { u in
            // forehead stripes run back over the head; the chin is the belly's
            V3(u.x * 0.5, -u.y * 0.9 + (u.z > 0.5 ? 0.25 : 0), 1)
        }
        let mc = c + F * (0.033 * k) - U * (0.017 * k)
        mesh.ellipsoid(mc, S * (0.029 * k), U * (0.02 * k), F * (0.024 * k), lat: 6, lon: 10, mat: Mat.fur, oid: oid + 1) { u in
            V3(0, 0.4 - u.y * 0.6, 5)
        }
        // ears: a triangle of fur, the pink inside in front of it; turned back when it is cross or hunting
        let back = pose.earsBack
        for s in [Float(-1), 1] {
            let b1 = c + S * (s * 0.012 * k) + U * (0.036 * k) + F * (0.004 * k)
            let b2 = c + S * (s * 0.046 * k) + U * (0.022 * k) - F * (0.004 * k)
            let up = c + S * (s * 0.04 * k) + U * (0.088 * k) + F * (0.004 * k)
            let flat = c + S * (s * 0.08 * k) + U * (0.045 * k) - F * (0.03 * k)
            let tip = lerp(up, flat, back)
            let n = norm(F - S * (s * 0.2))
            mesh.tri(b1, b2, tip, n, n, n, V3(0, 0.1, 1), V3(0, 0.1, 1), V3(0, 0.1, 1), mat: Mat.fur, oid: oid + 7, cull: false)
            let inset = F * (0.003 * k)
            let i1 = lerp(b1, b2, 0.18) + inset, i2 = lerp(b1, b2, 0.82) + inset
            let it = lerp(lerp(b1, b2, 0.5), tip, 0.78) + inset
            mesh.tri(i1, i2, it, n, n, n, .zero, .zero, .zero, mat: Mat.pink, oid: oid + 8, cull: false)
        }
        // the eyes, closing from above and below
        let open = 1 - max(pose.lid, blinking > 0 ? 1 : 0)
        for s in [Float(-1), 1] {
            let e = c + F * (0.044 * k) + U * (0.011 * k) + S * (s * 0.022 * k)
            let ef = norm(F * 0.85 + S * (s * 0.45))
            let es = norm(simd_cross(ef, U))
            mesh.ellipsoid(e, es * (0.0125 * k), U * (max(open, 0.08) * 0.011 * k), ef * (0.005 * k), lat: 5, lon: 8,
                           mat: Mat.eye, oid: oid + 8) { u in V3(u.x * -s, u.y, max(open, 0.08)) }
        }
        // the nose
        let nose = mc + F * (0.024 * k) + U * (0.009 * k)
        let nn = norm(F + U * 0.3)
        mesh.tri(nose - S * (0.008 * k), nose + S * (0.008 * k), nose - U * (0.008 * k) + F * (0.002 * k),
                 nn, nn, nn, .zero, .zero, .zero, mat: Mat.pink, oid: oid + 8, cull: false)
        // whiskers, three a side
        let wc: V3 = coat == .white ? rgb(150, 150, 150) : rgb(220, 218, 205)
        for s in [Float(-1), 1] {
            for j in 0..<3 {
                let a = mc + S * (s * 0.02 * k) + F * (0.012 * k) + U * (Float(1 - j) * 0.005 * k)
                let b = a + (S * (s * 0.05) + F * (0.016 - 0.01 * pose.earsBack) + U * (Float(1 - j) * 0.01 - 0.006)) * k
                mesh.stroke(a, b, wc * 0.55)
            }
        }
    }

    // MARK: the characters

    static let furRamp: [UInt8] = Array(":-=+*#%@".utf8)

    /// The colour of the coat at a point: `p` is the material parameter of a fur cell.
    func furColor(_ p: V3) -> V3 {
        let along = p.x, belly = p.y, part = Int(p.z.rounded())
        let stripes: Bool
        switch part {
        case 1: stripes = sin(along * 70) > 0.3 && belly < 0.2
        case 5: stripes = false
        default: stripes = sin(along * (part == 2 ? 65 : 52) + 0.6 * sin(belly * 4)) > 0.35 && belly < 0.45
        }
        switch coat {
        case .orangeTabby:
            if belly > 0.6 || part == 5 { return rgb(240, 196, 140) }
            return stripes ? rgb(190, 92, 32) : rgb(236, 142, 58)
        case .greyTabby:
            if belly > 0.6 || part == 5 { return rgb(206, 200, 190) }
            return stripes ? rgb(70, 72, 78) : rgb(150, 150, 154)
        case .black:
            return part == 5 ? rgb(70, 66, 72) : rgb(64, 60, 70)
        case .white:
            return rgb(236, 234, 228)
        case .tuxedo:
            if belly > 0.5 || part == 4 || part == 5 || (part == 2 && belly > 0.6) { return rgb(236, 234, 228) }
            return rgb(52, 50, 58)
        case .calico:
            if belly > 0.55 || part == 4 || part == 5 { return rgb(238, 232, 222) }
            let n = vnoise(along * 9 + Float(part) * 3.3, belly * 3 + Float(part))
            if n > 0.58 { return rgb(214, 120, 48) }
            if n < 0.36 { return rgb(46, 42, 46) }
            return rgb(238, 232, 222)
        }
    }

    func furCell(_ p: V3, lum: Float) -> (UInt8, V3) {
        let base = furColor(p)
        let l = clampf(lum, 0, 1.2)
        let r = Cat.furRamp
        let g = r[min(Int(l / 1.2 * Float(r.count)), r.count - 1)]
        return (g, base * (0.42 + 0.7 * l))
    }

    /// The character and colour of an eye cell: `p` is (across, up, how open) inside the eye.
    func eyeCell(_ p: V3, big: Bool) -> (UInt8, V3) {
        let open = p.z
        if open < 0.25 { return (ch("-"), rgb(30, 26, 24)) }
        let pupilW = lerp(0.14, 0.7, pose.pupil)
        if abs(p.x) < pupilW && abs(p.y) < 0.92 {
            if big && p.x < -pupilW * 0.2 && p.y > 0.35 && p.x > -pupilW * 0.9 { return (ch("o"), rgb(240, 240, 235)) }
            return (big ? ch("@") : ch("0"), rgb(14, 12, 12))
        }
        return (big ? ch("O") : ch("o"), coat.eye)
    }
}
