//
//  GlassSurface.swift
//  Inès
//

import AppKit
import SwiftUI

/// The card's backing: a private glass material. The clear styles put
/// nothing on top, so the backdrop stays sharp and the material's own lens
/// and specular do the work; the others lay a wash over it (`CardStyle.face`).
struct GlassSurface: View {
    var cornerRadius: CGFloat
    var style: CardStyle
    /// The artwork's accent, for the tinted face.
    var accent: Color = .white
    var castsShadow = true

    var body: some View {
        PrivateGlassView(material: style.material, cornerRadius: cornerRadius, tuning: style.tuning, castsShadow: castsShadow)
            .background {
                // The glass itself barely blurs: frost what the window draws
                // behind it (the wallpaper's twin, the artwork) first.
                if let radius = style.frostRadius {
                    VariableBlur(radius: radius, edge: .top, hold: 1, cornerRadius: cornerRadius)
                }
            }
            .overlay {
                if style.face != .clear {
                    GlassFace(face: style.face, accent: accent, cornerRadius: cornerRadius)
                }
            }
            .allowsHitTesting(false)
            .animation(.smooth(duration: 0.6), value: accent)
    }
}

// MARK: - Face

/// What's painted over the glass (`CardStyle.Face`), as Core Animation
/// layers rather than SwiftUI shapes. The card's height springs whenever
/// artwork mode changes; SwiftUI re-rasterised every shape, gradient and the
/// rim's gradient stroke at the new size on every frame of it, and the
/// styles with a face stuttered where Liquid (no face) didn't. A layer's
/// rounded fill, gradient, border and mask are redrawn by the GPU at any
/// size for free.
private struct GlassFace: NSViewRepresentable {
    var face: CardStyle.Face
    var accent: Color
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> GlassFaceView {
        let view = GlassFaceView()
        view.update(face: face, accent: NSColor(accent), cornerRadius: cornerRadius, duration: 0)
        return view
    }

    func updateNSView(_ view: GlassFaceView, context: Context) {
        // A style or accent change fades (the card's and the surface's
        // animations); anything else is set at once.
        let animated = context.transaction.animation != nil && !context.transaction.disablesAnimations
        view.update(face: face, accent: NSColor(accent), cornerRadius: cornerRadius, duration: animated ? 0.45 : 0)
    }
}

final class GlassFaceView: NSView {
    /// The wash, or the tint's deep shade.
    private let fill = CALayer()
    /// Aura's glow, or Fade's black-to-clear.
    private let gradient = CAGradientLayer()
    /// A hairline along the edge, lit at the top.
    private let rim = CALayer()
    private let rimLight = CAGradientLayer()
    /// The gradient runs corner to corner (Aura), so its end point depends
    /// on the card's shape.
    private var gradientIsDiagonal = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        for sublayer in [fill, gradient, rim] {
            sublayer.cornerCurve = .continuous
            layer?.addSublayer(sublayer)
        }
        gradient.masksToBounds = true
        rim.borderWidth = 0.75
        rim.borderColor = NSColor.white.cgColor
        // The rim's light, top to bottom (layers here are bottom-up: y 1 is the top).
        rimLight.colors = [NSColor.white.withAlphaComponent(0.2).cgColor, NSColor.white.withAlphaComponent(0.03).cgColor]
        rimLight.startPoint = CGPoint(x: 0.5, y: 1)
        rimLight.endPoint = CGPoint(x: 0.5, y: 0)
        rim.mask = rimLight
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [fill, gradient, rim, rimLight] {
            sublayer.frame = bounds
        }
        if gradientIsDiagonal { gradient.endPoint = diagonalEnd }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for sublayer in [fill, gradient, rim, rimLight] { sublayer.contentsScale = scale }
    }

    func update(face: CardStyle.Face, accent: NSColor, cornerRadius: CGFloat, duration: TimeInterval) {
        CATransaction.begin()
        if duration > 0 {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        for sublayer in [fill, gradient, rim] { sublayer.cornerRadius = cornerRadius }

        let deep = NSColor(CardStyle.deepTone(of: Color(nsColor: accent)))
        var fillColor = NSColor.clear
        var showsRim = false
        var colors: [NSColor]? = nil
        var locations: [NSNumber]? = nil
        var start = CGPoint(x: 0.5, y: 1), end = CGPoint(x: 0.5, y: 0)

        switch face {
        case .clear:
            break
        case let .wash(opacity):
            fillColor = .black.withAlphaComponent(opacity)
            showsRim = opacity > 0.3
        case .tinted:
            // Light enough that the backdrop's shapes still show (and bend
            // at the rim) through it.
            fillColor = deep.withAlphaComponent(0.74)
            showsRim = true
        case .aura:
            // The cover's own colour lighting the glass from the top, sinking
            // into its deep shade along the controls.
            fillColor = deep.withAlphaComponent(0.78)
            colors = [accent.withAlphaComponent(0.5), accent.withAlphaComponent(0.22), accent.withAlphaComponent(0)]
            locations = [0, 0.45, 0.85]
            // Top-leading to bottom-trailing.
            start = CGPoint(x: 0, y: 1)
            end = diagonalEnd
            showsRim = true
        case .fade:
            // Black through the titles and the scrubber, then an eased
            // fall-off to clear glass at the foot.
            colors = Self.fadeStops.map { NSColor.black.withAlphaComponent($0.opacity) }
            locations = Self.fadeStops.map { NSNumber(value: $0.location) }
        }

        gradientIsDiagonal = face == .aura
        fill.backgroundColor = fillColor.cgColor
        if let colors {
            gradient.colors = colors.map(\.cgColor)
            gradient.locations = locations
            gradient.startPoint = start
            gradient.endPoint = end
            gradient.opacity = 1
        } else {
            gradient.opacity = 0
        }
        rim.opacity = showsRim ? 1 : 0
        CATransaction.commit()
    }

    /// SwiftUI's top-leading → bottom-trailing gradient keeps its bands
    /// square to that diagonal in points; a gradient layer works in unit
    /// space, stretched to the layer, which would tilt them on a wide card.
    /// This end point (from the top-left corner, along the normal of the
    /// bands in unit space, reaching the bottom-right corner's band) puts
    /// them back.
    private var diagonalEnd: CGPoint {
        let w = max(bounds.width, 1), h = max(bounds.height, 1)
        let n = CGPoint(x: w * w, y: -h * h)
        let reach = (w * w + h * h) / (n.x * n.x + n.y * n.y)
        return CGPoint(x: n.x * reach, y: 1 + n.y * reach)
    }

    private static let fadeStops: [(opacity: Double, location: Double)] = [
        (1, 0), (1, 0.5), (0.86, 0.6), (0.55, 0.72), (0.22, 0.85), (0.06, 0.94), (0, 1),
    ]
}

// MARK: - Siri island fade (inspo/expo-siri-ai-animations)

/// Blur + fade + slight scale from the leading edge — the island label transition.
struct SiriBlurModifier: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 7 : 0)
            .opacity(active ? 0 : 1)
            .scaleEffect(active ? 0.96 : 1, anchor: .leading)
    }
}

extension AnyTransition {
    static var siriBlur: AnyTransition {
        .modifier(active: SiriBlurModifier(active: true), identity: SiriBlurModifier(active: false))
    }
}

extension Animation {
    /// The island's label spring.
    static let siri = Animation.spring(response: 0.55, dampingFraction: 0.9)
}
