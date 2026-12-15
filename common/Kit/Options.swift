import Foundation

/// How often the cat comes to look at you.
enum Visits: String, CaseIterable {
    case never, rarely, sometimes, often

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// seconds between visits, about
    var seconds: Float? {
        switch self {
        case .never: return nil
        case .rarely: return 360
        case .sometimes: return 180
        case .often: return 60
        }
    }
}

enum YarnColor: String, CaseIterable {
    case red, blue, green, yellow, purple, random

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    static let palette: [YarnColor: V3] = [
        .red: rgb(200, 56, 50), .blue: rgb(70, 120, 214), .green: rgb(78, 168, 92),
        .yellow: rgb(226, 190, 60), .purple: rgb(150, 92, 196),
    ]
}

/// Every option, with its default. The Mac keeps them in a property list; `dictionary` and `init(dictionary:)`
/// are its form there.
struct Preferences: Equatable {
    /// a coat by name, or "random": one picked each time the saver starts
    var coat = "orangeTabby"
    /// -0.5 ... +1.0: smaller or larger than a house cat
    var catSize: Float = 0
    var yarn = YarnColor.red
    /// 0 lazy ... 1 playful
    var energy: Float = 0.5
    var visits = Visits.sometimes
    var rug = true
    var charSize: Float = 1
    var fps = 30
    var hud = false

    static let charSizes: ClosedRange<Float> = 0.05...2
    static let catSizes: ClosedRange<Float> = -0.5...1

    /// Rounds to three places so the saved file reads cleanly (0.05, not 0.0500000007).
    static func tidy(_ v: Float) -> Double { (Double(v) * 1000).rounded() / 1000 }
    static let rates = [30, 60]

    init() {}

    init(dictionary d: [String: Any]) {
        if let v = d["coat"] as? String, v == "random" || Coat(rawValue: v) != nil { coat = v }
        if let v = d["catSize"] as? Double { catSize = min(max(Float(v), Preferences.catSizes.lowerBound), Preferences.catSizes.upperBound) }
        if let v = d["yarn"] as? String, let c = YarnColor(rawValue: v) { yarn = c }
        if let v = d["energy"] as? Double { energy = min(max(Float(v), 0), 1) }
        if let v = d["visits"] as? String, let c = Visits(rawValue: v) { visits = c }
        if let v = d["rug"] as? Bool { rug = v }
        if let v = d["charSize"] as? Double { charSize = min(max(Float(v), Preferences.charSizes.lowerBound), Preferences.charSizes.upperBound) }
        if let v = d["fps"] as? Int, Preferences.rates.contains(v) { fps = v }
        if let v = d["hud"] as? Bool { hud = v }
    }

    var dictionary: [String: Any] {
        ["coat": coat, "catSize": Preferences.tidy(catSize), "yarn": yarn.rawValue, "energy": Preferences.tidy(energy),
         "visits": visits.rawValue, "rug": rug, "charSize": Preferences.tidy(charSize), "fps": fps, "hud": hud]
    }

    /// What a scene takes from the options as it runs. A random coat or yarn colour is decided by the scene,
    /// once, from its seed.
    func apply(to scene: CatScene) {
        scene.cat.coat = Coat(rawValue: coat) ?? scene.randomCoat
        scene.cat.size = 1 + catSize
        scene.yarn.color = YarnColor.palette[yarn] ?? scene.randomYarn
        scene.brain.playful = energy
        scene.brain.visitEvery = visits.seconds
        scene.room.showRug = rug
    }
}
