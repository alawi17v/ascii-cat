// Adapted from ascii-reef (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
/// How a picture of a given size is cut into cells, the same on every platform.
///
/// The default character size gives at least ~110 columns and ~60 rows of cells
/// twice as tall as wide. `density` is how many cells there are along a line for
/// every one there would be at the default size: things the scene measures in
/// cells scale by it, so a finer grid shows the same scene in more detail.
struct Layout {
    /// the width of a cell at the default character size, pixels
    let base: Int
    let cellW: Int
    let cellH: Int
    let cols: Int
    let rows: Int
    /// the top-left corner of the grid, pixels: what is left over is split on both sides
    let originX: Int
    let originY: Int
    let density: Float
    /// the top-left corner of the status line, pixels; it keeps the default character size
    let hudX: Int
    let hudY: Int

    var cellAspect: Float { Float(cellH) / Float(cellW) }

    /// A screen or window of `width` × `height` pixels, `scale` pixels to a point.
    /// `charSize` scales the characters: 1 is the default, 0.5 makes them half as
    /// wide and tall, for twice the columns and rows.
    init?(width: Int, height: Int, scale: Double = 1, charSize: Double = 1) {
        guard width >= 16, height >= 16 else { return nil }
        let s = max(scale, 1)
        let w = Double(width), h = Double(height)
        let base = max(Int((min(w / s / 110, h / s / 60 / 2) * s).rounded()), 4)
        // below 2 by 4 pixels there is no character left to draw
        let cw = max(Int((Double(base) * charSize).rounded()), 2), ch = cw * 2
        self.base = base
        cellW = cw
        cellH = ch
        cols = Int((w / Double(cw)).rounded(.up))
        rows = Int((h / Double(ch)).rounded(.up))
        originX = Int(((w - Double(cols * cw)) / 2).rounded())
        originY = Int(((h - Double(rows * ch)) / 2).rounded())
        // exactly 1 at the default size, so the default picture is as before
        density = Float(base) / Float(cw)
        // where the scene puts the line on a grid of the default size
        let across = (w / Double(base)).rounded(.up), down = (h / Double(base * 2)).rounded(.up)
        hudX = Int(((w - across * Double(base)) / 2).rounded()) + CatScene.hudAt.col * base
        hudY = Int(((h - down * Double(base * 2)) / 2).rounded()) + CatScene.hudAt.row * base * 2
    }

    /// The density of a grid whose cells are fixed, as a terminal's are:
    /// `cellAspect` is a cell's height over its width.
    static func density(cols: Int, rows: Int, cellAspect: Float) -> Float {
        min(Float(cols) / 110, Float(rows) * cellAspect / 120)
    }

    /// Where the status line starts on a grid of the given density, in cells.
    static func hudCell(density: Float) -> (row: Int, col: Int) {
        (Int((Float(CatScene.hudAt.row) * density).rounded()), Int((Float(CatScene.hudAt.col) * density).rounded()))
    }
}
