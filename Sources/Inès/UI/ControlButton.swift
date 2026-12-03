//
//  ControlButton.swift
//  Inès
//
//  Transport controls with staggered, non-bouncy symbol animations:
//  • Skip: Apple Music-style triangle hand-off — the leading triangle grows in,
//    the next one slides over, the last one shrinks out — each a beat apart.
//  • Play/pause: magic replace, layer by layer.
//  • Repeat/shuffle: the symbol draws off and back on, layer by layer.
//  • Heart / lyrics: the filled symbol grows out of the outline's middle.
//

import SwiftUI

// MARK: - Skip

enum SkipDirection { case forward, backward }

struct SkipButton: View {
    let direction: SkipDirection
    var size: CGFloat
    var diameter: CGFloat
    /// Sits on a glass bubble instead of the hover halo.
    var glass: GlassBubble? = nil
    let action: () -> Void

    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            SkipGlyph(height: size * 0.72, trigger: taps)
                .scaleEffect(x: direction == .backward ? -1 : 1)
        }
        .buttonStyle(PressableStyle(diameter: diameter, glass: glass))
    }
}

nonisolated private struct SkipFrame {
    var outgoing: Double = 0
    var shift: Double = 0
    var incoming: Double = 0
}

/// Two right-pointing triangles (like `forward.fill`) built from three, so one
/// can hand off to the next.
private struct SkipGlyph: View {
    let height: CGFloat
    let trigger: Int

    var body: some View {
        let w = height * 0.86            // triangle width
        let step = w * 0.92              // spacing between the two triangles

        ZStack(alignment: .leading) {
            Color.clear.frame(width: step + w, height: height)
        }
        .keyframeAnimator(initialValue: SkipFrame(), trigger: trigger) { content, f in
            content.overlay(alignment: .leading) {
                ZStack(alignment: .leading) {
                    // Incoming: grows in at the leading slot.
                    TriangleShape().fill(.white)
                        .frame(width: w, height: height)
                        .scaleEffect(f.incoming, anchor: .trailing)
                        .opacity(f.incoming)
                    // Leading → trailing slot.
                    TriangleShape().fill(.white)
                        .frame(width: w, height: height)
                        .offset(x: step * f.shift)
                    // Outgoing: slides on and shrinks away.
                    TriangleShape().fill(.white)
                        .frame(width: w, height: height)
                        .scaleEffect(1 - f.outgoing, anchor: .trailing)
                        .offset(x: step + w * 0.35 * f.outgoing)
                        .opacity(1 - f.outgoing)
                }
            }
        } keyframes: { _ in
            KeyframeTrack(\.outgoing) {
                CubicKeyframe(1, duration: 0.26)
            }
            KeyframeTrack(\.shift) {
                LinearKeyframe(0, duration: 0.05)
                SpringKeyframe(1, duration: 0.34, spring: .smooth(duration: 0.34))
            }
            KeyframeTrack(\.incoming) {
                LinearKeyframe(0, duration: 0.11)
                SpringKeyframe(1, duration: 0.34, spring: .smooth(duration: 0.34))
            }
        }
    }
}

/// Right-pointing triangle with softly rounded corners, matching SF's fill weight.
nonisolated private struct TriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) * 0.12
        let a = CGPoint(x: rect.minX, y: rect.minY)
        let b = CGPoint(x: rect.maxX, y: rect.midY)
        let c = CGPoint(x: rect.minX, y: rect.maxY)
        var path = Path()
        path.move(to: CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2))
        path.addArc(tangent1End: a, tangent2End: b, radius: r)
        path.addArc(tangent1End: b, tangent2End: c, radius: r)
        path.addArc(tangent1End: c, tangent2End: a, radius: r)
        path.closeSubpath()
        return path
    }
}

// MARK: - Play / pause

struct PlayPauseButton: View {
    let isPlaying: Bool
    var size: CGFloat
    var diameter: CGFloat
    var glass: GlassBubble? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size, weight: .bold))
                .contentTransition(.symbolEffect(.replace.magic(fallback: .replace.byLayer.downUp)))
                .frame(width: size * 1.1)
        }
        .buttonStyle(PressableStyle(diameter: diameter, glass: glass))
    }
}

// MARK: - Toggles (repeat / shuffle)

struct ToggleControlButton: View {
    let symbol: String
    let isOn: Bool
    var size: CGFloat
    var diameter: CGFloat
    var glass: GlassBubble? = nil
    let action: () -> Void

    @State private var drawnOff = false

    var body: some View {
        Button {
            action()
            // Draw off, then back on — staggered per layer.
            drawnOff = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { drawnOff = false }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .symbolEffect(.drawOff.byLayer, options: .speed(1.8), isActive: drawnOff)
                .contentTransition(.symbolEffect(.replace.byLayer.offUp))
                .foregroundStyle(.white.opacity(isOn ? 1 : 0.86))
                // "On" dot, like the old iOS player toggles — reads better than
                // brightness alone on busy glass.
                .overlay(alignment: .bottom) {
                    Circle()
                        .frame(width: 3.5, height: 3.5)
                        .offset(y: 8)
                        .scaleEffect(isOn ? 1 : 0.2)
                        .opacity(isOn ? 1 : 0)
                }
                .animation(.smooth(duration: 0.3), value: isOn)
        }
        .buttonStyle(PressableStyle(diameter: diameter, glass: glass))
    }
}

// MARK: - Favourite / lyrics

/// The heart: liking fills it from its middle with a soft spring and a ring
/// of light; unliking lets the fill shrink away.
struct FavoriteButton: View {
    let isOn: Bool
    var size: CGFloat
    var diameter: CGFloat
    var glass: GlassBubble? = nil
    let action: () -> Void

    @State private var taps = 0
    @State private var bursts = 0

    var body: some View {
        Button {
            taps += 1
            // The ring only for a like, and only from a click (not a song
            // that happens to be liked already).
            if !isOn { bursts += 1 }
            action()
        } label: {
            FillToggleGlyph(outline: "heart", fill: "heart.fill", isOn: isOn, size: size, taps: taps)
                .background { LikeBurst(diameter: size * 1.9, trigger: bursts) }
        }
        .buttonStyle(PressableStyle(diameter: diameter, glass: glass))
    }
}

/// The lock screen's lyrics toggle, with the heart's fill, and the toggles'
/// "on" dot beneath.
struct LyricsButton: View {
    let isOn: Bool
    var size: CGFloat
    var diameter: CGFloat
    let action: () -> Void

    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            FillToggleGlyph(outline: "quote.bubble", fill: "quote.bubble.fill", isOn: isOn, size: size, taps: taps)
                .overlay(alignment: .bottom) {
                    Circle()
                        .frame(width: 3.5, height: 3.5)
                        .offset(y: 8)
                        .scaleEffect(isOn ? 1 : 0.2)
                        .opacity(isOn ? 1 : 0)
                        .animation(.smooth(duration: 0.3), value: isOn)
                }
        }
        .buttonStyle(PressableStyle(diameter: diameter))
    }
}

/// An outline symbol whose filled twin grows out of its middle as it turns
/// on (a soft spring, from a blur) and shrinks back into it as it turns off.
/// The outline never moves, so the glyph never jumps; a click adds a gentle
/// pop to the whole. All white, so the lock screen's ink (`InkModifier`)
/// still darkens it.
private struct FillToggleGlyph: View {
    let outline: String
    let fill: String
    let isOn: Bool
    let size: CGFloat
    /// Bumped on each click: the pop.
    let taps: Int

    var body: some View {
        ZStack {
            Image(systemName: outline)
                .font(.system(size: size, weight: .semibold))
                .opacity(0.86)
            Image(systemName: fill)
                .font(.system(size: size, weight: .semibold))
                .scaleEffect(isOn ? 1 : 0.35)
                .opacity(isOn ? 1 : 0)
                .blur(radius: isOn ? 0 : size * 0.12)
        }
        .animation(
            isOn ? .spring(response: 0.42, dampingFraction: 0.66) : .smooth(duration: 0.26),
            value: isOn
        )
        .keyframeAnimator(initialValue: 1.0, trigger: taps) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(1.16, duration: 0.12)
                SpringKeyframe(1, duration: 0.5, spring: .smooth(duration: 0.5, extraBounce: 0.15))
            }
        }
    }
}

/// A thin ring of light that swells out from the heart and fades.
private struct LikeBurst: View {
    let diameter: CGFloat
    let trigger: Int

    private struct Frame {
        var scale = 0.5
        var opacity = 0.0
    }

    var body: some View {
        Circle()
            .stroke(.white, lineWidth: 1.5)
            .frame(width: diameter, height: diameter)
            .keyframeAnimator(initialValue: Frame(), trigger: trigger) { content, frame in
                content
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(0.5, duration: 0.06)
                    CubicKeyframe(1.15, duration: 0.5)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: 0.06)
                    CubicKeyframe(0.55, duration: 0.1)
                    CubicKeyframe(0, duration: 0.4)
                }
            }
            .allowsHitTesting(false)
    }
}

// MARK: - Glass bubble

/// A round glass button face (the desktop cover's hover controls, after
/// Canapé's): the lens runs across the whole circle, so what's behind it
/// swells and swirls towards the middle, under a milky face and a lit rim.
/// Unlike the card's glass it has to read at a glance over any cover, small.
struct GlassBubble: Equatable {
    /// How milky the face is (white over the glass).
    var face: Double

    static let regular = GlassBubble(face: 0.07)

    static let material = GlassMaterial(variant: GlassMaterial.loupe)
    /// Lens all the way to the centre, and a strong bend.
    static let tuning = GlassTuning(lensHeight: .fraction(0.5), lensAmount: .fraction(-0.7), faceWhite: 1)
}

struct GlassBubbleView: View {
    let bubble: GlassBubble
    let diameter: CGFloat

    var body: some View {
        let rim = max(1, diameter * 0.018)
        ZStack {
            PrivateGlassView(material: GlassBubble.material, cornerRadius: diameter / 2, tuning: GlassBubble.tuning, castsShadow: false)

            // Milky face, a touch brighter at the top where the light falls.
            Circle()
                .fill(
                    LinearGradient(
                        colors: [.white.opacity(bubble.face * 1.4), .white.opacity(bubble.face * 0.6)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // Lit rim: bright top-left, fading round the sides, a glint
            // again at the bottom-right.
            Circle()
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.6), location: 0),
                            .init(color: .white.opacity(0.12), location: 0.45),
                            .init(color: .white.opacity(0.08), location: 0.6),
                            .init(color: .white.opacity(0.35), location: 1),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: rim
                )
        }
        .frame(width: diameter, height: diameter)
        // A soft dark edge just outside, so it lifts off light covers too.
        .background {
            Circle()
                .stroke(.black.opacity(0.16), lineWidth: rim * 2)
                .blur(radius: rim * 1.5)
                .frame(width: diameter + rim, height: diameter + rim)
        }
    }
}

// MARK: - Press style

/// Soft halo on hover, gentle squish on press. Critically damped, no bounce.
/// With `glass`, the button is a glass bubble that bends what's behind it
/// (the desktop cover's hover controls), and the halo lights its face.
struct PressableStyle: ButtonStyle {
    var diameter: CGFloat
    var glass: GlassBubble? = nil

    func makeBody(configuration: Configuration) -> some View {
        PressableBody(configuration: configuration, diameter: diameter, glass: glass)
    }

    private struct PressableBody: View {
        let configuration: ButtonStyleConfiguration
        let diameter: CGFloat
        let glass: GlassBubble?
        @State private var isHovering = false

        private var haloOpacity: Double {
            configuration.isPressed ? 0.16 : isHovering ? 0.07 : 0
        }

        var body: some View {
            configuration.label
                .foregroundStyle(.white)
                .frame(width: diameter, height: diameter)
                .background {
                    Circle()
                        .fill(.white.opacity(haloOpacity))
                        .scaleEffect(glass != nil ? 1 : configuration.isPressed ? 0.94 : isHovering ? 1 : 0.75)
                }
                .background {
                    if let glass {
                        GlassBubbleView(bubble: glass, diameter: diameter)
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.88 : 1)
                .contentShape(Circle())
                .onHover { isHovering = $0 }
                .animation(.smooth(duration: 0.22), value: configuration.isPressed)
                .animation(.smooth(duration: 0.25), value: isHovering)
        }
    }
}
