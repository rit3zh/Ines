//
//  LockWallpaper.swift
//  Inès
//
//  Why this exists: the lock overlay lives in its own WindowServer space above
//  the lock screen (see SkyLight.swift). Glass refracts what its backdrop can
//  sample, and a backdrop can't reach into the lock screen's space, so with
//  the user's own wallpaper behind it the glass has nothing to bend.
//
//  For a still wallpaper, the overlay redraws the exact piece of it around the
//  card, under the card. It lines up pixel for pixel with what the lock screen
//  draws (so it's invisible on its own) and gives the glass real content to
//  refract.
//
//  Moving wallpapers (aerials, time-of-day dynamics) can't be matched: any copy
//  would be a different frame than the one on screen, which is exactly what
//  made the glass look wrong. For those there's no copy at all, and the glass
//  stays honestly clear over the real thing. (In artwork mode the overlay
//  draws everything itself, so the glass always refracts that.)
//

import AppKit
import CoreImage
import ImageIO

/// Pure image work, run off the main thread (see `slice`).
nonisolated enum LockWallpaper {
    /// Identifies a slice, so it's only re-rendered when something changed.
    struct Key: Equatable {
        var url: URL
        var modified: Date?
        var screenSize: CGSize
        /// The screen's pixels per point: the slice is decoded at that size.
        var scale: CGFloat
        /// The area wanted, in screen points from the top-left corner.
        var region: CGRect
        /// The feathered rounded rect around the card that's kept of it (the
        /// rest is transparent), in the same coordinates.
        var halo: CGRect
        var haloRadius: CGFloat

        /// Close enough that the slice made for `other` serves this one too:
        /// same picture and screen, and a halo within a few points (it's
        /// feathered over 15, so nobody can tell).
        func isServed(by other: Key?) -> Bool {
            guard let other, url == other.url, modified == other.modified,
                  screenSize == other.screenSize, scale == other.scale else { return false }
            return other.haloIsClose(to: halo)
        }

        func haloIsClose(to other: CGRect) -> Bool {
            let tolerance: CGFloat = 3
            return abs(halo.minX - other.minX) <= tolerance && abs(halo.maxX - other.maxX) <= tolerance
                && abs(halo.minY - other.minY) <= tolerance && abs(halo.maxY - other.maxY) <= tolerance
        }
    }

    /// nil when the screen's wallpaper isn't a plain still image.
    static func key(for screen: NSScreen, region: CGRect, halo: CGRect, haloRadius: CGFloat) -> Key? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen), isStillPicture(url) else { return nil }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return Key(
            url: url, modified: modified, screenSize: screen.frame.size, scale: screen.backingScaleFactor,
            region: region, halo: halo, haloRadius: haloRadius
        )
    }

    /// A piece of the wallpaper and where it goes, in screen points from the
    /// top-left corner. The crop is snapped to whole image pixels, so `frame`
    /// can sit a fraction of a point off the region asked for; drawing at
    /// exactly `frame` keeps every pixel on its real twin.
    ///
    /// Already decoded, at the screen's pixel size, with the halo's feathered
    /// edge in its alpha: drawing it costs nothing more than any picture, so
    /// it never holds up an animation (a lazily decoded crop of a 6K
    /// wallpaper decoded on the main thread the first time it was drawn,
    /// mid-transition, and a blurred mask was re-blurred every frame).
    struct Slice: @unchecked Sendable {
        var image: NSImage
        var frame: CGRect
    }

    /// How soft the halo's edge is, in points.
    private static let feather: CGFloat = 15

    /// The part of the desktop picture under `key.region`, laid out the way the
    /// lock screen draws it: scaled to fill the whole screen, centred.
    static func slice(for key: Key) async -> Slice? {
        await Task.detached(priority: .userInitiated) { () -> Slice? in
            guard let source = CGImageSourceCreateWithURL(key.url as CFURL, nil),
                  // Several images: a dynamic wallpaper that changes over the day.
                  CGImageSourceGetCount(source) == 1,
                  let full = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }

            let screen = key.screenSize
            let imageSize = CGSize(width: full.width, height: full.height)
            // Aspect-fill: points per image pixel, and where the scaled image sits.
            let scale = max(screen.width / imageSize.width, screen.height / imageSize.height)
            let shown = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let inset = CGPoint(x: (screen.width - shown.width) / 2, y: (screen.height - shown.height) / 2)

            // One pixel of slack on every side, snapped to whole pixels.
            let crop = CGRect(
                x: (key.region.minX - inset.x) / scale,
                y: (key.region.minY - inset.y) / scale,
                width: key.region.width / scale,
                height: key.region.height / scale
            )
            .insetBy(dx: -1, dy: -1)
            .integral
            .intersection(CGRect(origin: .zero, size: imageSize))
            guard !crop.isEmpty, let piece = full.cropping(to: crop) else { return nil }

            // Where those pixels land, back in screen points.
            let frame = CGRect(
                x: crop.minX * scale + inset.x,
                y: crop.minY * scale + inset.y,
                width: crop.width * scale,
                height: crop.height * scale
            )
            guard let image = render(piece, frame: frame, key: key) else { return nil }
            return Slice(image: NSImage(cgImage: image, size: frame.size), frame: frame)
        }.value
    }

    /// Draws `piece` (shown at `frame`) into a bitmap at the screen's pixel
    /// size, through the feathered halo. The picture is drawn by Core
    /// Graphics in its own colour space, untouched; only the mask goes
    /// through Core Image, for its blur.
    private static func render(_ piece: CGImage, frame: CGRect, key: Key) -> CGImage? {
        let s = key.scale
        let width = Int((frame.width * s).rounded()), height = Int((frame.height * s).rounded())
        guard width > 0, height > 0 else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let space = piece.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space.model == .rgb ? space : CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        // The halo, in the bitmap's pixels (bottom-left origin).
        let halo = CGRect(
            x: (key.halo.minX - frame.minX) * s,
            y: (frame.maxY - key.halo.maxY) * s,
            width: key.halo.width * s,
            height: key.halo.height * s
        )
        if let mask = haloMask(halo, radius: key.haloRadius * s, feather: feather * s, in: bounds) {
            context.clip(to: bounds, mask: mask)
        }
        context.interpolationQuality = .high
        context.draw(piece, in: bounds)
        return context.makeImage()
    }

    /// White inside the rounded rect, black outside, blurred between.
    private static func haloMask(_ rect: CGRect, radius: CGFloat, feather: CGFloat, in bounds: CGRect) -> CGImage? {
        let shape = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: rect),
            "inputRadius": min(radius, rect.width / 2, rect.height / 2),
            "inputColor": CIColor.white,
        ])?.outputImage
        guard let shape else { return nil }
        let mask = shape
            .composited(over: CIImage(color: .black))
            .cropped(to: bounds)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: feather)
            .cropped(to: bounds)
        let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
        return context.createCGImage(
            mask, from: bounds, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()
        )
    }

    // MARK: - Still or moving

    /// Aerials hand out a poster still as their "desktop image" while the
    /// screen plays the video. The wallpaper store says which provider really
    /// draws the desktop; failing that, go by the file.
    private static func isStillPicture(_ url: URL) -> Bool {
        let providers = desktopProviders()
        if !providers.isEmpty {
            return providers.allSatisfy { $0 == "com.apple.wallpaper.choice.image" }
        }
        let path = url.resolvingSymlinksInPath().path.lowercased()
        return !path.contains("aerial") && !path.contains("idleassetsd")
    }

    /// Every `Provider` under a `Desktop` entry of the wallpaper store.
    private static func desktopProviders() -> [String] {
        let store = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/com.apple.wallpaper/Store/Index.plist")
        guard let data = try? Data(contentsOf: store),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        else { return [] }
        var found: [String] = []
        func walk(_ node: Any, inDesktop: Bool) {
            if let dict = node as? [String: Any] {
                for (key, value) in dict {
                    if key == "Provider", inDesktop, let provider = value as? String {
                        found.append(provider)
                    }
                    walk(value, inDesktop: inDesktop || key == "Desktop")
                }
            } else if let array = node as? [Any] {
                for item in array { walk(item, inDesktop: inDesktop) }
            }
        }
        walk(plist, inDesktop: false)
        return found
    }
}
