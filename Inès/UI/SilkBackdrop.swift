//
//  SilkBackdrop.swift
//  Inès
//
//  Soft folded-satin backdrop for the preview: caramel → cream, a crease,
//  warm brown → greige, a second crease, dusky mauve → lavender. Drawn in a
//  510×240 "card space" (the card occupies x 42…552, y 21…261) so the folds
//  always cross behind the card the same way, whatever size it's drawn at.
//  Clear glass needs sharp, high-contrast edges behind it to show its lens;
//  the two bright creases are what the glass bends.
//

import SwiftUI

struct SilkBackdrop: View {
    /// Card width in points; the folds scale with it.
    var cardWidth: CGFloat = NowPlayingCard.width

    /// Where the card sits in design space.
    private static let cardRect = CGRect(x: 42, y: 21, width: 510, height: 240)

    var body: some View {
        Canvas { context, size in
            let unit = cardWidth / Self.cardRect.width
            // Centre the design's card rect in the view.
            context.translateBy(x: size.width / 2 - Self.cardRect.midX * unit,
                                y: size.height / 2 - Self.cardRect.midY * unit)
            context.scaleBy(x: unit, y: unit)
            Self.draw(in: &context)
        }
        .drawingGroup()
    }

    // MARK: Geometry (design px)

    /// Upper fold: from the top edge down to the left edge.
    private static let crease1 = Crease(start: CGPoint(x: 500, y: -30),
                                        control: CGPoint(x: 196, y: 108),
                                        end: CGPoint(x: -120, y: 230))
    /// Lower fold: from the right edge down to the bottom, steepening as it goes.
    private static let crease2 = Crease(start: CGPoint(x: 780, y: -5),
                                        control: CGPoint(x: 515, y: 144),
                                        end: CGPoint(x: 230, y: 330))

    private static func draw(in context: inout GraphicsContext) {
        let everything = Path(CGRect(x: -800, y: -800, width: 2400, height: 1800))

        // Middle band (between the folds): dark warm brown just past the upper
        // fold, lifting to a pale greige towards the lower one.
        context.fill(everything, with: .linearGradient(
            Gradient(stops: [
                .init(color: hex(0x7a5e51), location: 0.00),
                .init(color: hex(0x876b5b), location: 0.16),
                .init(color: hex(0x9c7f70), location: 0.30),
                .init(color: hex(0xb19887), location: 0.44),
                .init(color: hex(0xcdbdb1), location: 0.63),
                .init(color: hex(0xddd3cb), location: 0.82),
                .init(color: hex(0xe2d9d2), location: 1.00),
            ]),
            startPoint: crease1.point(at: 0.5),
            endPoint: crease1.point(at: 0.5) + crease1.normal * 220
        ))
        // …and greyer, lighter where it rises into the lower fold.
        context.drawLayer { layer in
            layer.clip(to: crease2.region(side: .before))
            layer.fill(everything, with: .linearGradient(
                Gradient(colors: [hex(0xd8cdc6).opacity(0.5), hex(0xd8cdc6).opacity(0)]),
                startPoint: crease2.point(at: 0.25),
                endPoint: crease2.point(at: 0.25) - crease2.normal * 60
            ))
            // The top-right of the band cools from warm brown to a mauve greige.
            layer.fill(everything, with: .linearGradient(
                Gradient(colors: [hex(0xc9bab5).opacity(0.75), hex(0xb7a39e).opacity(0)]),
                startPoint: CGPoint(x: 720, y: -10),
                endPoint: CGPoint(x: 500, y: 110)
            ))
        }

        // Lower-right band: dusky mauve right after the fold, opening up to a
        // soft lavender grey, warmer towards the top right.
        context.drawLayer { layer in
            let region = crease2.region(side: .after)
            layer.fill(region, with: .linearGradient(
                Gradient(stops: [
                    .init(color: hex(0x8a7f8c), location: 0.00),
                    .init(color: hex(0x7d7283), location: 0.02),
                    .init(color: hex(0x706779), location: 0.11),
                    .init(color: hex(0x665d72), location: 0.20),
                    .init(color: hex(0x645d72), location: 0.29),
                    .init(color: hex(0x6b6479), location: 0.42),
                    .init(color: hex(0x756e85), location: 0.56),
                    .init(color: hex(0x807e90), location: 0.70),
                    .init(color: hex(0x9391a4), location: 0.83),
                    .init(color: hex(0xa4a2b1), location: 1.00),
                ]),
                startPoint: crease2.point(at: 0.6),
                endPoint: crease2.point(at: 0.6) + crease2.normal * 240
            ))
            layer.clip(to: region)
            layer.fill(everything, with: .linearGradient(
                Gradient(colors: [hex(0xb09ea2).opacity(0.42), hex(0xb09ea2).opacity(0)]),
                startPoint: CGPoint(x: 720, y: 20),
                endPoint: CGPoint(x: 470, y: 250)
            ))
        }

        // Upper-left band: caramel in the corner, warming to cream at the fold.
        let regionA = crease1.region(side: .before)
        context.fill(regionA, with: .linearGradient(
            Gradient(stops: [
                .init(color: hex(0x7d5e48), location: 0.00),
                .init(color: hex(0x95735b), location: 0.28),
                .init(color: hex(0xab8a72), location: 0.40),
                .init(color: hex(0xbe9e87), location: 0.46),
                .init(color: hex(0xe2cbb8), location: 0.64),
                .init(color: hex(0xecdcce), location: 0.80),
                .init(color: hex(0xf2e6da), location: 1.00),
            ]),
            startPoint: crease1.point(at: 0.5) - crease1.normal * 230,
            endPoint: crease1.point(at: 0.5)
        ))

        // The creases: a crisp highlight with a soft glow, then a short shadow
        // rolling off the far side.
        for crease in [crease1, crease2] {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 5))
                layer.stroke(crease.path.offsetBy(dx: crease.normal.x * 6, dy: crease.normal.y * 6),
                             with: .color(.black.opacity(0.10)), lineWidth: 8)
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 3))
                layer.stroke(crease.path, with: .color(hex(0xfbf7f1).opacity(0.7)), lineWidth: 9)
            }
            context.stroke(crease.path, with: .color(hex(0xf8f4ee)), lineWidth: 3.5)
        }
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xff) / 255,
              green: Double((value >> 8) & 0xff) / 255,
              blue: Double(value & 0xff) / 255)
    }
}

// MARK: - Crease

/// A gently curved fold line, extended past both ends along its tangents so it
/// always spans the visible area.
private struct Crease {
    var start: CGPoint
    var control: CGPoint
    var end: CGPoint

    enum Side { case before, after }

    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                       y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
    }

    /// Unit normal pointing to the lower-right ("after") side.
    var normal: CGPoint {
        let d = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let length = max(hypot(d.x, d.y), 1)
        return CGPoint(x: -d.y / length, y: d.x / length).flippedIfNeeded
    }

    private var extendedStart: CGPoint { start + (start - control).normalized * 900 }
    private var extendedEnd: CGPoint { end + (end - control).normalized * 900 }

    var path: Path {
        Path { p in
            p.move(to: extendedStart)
            p.addLine(to: start)
            p.addQuadCurve(to: end, control: control)
            p.addLine(to: extendedEnd)
        }
    }

    /// Everything on one side of the fold.
    func region(side: Side) -> Path {
        let push = (side == .after ? normal : CGPoint(x: -normal.x, y: -normal.y)) * 2400
        return Path { p in
            p.move(to: extendedStart)
            p.addLine(to: start)
            p.addQuadCurve(to: end, control: control)
            p.addLine(to: extendedEnd)
            p.addLine(to: extendedEnd + push)
            p.addLine(to: extendedStart + push)
            p.closeSubpath()
        }
    }
}

private extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }

    var normalized: CGPoint {
        let length = max(hypot(x, y), 0.0001)
        return CGPoint(x: x / length, y: y / length)
    }

    /// Make sure the normal points down-right (positive y), the "after" side.
    var flippedIfNeeded: CGPoint { y < 0 ? CGPoint(x: -x, y: -y) : self }
}
