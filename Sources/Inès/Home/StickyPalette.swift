//
//  StickyPalette.swift
//  Inès
//
//  The sticky player's colours, all taken from the cover's bottom edge (the
//  part that runs on down the card): the floor the blur settles into, and
//  the inks drawn over it — near-white for the song and the transport, a
//  paler wash of the cover's own hue for the artist, the times, the level
//  bars and the side buttons. A warm cover gets cream and peach, a sea-blue
//  one gets mist; nothing ever reads as a flat grey sticker on top.
//
//  Read off the wallpaper's 8×8 backdrop (`WallpaperController.backdrop`),
//  so it costs nothing.
//

import AppKit
import SwiftUI

struct StickyPalette: Equatable {
    /// What the blurred foot of the card settles into, sRGB.
    var floor: SIMD3<Float>
    /// The song's title and the transport.
    var primary: Color
    /// The artist, the times, the side buttons, the level bars.
    var secondary: Color
    var bars: NSColor

    static let neutral = StickyPalette(hue: 0, saturation: 0, brightness: 0.25)

    private static var cache: (id: ObjectIdentifier, palette: StickyPalette)?

    /// The palette for a cover's backdrop (one entry cached: it's asked on
    /// every redraw).
    static func of(_ backdrop: NSImage?) -> StickyPalette {
        guard let backdrop else { return .neutral }
        let id = ObjectIdentifier(backdrop)
        if let cache, cache.id == id { return cache.palette }
        let palette = make(from: backdrop) ?? .neutral
        cache = (id, palette)
        return palette
    }

    private static func make(from backdrop: NSImage) -> StickyPalette? {
        guard let cg = backdrop.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 8
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        // The bottom three rows (row 0 is the top in memory).
        var r = 0.0, g = 0.0, b = 0.0
        for row in (side - 3)..<side {
            for column in 0..<side {
                let o = (row * side + column) * 4
                r += Double(bytes[o]); g += Double(bytes[o + 1]); b += Double(bytes[o + 2])
            }
        }
        let n = Double(3 * side) * 255
        let color = NSColor(srgbRed: r / n, green: g / n, blue: b / n, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return StickyPalette(hue: hue, saturation: saturation, brightness: brightness)
    }

    private init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        // The floor: the edge's own colour, a little richer, never so light
        // that near-white type stops reading on it, never quite black.
        let floorColor = NSColor(
            hue: hue,
            saturation: min(saturation * 1.3, 0.72),
            brightness: min(max(brightness * 0.82, 0.1), 0.52),
            alpha: 1
        ).usingColorSpace(.sRGB) ?? .darkGray
        floor = SIMD3(Float(floorColor.redComponent), Float(floorColor.greenComponent), Float(floorColor.blueComponent))

        // Grey covers get plain whites, coloured ones a wash of their hue.
        let tinted = saturation > 0.08
        primary = Color(hue: hue, saturation: tinted ? min(saturation * 0.12, 0.07) : 0, brightness: 1)
        secondary = Color(hue: hue, saturation: tinted ? min(saturation * 0.38, 0.24) : 0, brightness: 0.97)
        bars = NSColor(hue: hue, saturation: tinted ? min(saturation * 0.45, 0.3) : 0, brightness: 1, alpha: 0.9)
    }
}
