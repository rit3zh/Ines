//
//  ArtworkCanvas.swift
//  Inès
//
//  The animated cover as the lock screen's wallpaper, drawn in the lock overlay's SkyLight window by one
//  Metal shader (`ArtworkShader.metal`): the cover at full height in the
//  middle, mirrored copies filling the sides, and a progressive blur over the
//  lot, in a single pass. No extra layers and no filters: the mirrors are the
//  same texture sampled with mirrored-repeat addressing, the blur reads its
//  mip chain.
//
//  Revealing is a blur fade: the whole composition comes in out of a soft
//  blur as it fades up; concealing fades it back out into the blur. It only
//  comes up once the video has a frame (the cover screen, `LockCoverScreen`,
//  shows until then), and a change of video while it's up is a crossfade
//  inside the shader. All of it is driven
//  by a display link that only runs while something is moving.
//
//  Video frames arrive as IOSurfaces from `WallpaperPlayer`; each one is
//  copied into a mipmapped texture on the GPU (no CPU copy). The window's
//  glass samples these very pixels.
//

import AppKit
import Metal
import QuartzCore
import SwiftUI

struct ArtworkCanvas: NSViewRepresentable {
    let player: WallpaperPlayer
    /// The local video the player should be on; frames from anything else are ignored.
    var video: URL?
    /// Frames are only taken while true.
    var isLive: Bool
    var isRevealed: Bool
    /// Called once the video fully covers the screen after a reveal.
    var onCoveredScreen: (() -> Void)? = nil

    func makeNSView(context: Context) -> ArtworkCanvasView {
        let view = ArtworkCanvasView()
        view.player = player
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ArtworkCanvasView, context: Context) {
        view.onCoveredScreen = onCoveredScreen
        view.setVideo(isLive ? video : nil)
        view.setRevealed(isRevealed && isLive && video != nil, animated: isLive)
    }

    static func dismantleNSView(_ view: ArtworkCanvasView, coordinator: ()) {
        view.setVideo(nil)
        view.stopDisplayLink()
    }
}

// MARK: - GPU

/// Shared by every display's canvas.
private enum GPU {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()

    static let pipeline: MTLRenderPipelineState? = {
        guard let device, let library = device.makeDefaultLibrary() else {
            NSLog("Inès: no Metal library, the lock screen artwork is disabled")
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "artworkVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "artworkFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Inès: artwork shader failed: \(error)")
            return nil
        }
    }()
}

// MARK: - Animation

/// One animated value, on the media clock.
private struct Tween {
    enum Curve {
        case easeOutCubic, easeInOutCubic

        func callAsFunction(_ x: Float) -> Float {
            switch self {
            case .easeOutCubic: return 1 - pow(1 - x, 3)
            case .easeInOutCubic: return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
            }
        }
    }

    private var from: Float
    private var to: Float
    private var begin: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    private var curve: Curve = .easeInOutCubic

    init(_ value: Float) {
        from = value
        to = value
    }

    func value(at time: CFTimeInterval) -> Float {
        guard duration > 0 else { return to }
        let x = Float(min(max((time - begin) / duration, 0), 1))
        return from + (to - from) * curve(x)
    }

    func isMoving(at time: CFTimeInterval) -> Bool {
        duration > 0 && time < begin + duration
    }

    /// Heads for `target` from wherever it is now, so interruptions are smooth.
    mutating func animate(to target: Float, at time: CFTimeInterval, delay: CFTimeInterval = 0,
                          duration: CFTimeInterval, curve: Curve) {
        from = value(at: time)
        to = target
        begin = time + delay
        self.duration = duration
        self.curve = curve
    }

    mutating func set(_ value: Float) {
        from = value
        to = value
        duration = 0
    }
}

// MARK: - View

final class ArtworkCanvasView: NSView, VideoFrameSurface {
    fileprivate weak var player: WallpaperPlayer?
    fileprivate var onCoveredScreen: (() -> Void)?
    /// `onCoveredScreen` has been called for the current reveal.
    private var reportedCovered = false

    /// Must match `ArtworkUniforms` in ArtworkShader.metal.
    private struct Uniforms {
        var viewSize: SIMD2<Float>
        var cover: SIMD4<Float>
        var visible: SIMD4<Float>
        var cornerRadius: Float
        var feather: Float
        var blurRadius: Float
        var opacity: Float
        var mixAmount: Float
        var blurStart: Float
        var blurRamp: Float
        var topBottom: Float
        var veil: Float
    }

    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    // Pictures.
    private var current: MTLTexture?
    private var previous: MTLTexture?
    private var contentSize: CGSize = .zero
    private var videoTexture: MTLTexture?
    private var video: URL?
    private var hasVideoFrame = false

    // Animation.
    /// Extra blur over everything, 0…1 of `Timing.veilRadius`.
    private var veil = Tween(1)
    private var opacity = Tween(0)
    private var crossfade = Tween(1)

    private var isRevealed = false
    /// Asked to reveal before there was anything to show.
    private var revealIsPending = false

    private var displayLink: CADisplayLink?
    private var needsDraw = false

    private enum Timing {
        static let revealFade: CFTimeInterval = 0.6
        static let revealUnblur: CFTimeInterval = 0.8
        /// Within `WallpaperController.fade`, before the video is let go.
        static let conceal: CFTimeInterval = 0.45
        /// The blur it fades in from and out into, in points.
        static let veilRadius: Float = 36
    }

    // MARK: Setup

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
        layer.device = GPU.device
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
            let link = displayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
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

    // MARK: Content

    fileprivate func setVideo(_ url: URL?) {
        guard url != video else { return }
        if video != nil { player?.detach(self) }
        video = url
        hasVideoFrame = false
        if url != nil { player?.attach(self) }
    }

    func show(_ buffer: CVReadOnlyPixelBuffer) {
        guard let video, player?.url == video,
              let device = GPU.device, let queue = GPU.queue,
              let surface = buffer.withUnsafeBuffer({ CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() })
        else { return }
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        let sourceDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        sourceDescriptor.usage = .shaderRead
        sourceDescriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let source = device.makeTexture(descriptor: sourceDescriptor, iosurface: surface, plane: 0) else { return }

        // A new video's first frame dissolves in over whatever is still
        // showing of the last one; then frames replace each other outright.
        let first = !hasVideoFrame
        let showing = opacity.value(at: CACurrentMediaTime()) > 0
        let crossfades = first && showing && current != nil

        // A fresh target if the size changed, or if the last video's frame is
        // on screen and about to be (or still being) crossfaded away from:
        // copying over it would cut straight to the new video.
        if videoTexture == nil || videoTexture?.width != width || videoTexture?.height != height
            || (previous != nil && previous === videoTexture)
            || (crossfades && current === videoTexture) {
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
        // Holds the decoder's surface until the copy has run.
        commands.addCompletedHandler { _ in withExtendedLifetime(source) {} }
        commands.commit()

        hasVideoFrame = true
        setContents(target, size: CGSize(width: width, height: height), crossfade: crossfades)
        if first { revealIfPending() }
    }

    private func setContents(_ texture: MTLTexture, size: CGSize, crossfade fade: Bool) {
        let now = CACurrentMediaTime()
        if texture !== current {
            if fade, let current {
                previous = current
                crossfade.set(0)
                crossfade.animate(to: 1, at: now, duration: WallpaperController.fade, curve: .easeInOutCubic)
            } else {
                previous = nil
                crossfade.set(1)
            }
        }
        current = texture
        contentSize = size
        setNeedsDraw()
    }

    // MARK: Reveal

    fileprivate func setRevealed(_ revealed: Bool, animated: Bool) {
        if revealed {
            guard !isRevealed else { return }
            // Only once the video has a frame to show.
            guard hasVideoFrame, current != nil, bounds.width > 0 else {
                revealIsPending = true
                return
            }
            revealIsPending = false
            isRevealed = true
            reveal(animated: animated)
        } else {
            revealIsPending = false
            guard isRevealed else { return }
            isRevealed = false
            conceal(animated: animated)
        }
    }

    private func revealIfPending() {
        guard revealIsPending else { return }
        setRevealed(true, animated: true)
    }

    private func reveal(animated: Bool) {
        let now = CACurrentMediaTime()
        guard animated else {
            veil.set(0)
            opacity.set(1)
            setNeedsDraw()
            return
        }
        // Fades up while it comes into focus.
        opacity.animate(to: 1, at: now, duration: Timing.revealFade, curve: .easeOutCubic)
        veil.animate(to: 0, at: now, duration: Timing.revealUnblur, curve: .easeOutCubic)
        setNeedsDraw()
    }

    private func conceal(animated: Bool) {
        let now = CACurrentMediaTime()
        guard animated else {
            veil.set(1)
            opacity.set(0)
            // Right away: the window may be ordered out before the next tick,
            // and must not come back showing the old picture.
            draw(at: now)
            return
        }
        // Blurs out as it fades away.
        veil.animate(to: 1, at: now, duration: Timing.conceal, curve: .easeInOutCubic)
        opacity.animate(to: 0, at: now, duration: Timing.conceal, curve: .easeInOutCubic)
        setNeedsDraw()
    }

    // MARK: Drawing

    private func setNeedsDraw() {
        needsDraw = true
        displayLink?.isPaused = false
    }

    fileprivate func tick() {
        let now = CACurrentMediaTime()
        let moving = [veil, opacity, crossfade].contains { $0.isMoving(at: now) }
        reportCoverage(at: now)
        guard moving || needsDraw else {
            displayLink?.isPaused = true
            return
        }
        needsDraw = false
        draw(at: now)
        if !moving, crossfade.value(at: now) >= 1 { previous = nil }
    }

    /// Tells the cover screen beneath when it's fully hidden.
    private func reportCoverage(at now: CFTimeInterval) {
        let covers = isRevealed && !opacity.isMoving(at: now) && opacity.value(at: now) >= 1
        guard covers != reportedCovered else { return }
        reportedCovered = covers
        if covers { onCoveredScreen?() }
    }

    private func draw(at now: CFTimeInterval) {
        guard let pipeline = GPU.pipeline, let queue = GPU.queue,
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

        let opacityNow = opacity.value(at: now)
        if let current, opacityNow > 0 {
            var uniforms = makeUniforms(at: now, opacity: opacityNow)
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

    /// Where everything is at `now`, in drawable pixels from the top-left.
    private func makeUniforms(at now: CFTimeInterval, opacity opacityNow: Float) -> Uniforms {
        let s = scale
        let view = CGSize(width: bounds.width * s, height: bounds.height * s)
        let content = contentSize == .zero ? CGSize(width: 1, height: 1) : contentSize
        let full = WallpaperFraming.center(content: content, in: bounds.size)
        let cover = CGRect(x: full.minX * s, y: full.minY * s, width: full.width * s, height: full.height * s)

        return Uniforms(
            viewSize: SIMD2(Float(view.width), Float(view.height)),
            cover: SIMD4(Float(cover.minX), Float(cover.minY), Float(cover.width), Float(cover.height)),
            // The whole screen: the mirrors always reach its edges.
            visible: SIMD4(0, 0, Float(view.width), Float(view.height)),
            cornerRadius: 0,
            feather: 0,
            blurRadius: EdgeBlur.radius * Float(s),
            opacity: opacityNow,
            mixAmount: previous == nil ? 1 : crossfade.value(at: now),
            blurStart: EdgeBlur.start,
            blurRamp: EdgeBlur.ramp,
            topBottom: EdgeBlur.topBottom,
            veil: Timing.veilRadius * Float(s) * veil.value(at: now)
        )
    }
}

/// The display link's target (it retains it; this holds the view weakly).
private final class DisplayLinkProxy: NSObject {
    weak var view: ArtworkCanvasView?

    init(_ view: ArtworkCanvasView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        view?.tick()
    }
}
