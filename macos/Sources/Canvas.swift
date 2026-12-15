// Adapted from ascii-reef (https://github.com/a0s/ascii-reef), MIT License, Copyright (c) 2026 a0s.
import AppKit
import CoreVideo
import IOSurface
import Metal

/// A view that shows frames of a scene.
///
/// The frame is drawn with Metal into an IOSurface and handed to a plain
/// layer. A CAMetalLayer would be simpler, but it stays blank on some
/// displays: macOS 26 can give the saver a window that belongs to no
/// screen (seen with a DisplayLink monitor above the main one), and
/// nothing a Metal layer presents in such a window ever shows, while
/// ordinary layer contents do.
final class SurfaceCanvas: NSView {
    let renderer: CatRenderer
    private let device: MTLDevice
    private var surfaces: [IOSurface] = []
    private var targets: [MTLTexture] = []
    private var front = 0
    /// frames shown a second, over the last half second; 0 until that is known
    private(set) var fps: Float = 0
    private var shown = 0
    private var since: CFTimeInterval = 0

    init?(size: NSSize) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let renderer = CatRenderer(device: device, pixelFormat: .bgra8Unorm) else { return nil }
        self.device = device
        self.renderer = renderer
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.isOpaque = true
    }

    required init?(coder: NSCoder) { nil }

    /// Fits the grid of the renderer to the view: true when the grid has
    /// changed, nil while there is nothing to draw into.
    func layout(charSize: Float = 1) -> Bool? {
        let pixels = convertToBacking(bounds).size
        let w = Int(pixels.width.rounded()), h = Int(pixels.height.rounded())
        guard w >= 16, h >= 16 else { return nil }
        if targets.count != 2 || targets[0].width != w || targets[0].height != h {
            guard makeTargets(width: w, height: h) else { return nil }
        }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        return renderer.layout(pixels: CGSize(width: w, height: h), scale: scale, charSize: CGFloat(charSize))
    }

    /// Two surfaces the size of the view in pixels: one on screen, one to
    /// draw the next frame into.
    private func makeTargets(width w: Int, height h: Int) -> Bool {
        surfaces = []
        targets = []
        // Metal wants each row of a texture over an IOSurface to start on an
        // aligned address; a window can be any width, so pad the rows
        let align = max(device.minimumLinearTextureAlignment(for: .bgra8Unorm), 64)
        let row = (w * 4 + align - 1) / align * align
        for _ in 0..<2 {
            guard let surface = IOSurface(properties: [
                .width: w, .height: h, .bytesPerElement: 4, .bytesPerRow: row,
                .pixelFormat: kCVPixelFormatType_32BGRA,
            ]) else { return false }
            let ref = unsafeBitCast(surface, to: IOSurfaceRef.self)
            // the colours are chosen for sRGB, on whatever display
            if let space = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() {
                IOSurfaceSetValue(ref, kIOSurfaceColorSpace, space)
            }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: d, iosurface: ref, plane: 0) else { return false }
            surfaces.append(surface)
            targets.append(texture)
        }
        return true
    }

    /// A frame on its way to the screen: the surface it is drawn into.
    struct Frame {
        fileprivate let surface: IOSurface
        fileprivate let target: MTLTexture
    }

    /// The surface that is not on screen, for the next frame.
    func next() -> Frame? {
        guard targets.count == 2 else { return nil }
        return Frame(surface: surfaces[1 - front], target: targets[1 - front])
    }

    /// Draws the scene into it and waits for the GPU. This may be done off the main thread, as long as
    /// the canvas is not laid out meanwhile.
    func draw(_ scene: CatScene, into frame: Frame) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = frame.target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let cmd = renderer.draw(scene: scene, pass: pass, present: nil) else { return false }
        cmd.waitUntilCompleted()
        return true
    }

    /// Puts a drawn frame on screen, unless its surface is no longer of this canvas. False then.
    func present(_ frame: Frame) -> Bool {
        guard let at = surfaces.firstIndex(where: { $0 === frame.surface }) else { return false }
        front = at
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = frame.surface
        CATransaction.commit()
        shown += 1
        let now = CACurrentMediaTime()
        if since == 0 || now - since > 3 {
            since = now
            shown = 0
        } else if now - since >= 0.5 {
            fps = Float(shown) / Float(now - since)
            since = now
            shown = 0
        }
        return true
    }

    /// Draws into the surface that is not on screen, then swaps.
    func show(_ scene: CatScene) -> Bool {
        guard let frame = next(), draw(scene, into: frame) else { return false }
        return present(frame)
    }

    func clear() {
        surfaces = []
        targets = []
        layer?.contents = nil
        fps = 0
        since = 0
    }
}
