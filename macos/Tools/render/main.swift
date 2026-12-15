// Renders frames of the scene off screen: a PNG to look at, or plain text.
// Adapted from ascii-reef's reef-render (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
//
//   cat-render [--size 1512x982] [--scale 2] [--times 5,12,30] [--seed 7] [--out frame.png] [--text]
//              [--no-hud] [--char-size 1] [--cpu] [--coat orangeTabby|...] [--cat-size 0] [--yarn red|...]
//              [--energy 0.5] [--visits never|rarely|sometimes|often] [--no-rug] [--visit-at 3] [--debug]
//   cat-render --size 1920x1080 --scale 1 --video 2,30,30 | ffmpeg -f rawvideo -pix_fmt bgra ...

import AppKit
import ImageIO
import Metal
import simd
import UniformTypeIdentifiers

var width = 1512, height = 982
var scale: CGFloat = 2
var times: [Float] = [8]
var seed: UInt64 = 7
var out = "frame.png"
var cpu = false
var asText = false
var hud = true
var charSize: CGFloat = 1
var debug = false
var prefs = Preferences()
var visitAt: Float?
var video: (start: Double, length: Double, fps: Double)?

var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let a = args.removeFirst()
    func value() -> String { args.isEmpty ? "" : args.removeFirst() }
    switch a {
    case "--size":
        let p = value().split(separator: "x").compactMap { Int($0) }
        if p.count == 2 { width = p[0]; height = p[1] }
    case "--scale": scale = CGFloat(Double(value()) ?? 2)
    case "--times": times = value().split(separator: ",").compactMap { Float($0) }
    case "--seed": seed = UInt64(value()) ?? 7
    case "--out": out = value()
    case "--cpu": cpu = true
    case "--text": asText = true
    case "--no-hud": hud = false
    case "--char-size": charSize = CGFloat(Double(value()) ?? 1)
    case "--debug": debug = true
    case "--coat": prefs.coat = value()
    case "--cat-size": prefs.catSize = Float(value()) ?? 0
    case "--yarn": prefs.yarn = YarnColor(rawValue: value()) ?? .red
    case "--energy": prefs.energy = Float(value()) ?? 0.5
    case "--visits": prefs.visits = Visits(rawValue: value()) ?? .sometimes
    case "--no-rug": prefs.rug = false
    case "--visit-at": visitAt = Float(value())
    case "--video":
        let p = value().split(separator: ",").compactMap { Double($0) }
        if p.count == 3 { video = (p[0], p[1], p[2]) }
    default:
        FileHandle.standardError.write("unknown option \(a)\n".data(using: .utf8)!)
        exit(2)
    }
}

guard let device = MTLCreateSystemDefaultDevice(),
      let renderer = CatRenderer(device: device, pixelFormat: .bgra8Unorm)
else {
    FileHandle.standardError.write("no Metal device\n".data(using: .utf8)!)
    exit(1)
}

let pw = Int(CGFloat(width) * scale), ph = Int(CGFloat(height) * scale)
renderer.layout(pixels: CGSize(width: pw, height: ph), scale: scale, charSize: charSize)
let scene = CatScene(cols: renderer.cols, rows: renderer.rows, cellAspect: renderer.cellAspect, seed: seed,
                     density: renderer.density)
scene.showHUD = hud
prefs.apply(to: scene)
FileHandle.standardError.write("grid \(renderer.cols)x\(renderer.rows), cell \(renderer.cellW)x\(renderer.cellH) px\n".data(using: .utf8)!)

let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pw, height: ph, mipmapped: false)
td.usage = [.renderTarget, .shaderRead]
td.storageMode = .shared
let target = device.makeTexture(descriptor: td)!
var now: Float = 0

func step(_ dt: Float) {
    if let v = visitAt, now < v, now + dt >= v { scene.brain.visitNow() }
    scene.advance(dt)
    now += dt
}

func draw() -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: pw * ph * 4)
    if cpu {
        guard let layout = Layout(width: pw, height: ph, scale: Double(scale), charSize: Double(charSize)),
              let atlas = CatRenderer.glyphs(cw: layout.cellW, ch: layout.cellH),
              let hudAtlas = CatRenderer.glyphs(cw: layout.base, ch: layout.base * 2) else { exit(1) }
        let raster = Raster(width: pw, height: ph, layout: layout, atlas: atlas, hudAtlas: hudAtlas)
        raster.draw(scene)
        raster.pixels.withUnsafeBytes { pixels = Array($0) }
    } else {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let cmd = renderer.draw(scene: scene, pass: pass, present: nil) else {
            FileHandle.standardError.write("draw failed\n".data(using: .utf8)!)
            exit(1)
        }
        cmd.waitUntilCompleted()
        target.getBytes(&pixels, bytesPerRow: pw * 4, from: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0)
    }
    return pixels
}

if let v = video {
    let dt = Float(1 / v.fps)
    while Double(now) < v.start { step(dt) }
    let handle = FileHandle.standardOutput
    for _ in 0..<Int((v.length * v.fps).rounded()) {
        step(dt)
        scene.render()
        handle.write(Data(draw()))
    }
    exit(0)
}

var spent: Double = 0
var frames = 0
for (index, t) in times.sorted().enumerated() {
    while now < t {
        step(1 / 30)
        let t0 = CFAbsoluteTimeGetCurrent()
        scene.render()
        spent += CFAbsoluteTimeGetCurrent() - t0
        frames += 1
        if debug && frames % 15 == 0 {
            let c = scene.cat
            FileHandle.standardError.write(String(format: "t=%5.1f %-8@ cat=(%.2f, %.2f) yaw=%4.0f° v=%.2f energy=%.2f ball=(%.2f, %.2f) v=%.2f strand=%d\n",
                now, scene.doing, c.pos.x, c.pos.z, c.yaw * 180 / .pi, c.speed, scene.brain.energy,
                scene.yarn.pos.x, scene.yarn.pos.z, scene.yarn.speed, scene.yarn.strand.count).data(using: .utf8)!)
        }
    }
    scene.render()
    if asText {
        print(scene.text())
        continue
    }
    var pixels = draw()
    let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
    let image = pixels.withUnsafeMutableBytes { raw -> CGImage? in
        CGContext(data: raw.baseAddress, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?.makeImage()
    }
    var path = out
    if times.count > 1 {
        let url = URL(fileURLWithPath: out)
        let stem = url.deletingPathExtension().path
        path = "\(stem)_\(index).\(url.pathExtension.isEmpty ? "png" : url.pathExtension)"
    }
    guard let image = image,
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { exit(1) }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    FileHandle.standardError.write("wrote \(path) (t=\(t), \(scene.doing))\n".data(using: .utf8)!)
}
if frames > 0 {
    FileHandle.standardError.write(String(format: "scene: %.2f ms per frame\n", spent / Double(frames) * 1000).data(using: .utf8)!)
}
