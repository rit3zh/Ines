//
//  ArtworkPalette.swift
//  Inès
//

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

enum ArtworkPalette {
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    /// Average color of the artwork, lifted so it reads on dark glass.
    static func accent(from image: NSImage) -> Color? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)

        let filter = CIFilter.areaAverage()
        filter.inputImage = input
        filter.extent = input.extent
        guard let output = filter.outputImage else { return nil }

        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            output, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8, colorSpace: nil
        )

        let average = NSColor(
            srgbRed: CGFloat(pixel[0]) / 255,
            green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255,
            alpha: 1
        )
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        return Color(
            hue: hue,
            saturation: min(saturation * 1.15, 0.55),
            brightness: max(brightness, 0.92)
        )
    }
}
