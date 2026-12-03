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
