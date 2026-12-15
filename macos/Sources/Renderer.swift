// Adapted from ascii-reef (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
import AppKit
import CoreText
import Metal

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float ox, oy;      // top-left corner of the grid, pixels
    float cw, ch;      // cell size, pixels
    float gw, gh;      // grid size, cells
    float rw, rh;      // target size, pixels
    float time;
    float glow;
    float pad0, pad1;
    float topR, topG, topB, pad2;
    float deepR, deepG, deepB, pad3;
    float hx, hy;      // top-left corner of the status line, pixels
    float hcw, hch;    // its cell size, pixels
    float hn;          // its length, characters
    float hudR, hudG, hudB;
};

struct VOut { float4 pos [[position]]; };

vertex VOut cat_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

fragment float4 cat_fragment(VOut in [[stage_in]],
                              constant Uniforms &u [[buffer(0)]],
                              texture2d<float> cells [[texture(0)]],
                              texture2d<float> atlas [[texture(1)]],
                              texture2d<float> glow [[texture(2)]],
                              texture2d<float> backdrop [[texture(3)]],
                              texture2d<float> hud [[texture(4)]],
                              texture2d<float> hudAtlas [[texture(5)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float2 frag = in.pos.xy;
    float2 uv = frag / float2(u.rw, u.rh);

    // deep water: a little lighter where the light comes in
    float3 col = mix(float3(u.topR, u.topG, u.topB), float3(u.deepR, u.deepG, u.deepB), smoothstep(0.0, 0.9, uv.y));
    float2 v = uv - float2(0.5, 0.42);
    col *= 1.0 - 0.55 * dot(v, v);

    float2 px = frag - float2(u.ox, u.oy);
    float2 cf = px / float2(u.cw, u.ch);
    float2 guv = cf / float2(u.gw, u.gh);
    col += backdrop.sample(lin, guv).rgb;
    float3 halo = glow.sample(lin, guv).rgb;
    col += halo * u.glow;

    int2 ci = int2(floor(cf));
    if (ci.x >= 0 && ci.y >= 0 && ci.x < int(u.gw) && ci.y < int(u.gh)) {
        float4 c = cells.read(uint2(ci));
        int gi = int(c.a * 255.0 + 0.5);
        if (gi > 0) {
            int2 lp = int2(floor(px)) - ci * int2(int(u.cw), int(u.ch));
            float a = atlas.read(uint2(gi * int(u.cw) + lp.x, lp.y)).r;
            col = mix(col, c.rgb, a);
        }
    }

    // the status line, when the grid is not of the default size: its characters stay as they were
    float2 hp = frag - float2(u.hx, u.hy);
    if (u.hn > 0.0 && hp.x >= 0.0 && hp.y >= 0.0 && hp.y < u.hch && hp.x < u.hn * u.hcw) {
        int k = int(hp.x / u.hcw);
        int gi = int(hud.read(uint2(k, 0)).r * 255.0 + 0.5);
        if (gi > 0) {
            int2 lp = int2(floor(hp)) - int2(k * int(u.hcw), 0);
            float a = hudAtlas.read(uint2(gi * int(u.hcw) + lp.x, lp.y)).r;
            col = mix(col, float3(u.hudR, u.hudG, u.hudB), a);
        }
    }
    return float4(col, 1.0);
}
"""

/// Draws the character grid of a scene with Metal: one full-screen pass that
/// looks every pixel up in a glyph atlas.
final class CatRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private var atlas: MTLTexture?
    private var cellTex: MTLTexture?
    private var glowTex: MTLTexture?
    private var backTex: MTLTexture?
    /// the status line, a glyph index per character, and the characters of the default size to draw it with
    private var hudTex: MTLTexture?
    private var hudAtlas: MTLTexture?
    private var hudX: Float = 0
    private var hudY: Float = 0
    private static let hudRoom = 128

    private(set) var cellW = 0
    private(set) var cellH = 0
    /// the width of a cell at the default character size, pixels
    private(set) var baseW = 0
    private(set) var cols = 0
    private(set) var rows = 0
    private(set) var targetSize = CGSize.zero
    /// How many cells there are along a line for every one there would be at
    /// the default character size: 1 at the default, 2 with characters half
    /// as wide, 0.5 with characters twice as wide. Things the scene measures in cells scale by this.
    private(set) var density: Float = 1
    private var originX: Float = 0
    private var originY: Float = 0

    var cellAspect: Float { cellW > 0 ? Float(cellH) / Float(cellW) : 2 }

    init?(device: MTLDevice, pixelFormat: MTLPixelFormat) {
        self.device = device
        guard let q = device.makeCommandQueue() else { return nil }
        queue = q
        do {
            let lib = try device.makeLibrary(source: shaderSource, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "cat_vertex")
            d.fragmentFunction = lib.makeFunction(name: "cat_fragment")
            d.colorAttachments[0].pixelFormat = pixelFormat
            pipeline = try device.makeRenderPipelineState(descriptor: d)
        } catch {
            NSLog("AsciiCat: shader setup failed: \(error)")
            return nil
        }
    }

    /// Choose a cell size for a target of the given size in pixels and build
    /// the atlas for it. `charSize` scales the characters: 1 is the default,
    /// 0.5 makes them half as wide and tall, for twice the columns and rows.
    /// Returns false if nothing changed.
    @discardableResult
    func layout(pixels: CGSize, scale: CGFloat, charSize: CGFloat = 1) -> Bool {
        guard let g = Layout(width: Int(pixels.width), height: Int(pixels.height), scale: Double(scale), charSize: Double(charSize))
        else { return false }
        if pixels == targetSize && g.cellW == cellW && atlas != nil { return false }
        targetSize = pixels
        if g.base != baseW || hudAtlas == nil { hudAtlas = makeAtlas(cw: g.base, ch: g.base * 2) }
        baseW = g.base
        hudX = Float(g.hudX)
        hudY = Float(g.hudY)
        if hudTex == nil {
            let hd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: CatRenderer.hudRoom, height: 1, mipmapped: false)
            hd.usage = .shaderRead
            hudTex = device.makeTexture(descriptor: hd)
        }
        density = g.density
        let changed = g.cellW != cellW || atlas == nil
        cellW = g.cellW
        cellH = g.cellH
        cols = g.cols
        rows = g.rows
        originX = Float(g.originX)
        originY = Float(g.originY)
        if changed { atlas = makeAtlas(cw: cellW, ch: cellH) }

        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: cols, height: rows, mipmapped: false)
        cd.usage = .shaderRead
        cellTex = device.makeTexture(descriptor: cd)
        glowTex = device.makeTexture(descriptor: cd)
        backTex = device.makeTexture(descriptor: cd)
        return true
    }

    private func makeAtlas(cw: Int, ch: Int) -> MTLTexture? {
        guard let glyphs = CatRenderer.glyphs(cw: cw, ch: ch) else { return nil }
        let w = cw * 96
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: ch, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, ch), mipmapLevel: 0, withBytes: glyphs.coverage, bytesPerRow: w)
        return tex
    }

    /// The characters from " " to "~" side by side, one cell each, in the system's monospaced font.
    static func glyphs(cw: Int, ch: Int) -> Raster.Atlas? {
        let n = 96
        let w = cw * n, h = ch
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(false)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)

        // size the font so that one advance is exactly one cell
        let probe = NSFont.monospacedSystemFont(ofSize: 100, weight: .medium) as CTFont
        var zero: [UniChar] = [48]
        var pg: [CGGlyph] = [0]
        CTFontGetGlyphsForCharacters(probe, &zero, &pg, 1)
        var adv = CGSize.zero
        CTFontGetAdvancesForGlyphs(probe, .horizontal, &pg, &adv, 1)
        let ratio = adv.width > 1 ? adv.width / 100 : 0.6
        let size = CGFloat(cw) / ratio
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .medium) as CTFont
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let baseline = ((CGFloat(ch) - (ascent + descent)) / 2 + descent).rounded()

        for i in 1..<95 {
            var uc: [UniChar] = [UniChar(32 + i)]
            var g: [CGGlyph] = [0]
            guard CTFontGetGlyphsForCharacters(font, &uc, &g, 1) else { continue }
            var at = [CGPoint(x: CGFloat(i * cw), y: baseline)]
            ctx.saveGState()
            ctx.clip(to: CGRect(x: i * cw, y: 0, width: cw, height: ch))
            CTFontDrawGlyphs(font, &g, &at, 1, ctx)
            ctx.restoreGState()
        }

        guard let data = ctx.data else { return nil }
        return Raster.Atlas(cellW: cw, cellH: ch, coverage: Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h)))
    }

    /// Encode one frame of `scene` into `pass`; the scene must have been
    /// built for this renderer's grid.
    func draw(scene: CatScene, pass: MTLRenderPassDescriptor, present drawable: MTLDrawable?) -> MTLCommandBuffer? {
        guard let atlas = atlas, let cellTex = cellTex, let glowTex = glowTex, let backTex = backTex,
              let hudTex = hudTex, let hudAtlas = hudAtlas,
              scene.cols == cols, scene.rows == rows,
              let cmd = queue.makeCommandBuffer()
        else { return nil }

        let region = MTLRegionMake2D(0, 0, cols, rows)
        scene.cells.withUnsafeBytes {
            cellTex.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: cols * 4)
        }
        scene.glow.withUnsafeBytes {
            glowTex.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: cols * 4)
        }
        scene.backdrop.withUnsafeBytes {
            backTex.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: cols * 4)
        }
        let water = scene.ambient
        var hudN = 0
        if let line = scene.hudLine {
            var glyphs = [UInt8](repeating: 0, count: CatRenderer.hudRoom)
            let room = min(glyphs.count, (Int(targetSize.width) - Int(hudX)) / baseW - 1)
            for b in line.utf8 where hudN < room {
                glyphs[hudN] = b > 32 && b < 127 ? b - 32 : 0
                hudN += 1
            }
            hudTex.replace(region: MTLRegionMake2D(0, 0, glyphs.count, 1), mipmapLevel: 0, withBytes: glyphs, bytesPerRow: glyphs.count)
        }
        let tint = CatScene.hudTint

        var u: [Float] = [
            originX, originY, Float(cellW), Float(cellH),
            Float(cols), Float(rows), Float(targetSize.width), Float(targetSize.height),
            scene.time, Compose.glow, 0, 0,
            water.top.x, water.top.y, water.top.z, 0,
            water.deep.x, water.deep.y, water.deep.z, 0,
            hudX, hudY, Float(baseW), Float(baseW * 2),
            Float(hudN), tint.x, tint.y, tint.z,
        ]
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<Float>.stride * u.count, index: 0)
        enc.setFragmentTexture(cellTex, index: 0)
        enc.setFragmentTexture(atlas, index: 1)
        enc.setFragmentTexture(glowTex, index: 2)
        enc.setFragmentTexture(backTex, index: 3)
        enc.setFragmentTexture(hudTex, index: 4)
        enc.setFragmentTexture(hudAtlas, index: 5)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        if let drawable = drawable { cmd.present(drawable) }
        cmd.commit()
        return cmd
    }
}
