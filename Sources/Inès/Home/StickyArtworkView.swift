//
//  StickyArtworkView.swift
//  Inès
//
//  The sticky player's artwork, drawn by `StickyPlayerShader.metal`: the
//  cover across the card's top, mirrored on down the card under a
//  progressive blur that settles into the cover's floor colour.
//
//  It shows the still cover, and the animated one over it once the album has
//  one: frames come as IOSurfaces from the wallpaper's decoder (the same one
//  the lock screen and the bare desktop cover draw), copied into a mipmapped
//  texture on the GPU. Every change of picture — song to song, still to
//  animated and back — is a crossfade inside the shader, and the floor
//  colour glides to the new cover's at the same pace. A display link runs
//  only while something moves.
//

import AppKit
import Metal
import MetalKit
import QuartzCore
import SwiftUI

struct StickyArtwork: NSViewRepresentable {
    let player: WallpaperPlayer
    /// The still cover.
    var still: NSImage?
    /// The animated cover to play over it; nil lets go of the decoder.
    var video: URL?
    /// The cover's floor colour, sRGB.
    var tint: SIMD3<Float>
    var cornerRadius: CGFloat
    /// The pointer is over the card.
    var isLifted: Bool

    func makeNSView(context: Context) -> StickyArtworkView {
        let view = StickyArtworkView()
        view.player = player
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: StickyArtworkView, context: Context) {
        if view.player !== player {
            // Switching decoders (the tall cut's, or the cover's).
            view.setVideo(nil)
            view.player = player
        }
        view.cornerRadius = cornerRadius
        view.setTint(tint)
        view.setLifted(isLifted)
        view.setStill(still)
        view.setVideo(video)
    }

    static func dismantleNSView(_ view: StickyArtworkView, coordinator: ()) {
        view.setVideo(nil)
        view.stopDisplayLink()
    }
}

// MARK: - GPU

private enum StickyGPU {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()
    static let loader = device.map(MTKTextureLoader.init(device:))

    static let pipeline: MTLRenderPipelineState? = {
        guard let device, let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "stickyVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "stickyFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Inès: sticky player shader failed: \(error)")
            return nil
        }
    }()

    /// The largest the still is uploaded at: the card is at most ~700 px
    /// wide, and the blur reads coarser mips anyway.
    static let stillPixels = 1024
}

// MARK: - Animation

/// One value easing from where it is to a target, on the media clock.
private struct Glide {
    private var from: Float
    private var to: Float
    private var begin: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0

    init(_ value: Float) {
        from = value
        to = value
    }

    var target: Float { to }

    func value(at time: CFTimeInterval) -> Float {
        guard duration > 0 else { return to }
        let x = Float(min(max((time - begin) / duration, 0), 1))
        let eased = x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        return from + (to - from) * eased
    }

    func isMoving(at time: CFTimeInterval) -> Bool {
        duration > 0 && time < begin + duration
    }

    mutating func animate(to target: Float, at time: CFTimeInterval, duration: CFTimeInterval) {
        from = value(at: time)
        to = target
        begin = time
        self.duration = duration
    }

    mutating func set(_ value: Float) {
        from = value
        to = value
        duration = 0
    }
}

// MARK: - View

final class StickyArtworkView: NSView, VideoFrameSurface {
    fileprivate weak var player: WallpaperPlayer?
    fileprivate var cornerRadius: CGFloat = 0 {
        didSet { if cornerRadius != oldValue { setNeedsDraw() } }
    }

    /// Must match `StickyUniforms` in StickyPlayerShader.metal.
    private struct Uniforms {
        var viewSize: SIMD2<Float>
        var coverSide: Float
        var cornerRadius: Float
        var blurRadius: Float
        var blurFrom: Float
        var blurTo: Float
        var tintFrom: Float
        var tintAmount: Float
        var mixAmount: Float
        var opacity: Float
        var lift: Float
        var coverHeightCurrent: Float
        var coverHeightPrevious: Float
        var pad2: Float = 0, pad3: Float = 0
        var tint: SIMD4<Float>
        var cropCurrent: SIMD4<Float>
        var cropPrevious: SIMD4<Float>
    }

    /// The look, as fractions of the card's width (measured off Canapé's
    /// player, where the foot is mostly the blurred art itself).
    private enum Look {
        /// The blur starts a little above a square cover's bottom edge…
        static let blurFrom: Float = 0.8
        /// …and is full by the scrub bar.
        static let blurTo: Float = 1.15
        static let blurRadius: Float = 0.11
        /// A little of the floor colour rises under the song, for the type.
        static let tintFrom: Float = 0.95
        static let tintAmount: Float = 0.3
    }

    private enum Timing {
        static let crossfade: CFTimeInterval = 0.6
        static let tint: CFTimeInterval = 0.7
        static let lift: CFTimeInterval = 0.25
    }

    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    // Pictures.
    private var current: MTLTexture?
    private var previous: MTLTexture?
    private var stillTexture: MTLTexture?
    private var stillImage: ObjectIdentifier?
    /// Bumped per still, so a slow upload never lands over a newer one.
    private var stillGeneration = 0
    private var videoTexture: MTLTexture?
    private var video: URL?
    private var hasVideoFrame = false

    // Animation.
    private var crossfade = Glide(1)
    private var tint = (r: Glide(0.2), g: Glide(0.2), b: Glide(0.2))
    private var hasTint = false
    private var lift = Glide(0)

    private var displayLink: CADisplayLink?
    private var needsDraw = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = StickyGPU.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.maximumDrawableCount = 3
        return layer
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
        if window == nil {
            stopDisplayLink()
        } else if displayLink == nil {
            let link = displayLink(target: StickyLinkProxy(self), selector: #selector(StickyLinkProxy.tick(_:)))
            link.add(to: .main, forMode: .common)
            link.isPaused = true
            displayLink = link
            setNeedsDraw()
        }
    }

    fileprivate func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func updateDrawableSize() {
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metalLayer.contentsScale = scale
        guard size.width > 0, size.height > 0, metalLayer.drawableSize != size else { return }
        metalLayer.drawableSize = size
        setNeedsDraw()
    }

    // MARK: Inputs

    fileprivate func setTint(_ value: SIMD3<Float>) {
        guard !hasTint || value.x != tint.r.target || value.y != tint.g.target || value.z != tint.b.target else { return }
        let now = CACurrentMediaTime()
        if hasTint {
            tint.r.animate(to: value.x, at: now, duration: Timing.tint)
            tint.g.animate(to: value.y, at: now, duration: Timing.tint)
            tint.b.animate(to: value.z, at: now, duration: Timing.tint)
        } else {
            hasTint = true
            tint.r.set(value.x)
            tint.g.set(value.y)
            tint.b.set(value.z)
        }
        setNeedsDraw()
    }

    fileprivate func setLifted(_ lifted: Bool) {
        let target: Float = lifted ? 1 : 0
        guard lift.target != target else { return }
        lift.animate(to: target, at: CACurrentMediaTime(), duration: Timing.lift)
        setNeedsDraw()
    }

    /// A new still is scaled down off the main thread, then uploaded with
    /// its mip chain; it shows unless an animated cover is up.
    fileprivate func setStill(_ image: NSImage?) {
        let id = image.map(ObjectIdentifier.init)
        guard id != stillImage else { return }
        stillImage = id
        stillGeneration += 1
        let generation = stillGeneration
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }

        Task { @MainActor [weak self] in
            let limit = StickyGPU.stillPixels
            let small = await Task.detached(priority: .userInitiated) { StickyArtworkView.downscale(cg, limit: limit) }.value
            guard self?.stillGeneration == generation, let small, let loader = StickyGPU.loader,
                  let texture = try? await loader.newTexture(cgImage: small, options: [
                      .generateMipmaps: true,
                      .allocateMipmaps: true,
                      .SRGB: false,
                      .textureUsage: MTLTextureUsage.shaderRead.rawValue,
                      .textureStorageMode: MTLStorageMode.private.rawValue,
                  ])
            else { return }
            guard let self, self.stillGeneration == generation else { return }
            self.stillTexture = texture
            if !self.hasVideoFrame { self.setContents(texture, crossfade: self.current != nil) }
        }
    }

    fileprivate func setVideo(_ url: URL?) {
        guard url != video else { return }
        if video != nil { player?.detach(self) }
        video = url
        let hadFrame = hasVideoFrame
        hasVideoFrame = false
        if url != nil {
            player?.attach(self)
        } else if hadFrame, let stillTexture {
            // No animated cover any more: back to the still.
            setContents(stillTexture, crossfade: true)
        }
    }

    nonisolated private static func downscale(_ image: CGImage, limit: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > limit else { return image }
        let factor = CGFloat(limit) / CGFloat(longest)
        let width = max(1, Int(CGFloat(image.width) * factor)), height = max(1, Int(CGFloat(image.height) * factor))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    // MARK: Video frames

    func show(_ buffer: CVReadOnlyPixelBuffer) {
        guard let video, player?.url == video,
              let device = StickyGPU.device, let queue = StickyGPU.queue,
              let surface = buffer.withUnsafeBuffer({ CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() })
        else { return }
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        let sourceDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        sourceDescriptor.usage = .shaderRead
        sourceDescriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let source = device.makeTexture(descriptor: sourceDescriptor, iosurface: surface, plane: 0) else { return }

        let first = !hasVideoFrame
        // A fresh target when the size changes, or when the last video's
        // frame is (or is about to be) crossfaded away from.
        if videoTexture == nil || videoTexture?.width != width || videoTexture?.height != height
            || (previous != nil && previous === videoTexture)
            || (first && current === videoTexture) {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true
            )
            descriptor.usage = .shaderRead
            descriptor.storageMode = .private
            videoTexture = device.makeTexture(descriptor: descriptor)
        }
        guard let target = videoTexture,
              let commands = queue.makeCommandBuffer(),
              let blit = commands.makeBlitCommandEncoder()
        else { return }
        blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.generateMipmaps(for: target)
        blit.endEncoding()
        commands.addCompletedHandler { _ in withExtendedLifetime(source) {} }
        commands.commit()

        hasVideoFrame = true
        setContents(target, crossfade: first && current != nil)
    }

    private func setContents(_ texture: MTLTexture, crossfade fade: Bool) {
        let now = CACurrentMediaTime()
        if texture !== current {
            if fade, let current {
                previous = current
                crossfade.set(0)
                crossfade.animate(to: 1, at: now, duration: Timing.crossfade)
            } else {
                previous = nil
                crossfade.set(1)
            }
        }
        current = texture
        setNeedsDraw()
    }

    // MARK: Drawing

    private func setNeedsDraw() {
        needsDraw = true
        displayLink?.isPaused = false
    }

    fileprivate func tick() {
        let now = CACurrentMediaTime()
        let moving = [crossfade, tint.r, tint.g, tint.b, lift].contains { $0.isMoving(at: now) }
        guard moving || needsDraw else {
            displayLink?.isPaused = true
            return
        }
        needsDraw = false
        draw(at: now)
        if !moving, crossfade.value(at: now) >= 1 { previous = nil }
    }

    private func draw(at now: CFTimeInterval) {
        guard let pipeline = StickyGPU.pipeline, let queue = StickyGPU.queue,
              bounds.width > 0, bounds.height > 0,
              let drawable = metalLayer.nextDrawable(),
              let commands = queue.makeCommandBuffer()
        else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        if let current {
            var uniforms = makeUniforms(at: now, current: current)
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(current, index: 0)
            encoder.setFragmentTexture(previous ?? current, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private func makeUniforms(at now: CFTimeInterval, current: MTLTexture) -> Uniforms {
        let s = Float(scale)
        let width = Float(bounds.width) * s, height = Float(bounds.height) * s
        let side = width
        let currentLaid = Self.laid(current)
        let previousLaid = Self.laid(previous ?? current)
        return Uniforms(
            viewSize: SIMD2(width, height),
            coverSide: side,
            cornerRadius: Float(cornerRadius) * s,
            blurRadius: side * Look.blurRadius,
            blurFrom: side * Look.blurFrom,
            blurTo: side * Look.blurTo,
            tintFrom: side * Look.tintFrom,
            tintAmount: Look.tintAmount,
            mixAmount: previous == nil ? 1 : crossfade.value(at: now),
            opacity: 1,
            lift: lift.value(at: now),
            coverHeightCurrent: side * currentLaid.aspect,
            coverHeightPrevious: side * previousLaid.aspect,
            tint: SIMD4(tint.r.value(at: now), tint.g.value(at: now), tint.b.value(at: now), 1),
            cropCurrent: currentLaid.crop,
            cropPrevious: previousLaid.crop
        )
    }

    /// The tallest a picture is laid across the card: Apple's tall cut.
    private static let tallestAspect: Float = 4.0 / 3.0

    /// How a texture is laid across the card's width from the top: its
    /// height over width (square to 3:4), and the part of it shown, in uv.
    /// Wide pictures lose their sides; taller than 3:4, top and bottom.
    private static func laid(_ texture: MTLTexture) -> (aspect: Float, crop: SIMD4<Float>) {
        let w = Float(texture.width), h = Float(texture.height)
        guard w > 0, h > 0 else { return (1, SIMD4(0, 0, 1, 1)) }
        let aspect = h / w
        if aspect < 1 {
            return (1, SIMD4((1 - aspect) / 2, 0, aspect, 1))
        }
        if aspect > tallestAspect {
            let size = tallestAspect / aspect
            return (tallestAspect, SIMD4(0, (1 - size) / 2, 1, size))
        }
        return (aspect, SIMD4(0, 0, 1, 1))
    }
}

/// The display link's target (it retains it; this holds the view weakly).
private final class StickyLinkProxy: NSObject {
    weak var view: StickyArtworkView?

    init(_ view: StickyArtworkView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        view?.tick()
    }
}
