//
//  CardStyle.swift
//  Inès
//
//  Each style is a private, zero-blur glass material (see `PrivateGlass`):
//  the backdrop stays sharp and only bends at the rim, like a real lens.
//  Values quoted below were read off each material's `glassBackground` filter
//  on macOS 27. (For comparison, the stock `.clear` style blurs at radius 10.)
//

import AppKit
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
    /// The system's regular glass: the backdrop frosted to a soft blur, with
    /// the same deep lens at the rim.
    case frost
    /// Liquid glass washed with a deep shade of the cover's colour: the
    /// backdrop still shows and bends through it, just darkened and warmed
    /// (or cooled) to the song.
    case tinted
    /// The cover's colour lighting the glass from the top corner, sinking
    /// into its deep shade towards the controls.
    case aura
    /// Liquid glass under a neutral dark wash, for the same look whatever's
    /// playing.
    case smoke
    /// Solid black over the titles and the scrubber, melting into clear
    /// glass along the controls, so the lens only shows at the foot.
    case fade

    static let `default` = CardStyle.liquid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liquid: "Liquid"
        case .frost: "Frost"
        case .tinted: "Tinted"
        case .aura: "Aura"
        case .smoke: "Smoke"
        case .fade: "Fade"
        }
    }

    /// One line under the name in the picker.
    var subtitle: String {
        switch self {
        case .liquid: "Clear lens"
        case .frost: "Frosted blur"
        case .tinted: "Cover colour"
        case .aura: "Cover glow"
        case .smoke: "Dark wash"
        case .fade: "Black to glass"
        }
    }

    /// What's painted over the glass.
    enum Face: Equatable {
        case clear
        /// Black at this opacity.
        case wash(Double)
        case tinted
        case aura
        case fade
    }

    var face: Face {
        switch self {
        case .liquid: .clear
        // Just enough to keep white type reading over a light, blurred backdrop.
        case .frost: .wash(0.16)
        case .tinted: .tinted
        case .aura: .aura
        case .smoke: .wash(0.58)
        case .fade: .fade
        }
    }

    /// Frost blurs what's behind the card, at this radius (points).
    var frostRadius: CGFloat? { self == .frost ? 18 : nil }

    /// The face is dark enough that the type stays white over any artwork.
    var keepsWhiteInk: Bool { face != .clear }

    /// The level bars take the cover's colour (as on the reference for Fade:
    /// on black they'd otherwise be the only grey thing on the card).
    var accentBars: Bool { self == .fade || self == .aura }

    /// A deep shade of the artwork's accent (`ArtworkPalette.accent` is a
    /// lifted pastel): its hue, a touch richer, brought right down, so white
    /// type reads on it. A white accent (no artwork) gives a neutral charcoal.
    static func deepTone(of accent: Color) -> Color {
        guard let rgb = NSColor(accent).usingColorSpace(.sRGB) else { return Color(white: 0.16) }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: hue, saturation: min(saturation * 1.25, 0.62), brightness: 0.21)
    }

    /// Liquid is tuned past the reference: a deep rim lens (≈42pt on the
    /// card, up from the loupe's ≈16pt) and a strong bend, so the edge
    /// visibly magnifies and curls what's behind it, with a slightly lower
    /// white point so highlights behind the glass sit back a touch. The
    /// washed styles share it; Frost keeps the regular glass's own lens,
    /// made bigger and stronger.
    var tuning: GlassTuning? {
        switch self {
        case .frost: GlassTuning(lensHeight: .scaled(1.4), lensAmount: .scaled(1.3))
        default: GlassTuning(lensHeight: .fraction(0.245), lensAmount: .fraction(-0.68), faceWhite: 0.92)
        }
    }

    var material: GlassMaterial {
        switch self {
        case .frost: GlassMaterial(variant: GlassMaterial.regular)
        // The washes sit on Liquid's lens, so the rim still bends the backdrop.
        default: GlassMaterial(variant: GlassMaterial.loupe)
        }
    }
}
