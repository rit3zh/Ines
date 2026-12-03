//
//  HomeWidget.swift
//  Inès
//
//  The two things artwork mode puts on the desktop, each in its own window
//  just above the desktop icons:
//  • the cover — Canapé's: big, bare, in the middle by default; hover it for
//    glass controls (see `HomeCoverTile`);
//  • the sticky player — a portrait card with the cover across its top
//    running down into a progressive blur, the song, a scrub bar and the
//    transport (see `StickyPlayerView`); at the right-hand edge by default,
//    and it can float over every window.
//
//  Both drag to the same spots (`HomeCoverMover`) and never land on each
//  other: drop one on the other and they trade places.
//

import AppKit
import SwiftUI

enum HomeWidget {
    case cover
    case player

    /// The sticky player is on the desktop (on unless switched off).
    static var showsPlayer: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.desktopPlayer) as? Bool ?? true
    }

    /// The sticky player floats above app windows instead of resting on the desktop.
    static var playerFloats: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.desktopPlayerFloats)
    }

    /// The cover's size from Settings, as a multiple of Canapé's.
    static let coverScaleRange: ClosedRange<Double> = 0.7...1.4
    static var coverScale: CGFloat {
        let stored = UserDefaults.standard.object(forKey: SettingsKey.desktopCoverScale) as? Double ?? 1
        return CGFloat(min(max(stored, coverScaleRange.lowerBound), coverScaleRange.upperBound))
    }

    /// Geometry, as fractions of the screen height.
    private enum Layout {
        /// Canapé's cover: about a quarter of the screen tall.
        static let coverSide: CGFloat = 0.2575
        /// Canapé's player: 344pt wide on a 956pt-tall screen.
        static let playerWidth: CGFloat = 0.36
        static let playerWidthRange: ClosedRange<CGFloat> = 300...420
        /// Height over width, as the reference card (cover square plus the
        /// song, the scrub bar and the transport beneath).
        static let playerAspect: CGFloat = 1.4535
        /// The middle row sits a touch above centre.
        static let centerY: CGFloat = 0.49
    }

    /// The window's size on a screen of this size.
    func size(on screen: CGSize) -> CGSize {
        switch self {
        case .cover:
            let side = (screen.height * Layout.coverSide * Self.coverScale).rounded()
            return CGSize(width: side, height: side)
        case .player:
            let width = min(max(screen.height * Layout.playerWidth, Layout.playerWidthRange.lowerBound),
                            Layout.playerWidthRange.upperBound).rounded()
            return CGSize(width: width, height: (width * Layout.playerAspect).rounded())
        }
    }

    /// Centred on the screen's middle row, top-left origin.
    func centeredRect(on screen: CGSize) -> CGRect {
        let size = size(on: screen)
        let centerY = (screen.height * Layout.centerY).rounded()
        return CGRect(
            x: ((screen.width - size.width) / 2).rounded(),
            y: (centerY - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }

    func cornerRadius(for size: CGSize) -> CGFloat {
        switch self {
        case .cover: HomeCoverTile.radius(for: size.width)
        case .player: StickyPlayerView.radius(for: size.width)
        }
    }

    /// Where it rests until it's dragged somewhere else.
    var defaultSpot: HomeCoverSpot {
        switch self {
        case .cover: .center
        case .player: .trailing
        }
    }

    var spotKey: String {
        switch self {
        case .cover: "homeCoverSpot"
        case .player: "homePlayerSpot"
        }
    }
}

/// Canapé's glass, on both widgets (measured off its window): a faint white
/// veil over the cover, about 12% at the top thinning to nothing at the
/// foot, which lifts the blacks a touch; then a hairline of light along the
/// top and, fainter, along the foot, with a soft glow just inside; the sides
/// stay dark and the corners fade between. `lit` brightens it (the
/// pointer's over). Canapé's player has the edge but no veil (`veil: false`).
struct HomeWidgetRim: View {
    let cornerRadius: CGFloat
    var lit: Double = 0
    var veil = true

    var body: some View {
        GeometryReader { geo in
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            // Where the corner arcs end, as a fraction of the height.
            let corner = min(cornerRadius * 1.25 / max(geo.size.height, 1), 0.45)
            ZStack(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.12), location: 0),
                        .init(color: .white.opacity(0.1), location: 0.3),
                        .init(color: .white.opacity(0.085), location: 0.5),
                        .init(color: .white.opacity(0.05), location: 0.72),
                        .init(color: .white.opacity(0.012), location: 0.92),
                        .init(color: .white.opacity(0), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .opacity(veil ? 1 : 0)
                shape
                    .strokeBorder(light(top: 0.1 + 0.06 * lit, foot: 0.05 + 0.04 * lit, corner: corner), lineWidth: 3)
                    .blur(radius: 1.5)
                shape
                    .strokeBorder(light(top: 0.34 + 0.16 * lit, foot: 0.15 + 0.1 * lit, corner: corner), lineWidth: 1)
            }
            .clipShape(shape)
        }
        .allowsHitTesting(false)
    }

    private func light(top: Double, foot: Double, corner: CGFloat) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(top), location: 0),
                .init(color: .white.opacity(top * 0.45), location: corner * 0.5),
                .init(color: .white.opacity(0), location: corner),
                .init(color: .white.opacity(0), location: 1 - corner),
                .init(color: .white.opacity(foot * 0.45), location: 1 - corner * 0.5),
                .init(color: .white.opacity(foot), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
