// The engine's own checks, run without a screen: `make check`.
//
// Every coat, size and option is run for some simulated minutes, and the check fails if the cat or the yarn
// leaves the room, a number stops being one, a frame comes out empty, or the cat never does what it should.
import Foundation
#if canImport(simd)
import simd
#endif

var failures = 0
func fail(_ s: String) {
    failures += 1
    print("FAIL: \(s)")
}

func finite(_ v: V3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }

/// Runs a scene and watches it; returns which acts it saw.
@discardableResult
func run(_ name: String, prefs: Preferences, seed: UInt64, minutes: Float, cols: Int = 190, rows: Int = 62) -> Set<String> {
    let scene = CatScene(cols: cols, rows: rows, cellAspect: 2, seed: seed)
    prefs.apply(to: scene)
    var seen = Set<String>()
    var visitClose: Float = .infinity
    let steps = Int(minutes * 60 * 30)
    let zr = Room.playZ(scene.cam)
    for k in 0..<steps {
        scene.advance(1 / 30)
        seen.insert(scene.doing)
        let c = scene.cat, y = scene.yarn
        if !finite(c.pos) || !finite(y.pos) || !c.yaw.isFinite {
            fail("\(name): a position stopped being a number at \(k / 30) s")
            return seen
        }
        if y.pos.z < Room.wallZ || y.pos.y < y.radius - 0.005 || y.pos.y > 1 {
            fail("\(name): the yarn left the room at \(k / 30) s: \(y.pos)")
            return seen
        }
        if c.pos.z < zr.lowerBound - 0.2 || c.pos.z > scene.cam.pos.z - 0.3 {
            fail("\(name): the cat left the floor in view at \(k / 30) s: \(c.pos)")
            return seen
        }
        if scene.brain.visiting { visitClose = min(visitClose, scene.cam.pos.z - c.pos.z) }
        if k % 300 == 0 {
            scene.render()
            if scene.charCount < cols * rows / 10 { fail("\(name): a frame with only \(scene.charCount) characters at \(k / 30) s") }
            for f in scene.cat.feet where !finite(f) { fail("\(name): a foot stopped being a number") }
        }
    }
    if prefs.visits != .never && minutes >= 4 && !seen.contains("visit") { fail("\(name): the cat never came to look") }
    if prefs.visits == .never && seen.contains("visit") { fail("\(name): the cat came to look although it should never") }
    if visitClose < .infinity && visitClose > 1.6 { fail("\(name): the closest visit was \(visitClose) away") }
    return seen
}

let began = Date()
var all = Set<String>()
for (i, coat) in (Coat.allCases.map(\.rawValue) + ["random"]).enumerated() {
    var p = Preferences()
    p.coat = coat
    p.visits = .often
    all.formUnion(run("coat \(coat)", prefs: p, seed: UInt64(11 + i), minutes: 4))
}
for size in [Preferences.catSizes.lowerBound, 0, Preferences.catSizes.upperBound] {
    var p = Preferences()
    p.catSize = size
    p.visits = .often
    run("size \(size)", prefs: p, seed: 5, minutes: 4)
}
for energy: Float in [0, 1] {
    var p = Preferences()
    p.energy = energy
    all.formUnion(run("energy \(energy)", prefs: p, seed: 9, minutes: 5))
}
var quiet = Preferences()
quiet.visits = .never
quiet.rug = false
run("no visits, no rug", prefs: quiet, seed: 21, minutes: 5)
// a narrow window and a tiny one
run("narrow", prefs: Preferences(), seed: 3, minutes: 2, cols: 60, rows: 70)
run("small", prefs: Preferences(), seed: 4, minutes: 1, cols: 40, rows: 14)

let wanted: Set<String> = ["watch", "stalk", "pounce", "bat", "chase", "wrestle", "groom", "visit"]
let missing = wanted.subtracting(all)
if !missing.isEmpty { fail("never seen: \(missing.sorted().joined(separator: ", "))") }

// the options survive the property list
var p = Preferences()
p.coat = "calico"; p.catSize = 0.4; p.yarn = .purple; p.energy = 0.9; p.visits = .rarely; p.rug = false
p.charSize = 0.5; p.fps = 60; p.hud = true
if Preferences(dictionary: p.dictionary) != p { fail("the options do not come back as they were saved") }
if Preferences(dictionary: ["coat": "zebra", "fps": 45, "catSize": 9.0]) != {
    var q = Preferences(); q.catSize = Preferences.catSizes.upperBound; return q }() {
    fail("options out of range are not mended")
}

print(String(format: "acts seen: %@", all.sorted().joined(separator: " ")))
print(String(format: "%@ in %.1f s", failures == 0 ? "all checks passed" : "\(failures) failed", Date().timeIntervalSince(began)))
exit(failures == 0 ? 0 : 1)
