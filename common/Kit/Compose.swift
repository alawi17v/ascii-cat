// Adapted from ascii-reef (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
/// How a frame is put together from what the scene gives, the same for every
/// front-end: the Metal shader on macOS does this per pixel, the others per cell
/// or per pixel as they can.
///
///     background = water(u, v) + backdrop + glow × Compose.glow
///     pixel      = mix(background, glyph colour, glyph coverage)
enum Compose {
    /// how strongly the glow around bright things shows
    static let glow: Float = 0.34

    /// The water behind everything at a point of the picture, `u` and `v` from 0
    /// to 1 across and down: a gradient from the top to the deep, a little lighter
    /// where the light comes in.
    @inline(__always)
    static func water(top: V3, deep: V3, u: Float, v: Float) -> V3 {
        let t = min(max(v / 0.9, 0), 1), k = t * t * (3 - 2 * t)
        let dx = u - 0.5, dy = v - 0.42
        return (top + (deep - top) * k) * (1 - 0.55 * (dx * dx + dy * dy))
    }

    /// The background of one cell, colours 0...1: `back` and `halo` are the
    /// scene's backdrop and glow for it, 0...255 a channel.
    @inline(__always)
    static func background(water w: V3, back: (UInt8, UInt8, UInt8), halo: (UInt8, UInt8, UInt8)) -> V3 {
        let k: Float = 1 / 255, g = glow / 255
        return V3(w.x + Float(back.0) * k + Float(halo.0) * g,
                  w.y + Float(back.1) * k + Float(halo.1) * g,
                  w.z + Float(back.2) * k + Float(halo.2) * g)
    }
}
