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

    /// Geometry, as fractions of the screen height.
    private enum Layout {
        /// Canapé's cover: about a quarter of the screen tall.
        static let coverSide: CGFloat = 0.26
        /// The player's width; its height follows from `playerAspect`.
        static let playerWidth: CGFloat = 0.235
        static let playerWidthRange: ClosedRange<CGFloat> = 250...340
        /// Height over width, as the reference card (cover square plus the
        /// song, the scrub bar and the transport beneath).
        static let playerAspect: CGFloat = 1.452
        /// The middle row sits a touch above centre.
        static let centerY: CGFloat = 0.49
    }

    /// The window's size on a screen of this size.
    func size(on screen: CGSize) -> CGSize {
        switch self {
        case .cover:
            let side = (screen.height * Layout.coverSide).rounded()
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
