import Foundation
#if canImport(simd)
import simd
#endif

/// What the cat does: one thing at a time, chosen by how much energy it has, where the yarn is and how long
/// it has been since it last came to look at you. Each thing sets how the body holds itself and where it goes;
/// `Cat` moves the body.
final class CatBrain {
    enum Act: String {
        case watch, wander, stalk, pounce, bat, chase, wrestle, tangle, groom, rest, stretch, visit
    }

    private(set) var act = Act.watch
    private var t: Float = 0
    private var dur: Float = 3
    private var stage = 0
    private var rng: RNG
    /// 0 tired ... 1 full of beans
    private(set) var energy: Float = 0.8
    /// from the options: how playful it is, 0...1
    var playful: Float = 0.5
    /// seconds between visits to the viewer; nil: never
    var visitEvery: Float? = 180 {
        didSet { if visitEvery != oldValue { nextVisit = firstVisit() } }
    }
    private(set) var sinceVisit: Float = 0
    private var nextVisit: Float = 40

    // where it is going
    private var goal: V3?
    private var goalSpeed: Float = 0
    private var faceAt: V3?
    private var reverse: Float = 0

    // what the current act keeps
    private var from = V3.zero
    private var to = V3.zero
    private var swipes = 0
    private var struck = false
    private var paw: Float = 1
    private var glass = false
    private var holdIndex = 0

    init(seed: UInt64) {
        rng = RNG(seed ^ 0xB7A1)
        energy = rng.range(0.6, 0.95)
        nextVisit = firstVisit()
    }

    private func firstVisit() -> Float {
        guard let e = visitEvery else { return .infinity }
        return min(e, rng.range(25, 50))
    }

    /// Starts coming to look at you now.
    func visitNow() { nextVisit = 0 }

    // MARK: stepping

    func step(_ dt: Float, cat: Cat, yarn: Yarn, cam: Camera) {
        t += dt
        sinceVisit += dt
        let k = cat.size
        let toBall = V3(yarn.pos.x - cat.pos.x, 0, yarn.pos.z - cat.pos.z)
        let dist = simd_length(toBall)
        let dir = dist > 1e-4 ? toBall / dist : cat.forward
        var w = Cat.Pose()
        w.tailUp = 1.0
        w.tailCurl = 0.8
        w.swish = 0.12
        w.pupil = 0.4
        cat.look = V3(yarn.pos.x, yarn.pos.y, yarn.pos.z)
        cat.reach.amount = max(cat.reach.amount - dt * 4, 0)
        cat.hold.amount = max(cat.hold.amount - dt * 3, 0)
        yarn.hug = nil
        goal = nil
        faceAt = nil
        reverse = 0

        switch act {
        case .watch:
            w.sit = stage == 0 ? 1 : 0
            w.tailUp = stage == 0 ? -0.6 : 0.9
            w.tailWrap = stage == 0 ? 1.9 : 0
            w.swish = 0.08
            faceAt = yarn.pos
            if yarn.speed > 0.5 && dist < 1.3 * k && energy > 0.3 && rng.uni() < dt * 2 { start(.chase) }
            if t > dur { choose(cat, yarn, dist, cam) }

        case .wander:
            goal = to
            goalSpeed = 0.22 * k
            cat.look = nil
            w.tailUp = 1.1
            if arrived(cat, to) || t > dur { start(.watch) }

        case .stalk:
            w.crouch = 1
            w.tailUp = -0.15
            w.tailCurl = 0.3
            w.swish = 0.35
            w.swishRate = 2.4
            w.earsBack = 0.25
            w.pupil = 0.95
            if stage == 0 {
                // creep up, stopping still now and then
                let creep = (t.truncatingRemainder(dividingBy: 1.7)) < 1.2
                goal = yarn.pos - dir * (0.34 * k)
                goalSpeed = creep ? 0.08 * k : 0
                if dist < 0.4 * k { stage = 1; t = 0 }
                if yarn.speed > 0.6 { start(.chase) }
                if t > 9 { start(.pounce) }
            } else {
                // the wiggle before the leap
                faceAt = yarn.pos
                w.wiggle = 1
                w.swish = 0.5
                w.swishRate = 3.5
                if t > 0.9 { start(.pounce) }
            }
            energy -= dt * 0.008

        case .pounce:
            if stage == 0 {
                from = cat.pos
                to = yarn.pos - dir * (0.12 * k)
                if simd_length(to - from) > 0.7 * k { to = from + norm(to - from) * (0.7 * k) }
                cat.yaw = atan2(dir.z, dir.x)
                stage = 1
                t = 0
            }
            let d: Float = 0.48
            let f = min(t / d, 1)
            cat.pos = lerp(from, to, smooth(0, 1, f))
            cat.speed = 0
            cat.leap = (0.075 * k * sin(.pi * f), f < 1 ? f : 0)
            w.tailUp = 0.3
            w.earsBack = 0.4
            w.pupil = 1
            if f >= 1 {
                cat.leap = (0, 0)
                if simd_length(yarn.pos - cat.feet[0]) < 0.12 * k || simd_length(yarn.pos - cat.feet[1]) < 0.12 * k || dist < 0.25 * k {
                    let side = cat.side * rng.range(-0.6, 0.6)
                    yarn.push((cat.forward * rng.range(0.4, 1.1) + side) * min(k, 1.5))
                    yarn.vel.y = rng.range(0.4, 0.9)
                }
                energy -= 0.05
                let r = rng.uni()
                if r < 0.3 && yarn.speed < 0.6 { start(.wrestle) } else if r < 0.75 { start(.chase) } else { start(.bat) }
            }

        case .bat:
            if stage == 0 {
                goal = yarn.pos - dir * (0.2 * k)
                goalSpeed = 0.25 * k
                w.crouch = 0.4
                if dist < 0.24 * k { stage = 1; t = 0; swipes = 1 + rng.int(3); struck = false; paw = rng.uni() < 0.5 ? -1 : 1 }
                if t > 5 || yarn.speed > 0.7 { start(.chase) }
            } else {
                faceAt = yarn.pos
                w.sit = 0.55
                w.crouch = 0.4
                w.earsBack = 0.1
                w.pupil = 0.9
                w.swish = 0.3
                let s = t.truncatingRemainder(dividingBy: 0.75)
                let raised = yarn.pos + V3(0, 0.1 * k, 0) + cat.side * (paw * 0.05 * k) - dir * (0.02 * k)
                if s < 0.35 {
                    cat.reach = (smooth(0, 0.35, s), raised, paw)
                    struck = false
                } else if s < 0.5 {
                    cat.reach = (1, lerp(raised, yarn.pos + cat.side * (-paw * 0.02 * k), smooth(0.35, 0.5, s)), paw)
                    if !struck && s > 0.44 {
                        struck = true
                        if dist < 0.32 * k {
                            yarn.push(dir * rng.range(0.35, 0.9) + cat.side * (-paw * rng.range(0.3, 0.9)))
                            yarn.vel.y = rng.range(0.2, 0.6)
                            energy -= 0.02
                        }
                        swipes -= 1
                    }
                } else {
                    cat.reach = (1 - smooth(0.5, 0.75, s), yarn.pos, paw)
                }
                if s > 0.7 && swipes <= 0 { yarn.speed > 0.4 ? start(.chase) : start(.watch) }
                if t > 6 { start(.watch) }
            }

        case .chase:
            let ahead = yarn.pos + V3(yarn.vel.x, 0, yarn.vel.z) * 0.35
            goal = ahead - dir * (0.16 * k)
            goalSpeed = clampf(0.45 + yarn.speed, 0.45, 1.1) * k * (0.6 + 0.4 * energy)
            w.tailUp = 0.5
            w.tailCurl = 0.4
            w.earsBack = 0.05
            w.pupil = 1
            energy -= dt * 0.03
            if dist < 0.28 * k && yarn.speed < 0.35 {
                let r = rng.uni()
                if r < 0.45 { start(.bat) } else if r < 0.7 { start(.wrestle) } else { start(.watch) }
            }
            if t > 7 { start(.watch) }

        case .wrestle:
            if stage == 0 {
                goal = yarn.pos - dir * (0.14 * k)
                goalSpeed = 0.3 * k
                if dist < 0.18 * k {
                    stage = 1; t = 0
                    to = cat.pos + cat.forward * (0.17 * k)
                    to.y = yarn.radius
                    w.side = rng.uni() < 0.5 ? -1 : 1
                    paw = w.side
                }
                if t > 4 { start(.watch) }
            } else {
                w.side = paw
                w.lie = 1
                w.kick = t > 0.8 ? 1 : 0
                w.tailUp = -0.2
                w.tailWrap = 0.6
                w.swish = 0.6
                w.swishRate = 2
                w.earsBack = 0.5
                w.pupil = 1
                let spot = to - cat.side * (paw * 0.08 * k)
                yarn.hug = V3(spot.x, yarn.radius, spot.z)
                cat.hold = (min(cat.hold.amount + dt * 6, 1), yarn.pos)
                cat.look = yarn.pos
                energy -= dt * 0.03
                if t > dur {
                    yarn.hug = nil
                    yarn.push(cat.forward * rng.range(0.4, 0.9) + cat.side * rng.range(-0.4, 0.4))
                    start(rng.uni() < 0.5 ? .chase : .watch)
                }
            }

        case .tangle:
            let m = yarn.strand.count
            holdIndex = min(max(holdIndex, 2), m - 1)
            let point = yarn.strand[holdIndex]
            cat.look = point
            if stage == 0 {
                let away = norm(V3(point.x - cat.pos.x, 0, point.z - cat.pos.z), cat.forward)
                goal = point - away * (0.2 * k)
                goalSpeed = 0.25 * k
                if simd_length(V3(point.x - cat.pos.x, 0, point.z - cat.pos.z)) < 0.24 * k { stage = 1; t = 0; paw = rng.uni() < 0.5 ? -1 : 1 }
                if t > 6 { start(.watch) }
            } else {
                faceAt = point
                w.crouch = 0.7
                w.pupil = 1
                w.swish = 0.4
                let a = min(t * 3, 1)
                if t < 0.4 {
                    cat.reach = (a, point + V3(0, 0.04 * k, 0), paw)
                } else {
                    let paw = cat.feet[self.paw < 0 ? 0 : 1]
                    yarn.held = (holdIndex, V3(paw.x, 0.004, paw.z))
                    cat.reach = (1, V3(paw.x, 0.006, paw.z), self.paw)
                    // pulling it back, shaking the head
                    reverse = -0.07 * k
                    w.tilt = 0.25 * sin(t * 18)
                }
                if t > 2.2 { yarn.held = nil; start(.watch) }
            }

        case .groom:
            w.sit = 1
            w.groom = (t.truncatingRemainder(dividingBy: 4)) < 3 ? 1 : 0
            w.tailUp = -0.6
            w.tailWrap = 1.9
            w.lid = 0.55
            w.swish = 0.04
            cat.look = cat.head + cat.forward * 0.1 - V3(0, 0.12 * k, 0)
            energy += dt * 0.01
            if t > dur { start(.watch) }

        case .rest:
            w.crouch = 1
            w.loaf = 1
            w.tailUp = -0.4
            w.tailWrap = 2.1
            w.lid = t > 2 ? 0.92 : 0.5
            w.swish = 0.02
            w.earsBack = 0.1
            cat.look = cat.head + cat.forward * 0.3 - V3(0, 0.05 * k, 0)
            energy += dt * 0.06
            if yarn.speed > 0.8 && dist < 0.6 * k { start(.watch) }
            if t > dur { start(.stretch) }

        case .stretch:
            w.stretch = t < 1.8 ? 1 : 0
            w.tailUp = 1.2
            w.lid = t < 1.2 ? 0.6 : 0
            cat.look = nil
            if t > 2.6 { start(.watch) }

        case .visit:
            visit(cat, yarn, cam, &w)
        }

        energy = clampf(energy, 0, 1)
        cat.want = w
        steer(dt, cat)
    }

    private func visit(_ cat: Cat, _ yarn: Yarn, _ cam: Camera, _ w: inout Cat.Pose) {
        let k = cat.size
        // close enough for the face to fill the view, far enough for the whole head to stay in it
        let near = CatBrain.near(cat, cam)
        w.tailUp = 1.3
        w.tailCurl = 1.1
        w.swish = 0.1
        w.pupil = 0.75
        switch stage {
        case 0:
            goal = to
            goalSpeed = 0.3 * k
            cat.look = simd_length(cat.pos - to) < 0.8 ? cam.pos : nil
            if arrived(cat, to) { stage = 1; t = 0; dur = rng.range(4.5, 8); glass = rng.uni() < 0.3 }
            if t > 14 { stage = 1; t = 0; dur = 5 }
        case 1, 2:
            // sitting, looking at you: slow blinks, a tilt of the head
            faceAt = cam.pos
            cat.look = cam.pos
            w.sit = stage == 1 ? 1 : 0
            w.pupil = 0.85
            w.tailUp = stage == 1 ? -0.5 : 1.3
            w.tailWrap = stage == 1 ? 1.7 : 0
            let blinkAt: [Float] = [1.3, 3.6, 6.2]
            for b in blinkAt where t > b && t < b + 1.0 { w.lid = 0.88 }
            w.tilt = t > 2.2 && t < 4.6 ? 0.22 : 0
            if glass && stage == 1 && t > 2.4 && t < 2.5 {
                stage = 2
                from = cat.pos
            }
            if stage == 2 {
                // up to the glass for a sniff
                let close = V3(from.x, 0, cam.pos.z - near * 0.72)
                goal = close
                goalSpeed = 0.07 * k
                w.tilt = 0.06 * sin(t * 11)
            }
            if t > dur {
                stage = 3
                t = 0
                to = fitted(V3(yarn.pos.x, 0, yarn.pos.z) + norm(cat.pos - yarn.pos, V3(0, 0, 1)) * (0.3 * k), cat, cam)
                sinceVisit = 0
                if let e = visitEvery { nextVisit = e * rng.range(0.75, 1.25) }
            }
        default:
            goal = to
            goalSpeed = 0.42 * k
            cat.look = nil
            w.tailUp = 1.0
            if arrived(cat, to) || t > 10 { start(.watch) }
        }
    }

    // MARK: choosing

    private func start(_ a: Act) {
        act = a
        t = 0
        stage = 0
        swipes = 0
        switch a {
        case .watch:
            dur = rng.range(2, 5)
            stage = rng.uni() < 0.7 ? 0 : 1
        case .groom: dur = rng.range(4, 8)
        case .rest: dur = rng.range(9, 20)
        case .wrestle: dur = rng.range(2.5, 4.5)
        case .wander: dur = 10
        default: dur = 6
        }
    }

    private func choose(_ cat: Cat, _ yarn: Yarn, _ dist: Float, _ cam: Camera) {
        let k = cat.size
        if sinceVisit > nextVisit && visitEvery != nil {
            start(.visit)
            planVisit(cat, cam)
            return
        }
        let play = energy * (0.4 + 1.2 * playful)
        var options: [(Act, Float)] = [(.watch, 0.6), (.groom, 0.5 * (1.2 - energy)), (.wander, 0.35)]
        options.append((.rest, energy < 0.3 ? 2.5 : 0.15 * (1 - playful)))
        if dist < 0.3 * k { options.append((.bat, 2.5 * play)); options.append((.wrestle, 0.8 * play)) }
        if dist > 0.35 * k && dist < 1.4 * k { options.append((.stalk, 2.2 * play)) }
        if dist > 0.3 * k { options.append((.chase, 1.0 * play)) }
        options.append((.tangle, 0.6 * play))
        let total = options.reduce(0) { $0 + $1.1 }
        var r = rng.uni() * total
        var pick = Act.watch
        for (a, wgt) in options {
            r -= wgt
            if r <= 0 { pick = a; break }
        }
        start(pick)
        if pick == .wander {
            to = fitted(V3(rng.range(-0.8, 0.8), 0, rng.range(-0.9, 0.3)), cat, cam)
        }
        if pick == .tangle { holdIndex = max(yarn.strand.count / 2 + rng.int(yarn.strand.count / 2), 2) }
    }

    /// Starts the visit right away, with where it goes worked out.
    func planVisit(_ cat: Cat, _ cam: Camera) {
        to = V3(rng.range(-0.1, 0.1), 0, cam.pos.z - CatBrain.near(cat, cam))
    }

    /// As close as the cat can sit with the tips of its ears still in view.
    static func near(_ cat: Cat, _ cam: Camera) -> Float {
        let top = 0.43 * cat.size
        // how far above the middle of the view its top edge is, as a slope
        let edge = Float(cam.cy) / cam.focal * 0.85
        let tilt = cam.fwd.y
        let slope = (edge + tilt) / max(1 - edge * tilt, 0.1)
        return max(0.5, (top - cam.pos.y) / max(slope, 0.05) + 0.06)
    }

    var visiting: Bool { act == .visit }

    // MARK: going places

    private func arrived(_ cat: Cat, _ p: V3) -> Bool {
        simd_length(V3(p.x - cat.pos.x, 0, p.z - cat.pos.z)) < 0.05 * cat.size
    }

    /// Kept to the floor the eye can see.
    func fitted(_ p: V3, _ cat: Cat, _ cam: Camera) -> V3 {
        let zr = Room.playZ(cam)
        var q = p
        q.z = clampf(q.z, zr.lowerBound, zr.upperBound)
        let w = Room.playHalfWidth(cam, z: q.z)
        q.x = clampf(q.x, -w, w)
        q.y = 0
        return q
    }

    private func steer(_ dt: Float, _ cat: Cat) {
        var wantSpeed: Float = 0
        var wantTurn: Float = 0
        if let g = goal {
            let d = V3(g.x - cat.pos.x, 0, g.z - cat.pos.z)
            let dist = simd_length(d)
            if dist > 0.03 * cat.size {
                let err = wrapAngle(atan2(d.z, d.x) - cat.yaw)
                let most = 2.6 + goalSpeed * 3
                wantTurn = clampf(err * 5, -most, most)
                let c = max(cos(err), 0)
                wantSpeed = goalSpeed * c * c * clampf(dist / (0.22 * cat.size), 0.25, 1)
            }
        } else if let f = faceAt {
            let d = V3(f.x - cat.pos.x, 0, f.z - cat.pos.z)
            if simd_length(d) > 1e-3 {
                let err = wrapAngle(atan2(d.z, d.x) - cat.yaw)
                if abs(err) > 0.12 { wantTurn = clampf(err * 3.5, -2.4, 2.4) }
            }
        }
        if reverse != 0 { wantSpeed = reverse }
        // it does not turn while sitting or lying: it gets up first
        let down = max(cat.pose.sit, cat.pose.lie, cat.pose.loaf)
        if down > 0.4 && goal != nil { wantSpeed = 0; wantTurn *= 0.2 }
        if cat.pose.lie > 0.2 { wantTurn = 0 }
        let accel: Float = 2.4 * cat.size
        cat.speed += clampf(wantSpeed - cat.speed, -accel * dt, accel * dt)
        cat.turnRate += (wantTurn - cat.turnRate) * (1 - exp(-10 * dt))
    }
}
