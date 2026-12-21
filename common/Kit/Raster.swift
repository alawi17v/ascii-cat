// Adapted from ascii-reef (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
/// A frame drawn on the processor, pixel by pixel, the way the Metal shader draws it:
/// for front-ends that have a picture to fill and no shader of their own.
///
/// The glyphs come from atlases a front-end draws with its platform's fonts: 95
/// cells side by side, one per character from " " to "~", coverage 0...255, one
/// for the grid's cells and one of the default size for the status line.
final class Raster {
    struct Atlas {
        let cellW: Int
        let cellH: Int
        /// (96 × cellW) × cellH coverage values, row by row
        let coverage: [UInt8]
    }

    let width: Int
    let height: Int
    let layout: Layout
    /// 0xAARRGGBB, opaque, row by row: what Cairo calls ARGB32 and most toolkits take as is
    private(set) var pixels: [UInt32]
    private let atlas: Atlas
    private let hudAtlas: Atlas
    /// where each column and row of pixels samples the scene's smooth layers: the two cells either side and how far between
    private let sampleX: [(Int, Int, Float)]
    private let sampleY: [(Int, Int, Float)]

    init(width: Int, height: Int, layout: Layout, atlas: Atlas, hudAtlas: Atlas) {
        self.width = width
        self.height = height
        self.layout = layout
        self.atlas = atlas
        self.hudAtlas = hudAtlas
        pixels = [UInt32](repeating: 0xFF00_0000, count: width * height)
        func samples(_ n: Int, origin: Int, cell: Int, cells: Int) -> [(Int, Int, Float)] {
            (0..<n).map { p in
                // as a linear sampler with clamp to edge: texel centres at i + 0.5
                let t = (Float(p) + 0.5 - Float(origin)) / Float(cell) - 0.5
                let i = Int(t.rounded(.down))
                return (min(max(i, 0), cells - 1), min(max(i + 1, 0), cells - 1), t - Float(i))
            }
        }
        sampleX = samples(width, origin: layout.originX, cell: layout.cellW, cells: layout.cols)
        sampleY = samples(height, origin: layout.originY, cell: layout.cellH, cells: layout.rows)
    }

    func draw(_ scene: CatScene) {
        guard scene.cols == layout.cols, scene.rows == layout.rows else { return }
        let cols = layout.cols, rows = layout.rows, cw = layout.cellW, ch = layout.cellH
        let (top, deep) = scene.ambient
        let glow = Compose.glow
        var hud = [UInt8]()
        if let line = scene.hudLine {
            let room = max((width - layout.hudX) / max(layout.base, 1) - 1, 0)
            hud = line.utf8.prefix(room).map { $0 > 32 && $0 < 127 ? $0 - 32 : 0 }
        }
        let hudInk = scene.hudLine == nil ? V3.zero : CatScene.hudTint
        let atlasRow = atlas.cellW * 96, hudRow = hudAtlas.cellW * 96
        scene.cells.withUnsafeBufferPointer { cells in
        scene.glow.withUnsafeBufferPointer { halo in
        scene.backdrop.withUnsafeBufferPointer { back in
        atlas.coverage.withUnsafeBufferPointer { glyphs in
        hudAtlas.coverage.withUnsafeBufferPointer { hudGlyphs in
        pixels.withUnsafeMutableBufferPointer { out in
            for y in 0..<height {
                let v = (Float(y) + 0.5) / Float(height)
                let (r0, r1, fy) = sampleY[y]
                let py = y - layout.originY
                let ci_y = py >= 0 ? py / ch : -1
                let ly = py - ci_y * ch
                let hy = y - layout.hudY
                let onHud = !hud.isEmpty && hy >= 0 && hy < hudAtlas.cellH
                for x in 0..<width {
                    let u = (Float(x) + 0.5) / Float(width)
                    var col = Compose.water(top: top, deep: deep, u: u, v: v)
                    let (c0, c1, fx) = sampleX[x]
                    // the backdrop and the glow, sampled smoothly between cells as the shader does
                    let a = (r0 * cols + c0) * 4, b = (r0 * cols + c1) * 4, c = (r1 * cols + c0) * 4, d = (r1 * cols + c1) * 4
                    @inline(__always) func smooth(_ t: UnsafeBufferPointer<UInt8>, _ k: Int) -> Float {
                        let top = Float(t[a + k]) + (Float(t[b + k]) - Float(t[a + k])) * fx
                        let bottom = Float(t[c + k]) + (Float(t[d + k]) - Float(t[c + k])) * fx
                        return (top + (bottom - top) * fy) / 255
                    }
                    col.x += smooth(back, 0) + smooth(halo, 0) * glow
                    col.y += smooth(back, 1) + smooth(halo, 1) * glow
                    col.z += smooth(back, 2) + smooth(halo, 2) * glow

                    let px = x - layout.originX
                    if px >= 0 && ci_y >= 0 && ci_y < rows {
                        let ci_x = px / cw
                        if ci_x < cols {
                            let j = (ci_y * cols + ci_x) * 4
                            let gi = Int(cells[j + 3])
                            if gi > 0 && gi < 95 {
                                let lx = px - ci_x * cw
                                let k = Float(glyphs[ly * atlasRow + gi * cw + lx]) / 255
                                if k > 0 {
                                    col += (V3(Float(cells[j]), Float(cells[j + 1]), Float(cells[j + 2])) / 255 - col) * k
                                }
                            }
                        }
                    }
                    if onHud {
                        let hx = x - layout.hudX
                        if hx >= 0 {
                            let n = hx / hudAtlas.cellW
                            if n < hud.count && hud[n] > 0 {
                                let k = Float(hudGlyphs[hy * hudRow + Int(hud[n]) * hudAtlas.cellW + hx - n * hudAtlas.cellW]) / 255
                                col += (hudInk - col) * k
                            }
                        }
                    }
                    @inline(__always) func byte(_ f: Float) -> UInt32 { UInt32(min(max(f, 0), 1) * 255 + 0.5) }
                    out[y * width + x] = 0xFF00_0000 | byte(col.x) << 16 | byte(col.y) << 8 | byte(col.z)
                }
            }
        }}}}}}
    }
}
