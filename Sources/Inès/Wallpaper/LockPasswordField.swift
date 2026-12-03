//
//  LockPasswordField.swift
//  Inès
//
//  Artwork mode covers the system's password prompt, so Inès draws its own
//  in its place, the way Canapé does: a glass field with the help button
//  beside it, over the artwork, with no opening in the wallpaper. What's
//  typed still goes to the system's field underneath (the overlay never takes
//  the keyboard); this one only shows *that* something is typed, as
//  shimmering ink that fills the field, never how much.
//
//  Geometry measured off the reference (inspo-videos/cutout-fix.mp4, scaled
//  by the prompt's label, whose width is known): the field is about as wide
//  as "Touch ID or Enter Password", centred ~29.5pt above it.
//

import SwiftUI

/// What the system's password field is doing (see `LoginWindowMonitor`).
struct LockPasswordState: Equatable {
    /// The field is up: the user has started typing.
    var isShown = false
    /// Something is typed (cleared when a password is turned down).
    var hasInk = false
    /// Bumped on every wrong password or unknown finger: the field shakes.
    var rejections = 0
}

struct LockPasswordField: View {
    var state: LockPasswordState
    /// Dark ink over a light artwork (see `InkModifier`).
    var darkness: Double

    static let size = CGSize(width: 161, height: 29)
    /// Its centre, above the bottom edge of the screen (the label's is 61).
    static let centerFromBottom: CGFloat = 90.5
    static let helpDiameter: CGFloat = 18
    static let helpGap: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack {
                field
                help
                    .offset(x: (Self.size.width + Self.helpDiameter) / 2 + Self.helpGap)
            }
            .keyframeAnimator(initialValue: 0.0, trigger: state.rejections) { content, x in
                content.offset(x: x)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(-11, duration: 0.055)
                    CubicKeyframe(10, duration: 0.055)
                    CubicKeyframe(-8, duration: 0.055)
                    CubicKeyframe(6, duration: 0.055)
                    CubicKeyframe(-3.5, duration: 0.055)
                    CubicKeyframe(1.5, duration: 0.055)
                    CubicKeyframe(0, duration: 0.055)
                }
            }
            .position(x: geo.size.width / 2, y: geo.size.height - Self.centerFromBottom)
        }
        .opacity(state.isShown ? 1 : 0)
        .scaleEffect(state.isShown ? 1 : 0.97, anchor: .bottom)
        .blur(radius: state.isShown ? 0 : 3)
        .animation(.smooth(duration: 0.28), value: state.isShown)
        .allowsHitTesting(false)
    }

    private var field: some View {
        let radius = Self.size.height / 2
        return ZStack {
            PrivateGlassView(
                material: GlassBubble.material,
                cornerRadius: radius,
                tuning: GlassTuning(lensHeight: .fraction(0.35), lensAmount: .fraction(-0.5), faceWhite: 1),
                castsShadow: false
            )
            // The system's field is milky, lighter than the card.
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.46), .white.opacity(0.36)], startPoint: .top, endPoint: .bottom))
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.45), .white.opacity(0.08), .white.opacity(0.22)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )

            PasswordInk(isLive: state.isShown && state.hasInk)
                .padding(.horizontal, 10)
                .modifier(InkModifier(darkness: darkness))
                .opacity(state.hasInk ? 1 : 0)
                .animation(.easeOut(duration: state.hasInk ? 0.2 : 0.35), value: state.hasInk)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.12 * (1 - darkness)), radius: 6, y: 1)
    }

    private var help: some View {
        ZStack {
            Circle().fill(.black.opacity(0.22))
            Circle().strokeBorder(.white.opacity(0.92), lineWidth: 1.75)
            Text("?")
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: Self.helpDiameter, height: Self.helpDiameter)
        .modifier(InkModifier(darkness: darkness, shadowOpacity: 0.3, shadowRadius: 3, shadowY: 1))
    }
}

/// Invisible ink: specks of light clustered like the glyphs of a hidden
/// word, each drifting and twinkling on its own. Fills the width it's
/// given, whatever was typed.
private struct PasswordInk: View {
    var isLive: Bool

    /// One cluster per this many points: a letter's worth.
    private static let glyphPitch: CGFloat = 6.4
    private static let specksPerGlyph = 18
    private static let bandHeight: CGFloat = 10

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isLive)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let glyphs = max(1, Int(size.width / Self.glyphPitch))
                let pitch = size.width / CGFloat(glyphs)
                let midY = size.height / 2
                for g in 0..<glyphs {
                    // Now and then a space between words.
                    if Self.noise(g, 8) < 0.07 { continue }
                    let glyphX = (CGFloat(g) + 0.5) * pitch
                    // Some letters are taller than others.
                    let height = Self.bandHeight * (0.65 + 0.35 * Self.noise(g, 0))
                    for s in 0..<Self.specksPerGlyph {
                        let seed = g * 97 + s
                        let dx = (Self.noise(seed, 1) - 0.5) * pitch * 1.1
                        let dy = (Self.noise(seed, 2) + Self.noise(seed, 3) - 1) * height * 0.62
                        let speed = 0.6 + 1.4 * Self.noise(seed, 4)
                        let phase = Self.noise(seed, 5) * 2 * .pi
                        let x = glyphX + dx + sin(t * speed + phase) * 0.9
                        let y = midY + dy + cos(t * speed * 1.3 + phase) * 0.9
                        let r = 0.3 + 0.42 * Self.noise(seed, 6)
                        let twinkle = 0.5 + 0.5 * sin(t * (2 + 3 * Self.noise(seed, 7)) + phase * 3)
                        context.opacity = 0.3 + 0.7 * twinkle
                        context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white))
                    }
                }
            }
        }
    }

    /// A fixed pseudo-random value in 0…1 for (seed, channel).
    private static func noise(_ seed: Int, _ channel: Int) -> Double {
        var h = UInt64(truncatingIfNeeded: seed &* 374_761_393 &+ channel &* 668_265_263)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Double(h & 0xFFFF) / Double(0xFFFF)
    }
}
