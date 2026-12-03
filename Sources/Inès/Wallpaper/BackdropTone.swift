//
//  BackdropTone.swift
//  Inès
//
//  How light the artwork is behind what's drawn over it on the lock screen:
//  the clock at the top, and the card and the password prompt's label at
//  the bottom. Over a light artwork (a white cover, a pencil drawing on
//  paper) white type disappears, so those switch to dark ink, with a fade.
//
//  An animated cover is measured off its live frames (`ToneProbe`, a few
//  times a second, a sparse grid of pixels: next to nothing). A still cover
//  is measured off the cover screen's gradient, which is what's behind them
//  then. Each region switches with hysteresis and a minimum hold, so a video
//  hovering around the threshold doesn't make the type flicker.
//

import AppKit
import CoreVideo
import SwiftUI

/// Where the type sits, as fractions of the screen (top-left origin).
enum ToneRegion: CaseIterable {
    /// The clock and the date.
    case top
    /// The compact card and the password prompt's label under it.
    case bottom

    /// The region in a screen of `size`, in points from the top-left.
    func rect(in size: CGSize) -> CGRect {
        let w = size.width, h = size.height
        switch self {
        case .top:
            // Date ≈10% down, digits ≈18% down and ≈30% of the height wide.
            let half = h * 0.17
            return CGRect(x: w / 2 - half, y: h * 0.06, width: half * 2, height: h * 0.19)
        case .bottom:
            // The compact card (360pt wide, its top ≈71% down) to the label
            // 61pt above the bottom edge.
            let half: CGFloat = 190
            return CGRect(x: w / 2 - half, y: h * 0.7, width: half * 2, height: h * 0.27)
        }
    }
}

/// One region's light/dark decision, with hysteresis.
struct ToneLatch {
    private(set) var isLight = false
    private var hasValue = false
    private var changedAt: TimeInterval = 0

    /// Lighter than this turns the ink dark; darker than `darkBelow` turns it
    /// back. A fresh picture decides at `fresh`.
    private static let lightAbove = 0.6
    private static let darkBelow = 0.46
    private static let fresh = 0.55
    /// A switch stays at least this long before switching back.
    private static let hold: TimeInterval = 1.5

    /// Takes a luminance (0…1); returns whether the decision changed.
    @discardableResult
    mutating func update(_ luminance: Double, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let light: Bool
        if !hasValue {
            light = luminance > Self.fresh
        } else if now - changedAt < Self.hold {
            return false
        } else {
            light = isLight ? luminance > Self.darkBelow : luminance > Self.lightAbove
        }
        hasValue = true
        guard light != isLight else { return false }
        isLight = light
        changedAt = now
        return true
    }

    /// A new picture: the next value decides from scratch.
    mutating func reset() {
        hasValue = false
    }
}

enum BackdropLuminance {
    /// Perceived lightness of an sRGB colour, 0…1.
    static func luma(r: Double, g: Double, b: Double) -> Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Average lightness of each region of the cover screen's gradient: the
    /// tiny `backdrop` blown up to fill the screen (see `LockCoverScreen`),
    /// with its darkening at the top and the bottom.
    static func coverScreen(_ backdrop: NSImage, screen: CGSize) -> [ToneRegion: Double]? {
        guard let cg = backdrop.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pixels = RGBAPixels(cg) else { return nil }
        let image = CGSize(width: pixels.width, height: pixels.height)
        // Scaled to fill and centred.
        let scale = max(screen.width / image.width, screen.height / image.height)
        let shown = CGSize(width: image.width * scale, height: image.height * scale)
        let origin = CGPoint(x: (screen.width - shown.width) / 2, y: (screen.height - shown.height) / 2)
        var result: [ToneRegion: Double] = [:]
        for region in ToneRegion.allCases {
            let rect = region.rect(in: screen)
            let average = pixels.average(
                x: ((rect.minX - origin.x) / scale, (rect.maxX - origin.x) / scale),
                y: ((rect.minY - origin.y) / scale, (rect.maxY - origin.y) / scale)
            )
            // The gradient's top and bottom are kept a touch dark.
            result[region] = average * (region == .top ? 0.9 : 0.84)
        }
        return result
    }

    /// Average lightness of a part of a (small) image, the part given as
    /// fractions of it from the top-left: what the desktop's cover and sticky
    /// player measure their type against, off the cover's 8×8 backdrop.
    static func part(of image: NSImage, x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat>) -> Double? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pixels = RGBAPixels(cg) else { return nil }
        let w = CGFloat(pixels.width), h = CGFloat(pixels.height)
        return pixels.average(x: (x.lowerBound * w, x.upperBound * w), y: (y.lowerBound * h, y.upperBound * h))
    }
}

/// An 8-bit RGBA copy of a (small) image.
private struct RGBAPixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width * height <= 256 * 256 else { return nil }
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    /// Mean lightness over a range of pixel columns and rows (top-left
    /// origin), clamped to the image, sampled on a small grid.
    func average(x: (CGFloat, CGFloat), y: (CGFloat, CGFloat)) -> Double {
        let steps = 12
        var sum = 0.0
        for j in 0..<steps {
            for i in 0..<steps {
                let px = x.0 + (x.1 - x.0) * (CGFloat(i) + 0.5) / CGFloat(steps)
                let py = y.0 + (y.1 - y.0) * (CGFloat(j) + 0.5) / CGFloat(steps)
                let cx = min(max(Int(px), 0), width - 1)
                let cy = min(max(Int(py), 0), height - 1)
                let o = (cy * width + cx) * 4
                sum += BackdropLuminance.luma(
                    r: Double(bytes[o]) / 255, g: Double(bytes[o + 1]) / 255, b: Double(bytes[o + 2]) / 255
                )
            }
        }
        return sum / Double(steps * steps)
    }
}

// MARK: - Video

/// Watches the wallpaper player's frames and measures each region's
/// lightness where the lock screen shows it: the cover at full height in the
/// middle, mirrored copies either side (see `ArtworkCanvas`).
final class ToneProbe: VideoFrameSurface {
    /// The video being measured; frames from anything else are ignored.
    private let url: URL
    private weak var player: WallpaperPlayer?
    private let onSample: ([ToneRegion: Double]) -> Void
    private var lastSample: TimeInterval = -.infinity

    /// How often a frame is measured.
    private static let interval: TimeInterval = 0.4
    /// Samples per side of each region's grid.
    private static let grid = 16

    init(player: WallpaperPlayer, url: URL, onSample: @escaping ([ToneRegion: Double]) -> Void) {
        self.player = player
        self.url = url
        self.onSample = onSample
        player.attach(self)
    }

    func stop() {
        player?.detach(self)
    }

    func show(_ buffer: CVReadOnlyPixelBuffer) {
        guard player?.url == url else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSample >= Self.interval else { return }
        lastSample = now
        let screen = NSScreen.screens.first?.frame.size ?? CGSize(width: 1512, height: 982)
        let result = buffer.withUnsafeBuffer { Self.measure($0, screen: screen) }
        if let result { onSample(result) }
    }

    private static func measure(_ pixelBuffer: CVPixelBuffer, screen: CGSize) -> [ToneRegion: Double]? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0 else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        let cover = WallpaperFraming.center(content: CGSize(width: width, height: height), in: screen)
        var result: [ToneRegion: Double] = [:]
        for region in ToneRegion.allCases {
            let rect = region.rect(in: screen)
            var sum = 0.0
            for j in 0..<grid {
                for i in 0..<grid {
                    let sx = rect.minX + rect.width * (CGFloat(i) + 0.5) / CGFloat(grid)
                    let sy = rect.minY + rect.height * (CGFloat(j) + 0.5) / CGFloat(grid)
                    // Outside the cover the mirrors repeat it, reflected.
                    let u = mirrored((sx - cover.minX) / cover.width)
                    let v = min(max((sy - cover.minY) / cover.height, 0), 1)
                    let x = min(Int(u * CGFloat(width)), width - 1)
                    let y = min(Int(v * CGFloat(height)), height - 1)
                    let p = bytes + y * rowBytes + x * 4
                    sum += BackdropLuminance.luma(
                        r: Double(p[2]) / 255, g: Double(p[1]) / 255, b: Double(p[0]) / 255
                    )
                }
            }
            result[region] = sum / Double(grid * grid)
        }
        return result
    }

    /// Mirrored-repeat addressing, as the shader samples the sides.
    private static func mirrored(_ t: CGFloat) -> CGFloat {
        let period = t.truncatingRemainder(dividingBy: 2)
        let wrapped = period < 0 ? period + 2 : period
        return wrapped <= 1 ? wrapped : 2 - wrapped
    }
}

// MARK: - Ink

/// Turns white type and glyphs to dark ink as `darkness` goes 0 → 1,
/// interpolated frame by frame so the change is a smooth fade. Everything it
/// covers is drawn in white (at various opacities), so multiplying keeps each
/// piece's opacity and just changes its colour. An optional shadow lifts
/// white type off busy pictures and fades out as the ink darkens.
struct InkModifier: ViewModifier, Animatable {
    var darkness: Double
    var shadowOpacity: Double = 0
    var shadowRadius: CGFloat = 0
    var shadowY: CGFloat = 0

    /// Near-black, like the system's primary label in light mode.
    static let ink = 0.1
    static let animation = Animation.smooth(duration: 0.7)

    var animatableData: Double {
        get { darkness }
        set { darkness = newValue }
    }

    func body(content: Content) -> some View {
        content
            .colorMultiply(Color(white: 1 - darkness * (1 - Self.ink)))
            .shadow(color: .black.opacity(shadowOpacity * (1 - darkness)), radius: shadowRadius, y: shadowY)
    }

    /// The bars' colour (they're an AppKit view, outside SwiftUI's effects).
    static func barColor(darkness: Double) -> NSColor {
        NSColor(white: 1 - darkness * (1 - ink), alpha: 0.7)
    }
}
