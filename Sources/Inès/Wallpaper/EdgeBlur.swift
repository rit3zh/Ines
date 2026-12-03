//
//  EdgeBlur.swift
//  Inès
//
//  How the cover fills the lock screen: the cover at full height in the
//  middle, mirrored copies of it filling the sides, and one progressive blur
//  over the whole composition, all drawn by one shader (`ArtworkShader.metal`,
//  driven by `ArtworkCanvasView`).
//
//  The blur's strength rises smoothly with distance from the middle: none
//  over most of the cover, a little at the seams (a reflection is continuous
//  there anyway), full at the screen's edges, and a touch along the top and
//  bottom.
//

import CoreGraphics

// MARK: - Framing

nonisolated enum WallpaperFraming {
    /// Where the cover itself sits in a canvas of `size`: full height and
    /// centred when it's narrower than the canvas (the sides get mirrored
    /// copies), otherwise scaled to fill and centred.
    static func center(content: CGSize, in size: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale: CGFloat
        if content.width / content.height < size.width / size.height {
            scale = size.height / content.height
        } else {
            scale = max(size.width / content.width, size.height / content.height)
        }
        let shown = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(
            x: (size.width - shown.width) / 2,
            y: (size.height - shown.height) / 2,
            width: shown.width,
            height: shown.height
        )
    }
}

// MARK: - Blur tuning

nonisolated enum EdgeBlur {
static let radius: Float = 40
static let start: Float = 1.0
static let ramp: Float = 1.6
static let topBottom: Float = 0
}
