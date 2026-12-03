//
//  CardStyle.swift
//  Inès
//
//  Each style is a private, zero-blur glass material (see `PrivateGlass`):
//  the backdrop stays sharp and only bends at the rim, like a real lens.
//  Values quoted below were read off each material's `glassBackground` filter
//  on macOS 27. (For comparison, the stock `.clear` style blurs at radius 10.)
//

import SwiftUI

enum SettingsKey {
    static let showOnLockScreen = "showOnLockScreen"
    static let cardStyle = "cardStyle"
    static let motionArtwork = "motionArtwork"
    static let showOnDesktop = "showOnDesktop"
    /// The sticky player shows on the desktop beside the cover.
    static let desktopPlayer = "desktopPlayer"
    /// The sticky player floats above app windows.
    static let desktopPlayerFloats = "desktopPlayerFloats"
    /// Lyrics beside the cover on the lock screen (see `LyricsController`).
    static let lockLyrics = "lockLyrics"
    /// The now playing status item and its drop-down player (see `MenuBarController`).
    static let menuBarPlayer = "menuBarPlayer"
    /// The menu bar song shows the artist after the title (on unless switched off).
    static let menuBarShowsArtist = "menuBarShowsArtist"
    /// Titles drop "Remastered 2011", "Radio Edit" and the like (see `NowPlaying.displayTitle`).
    static let cleanTitles = "cleanTitles"
    /// The desktop cover's size, as a multiple of Canapé's (1 = a quarter of the screen tall).
    static let desktopCoverScale = "desktopCoverScale"
    /// The desktop cover keeps the song's title up instead of only after a song change.
    static let desktopAlwaysShowsTitle = "desktopAlwaysShowsTitle"
    /// The light along the desktop widgets' edges (`HomeWidgetRim`; on unless switched off).
    static let desktopWidgetGlass = "desktopWidgetGlass"
}

extension Notification.Name {
    /// Settings asked for the desktop cover and player to go back to their default spots.
    static let inesResetWidgetSpots = Notification.Name("InesResetWidgetSpots")
}

enum CardStyle: String, CaseIterable, Identifiable {
    /// The magnifier loupe (every blur layer off, neutral face, tall specular
    /// highlight), tuned to the reference design — see `tuning`.
    case liquid
    /// AVPlayer face-flow glass: no blur, a much deeper −135 lens and a
    /// slightly brightened face.
    case prism
    /// Bubbles: no face at all, and the lens also bends what's just outside
    /// the edge (outer refraction).
    case bubble

    static let `default` = CardStyle.liquid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liquid: "Liquid"
        case .prism: "Prism"
        case .bubble: "Bubble"
        }
    }

    /// Liquid is tuned past the reference: a deep rim lens (≈42pt on the
    /// card, up from the loupe's ≈16pt) and a strong bend, so the edge
    /// visibly magnifies and curls what's behind it, with a slightly lower
    /// white point so highlights behind the glass sit back a touch. The other
    /// two keep their own character, just with a bigger, stronger lens.
    var tuning: GlassTuning? {
        switch self {
        case .liquid: GlassTuning(lensHeight: .fraction(0.245), lensAmount: .fraction(-0.68), faceWhite: 0.92)
        case .prism: GlassTuning(lensHeight: .scaled(1.4), lensAmount: .scaled(1.3))
        case .bubble: GlassTuning(lensHeight: .scaled(1.45), lensAmount: .scaled(1.4), outerLens: 1.4)
        }
    }

    var material: GlassMaterial {
        switch self {
        case .liquid: GlassMaterial(variant: GlassMaterial.loupe)
        case .prism: GlassMaterial(variant: GlassMaterial.avplayer, subvariant: "homeFaceFlow")
        case .bubble: GlassMaterial(variant: GlassMaterial.bubbles)
        }
    }
}
