//
//  GlassSurface.swift
//  Inès
//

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

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        PrivateGlassView(material: style.material, cornerRadius: cornerRadius, tuning: style.tuning, castsShadow: castsShadow)
            .background {
                // The glass itself barely blurs: frost what the window draws
                // behind it (the wallpaper's twin, the artwork) first.
                if let radius = style.frostRadius {
                    VariableBlur(radius: radius, edge: .top, hold: 1)
                        .clipShape(shape)
                }
            }
            .overlay { face }
            .allowsHitTesting(false)
            .animation(.smooth(duration: 0.6), value: accent)
    }

    @ViewBuilder
    private var face: some View {
        switch style.face {
        case .clear:
            EmptyView()
        case let .wash(opacity):
            shape.fill(Color.black.opacity(opacity))
                .overlay { if opacity > 0.3 { rim } }
        case .tinted:
            // Light enough that the backdrop's shapes still show (and bend
            // at the rim) through it.
            shape.fill(CardStyle.deepTone(of: accent).opacity(0.74))
                .overlay { rim }
        case .aura:
            // The cover's own colour lighting the glass from the top, sinking
            // into its deep shade along the controls.
            shape.fill(CardStyle.deepTone(of: accent).opacity(0.78))
                .overlay {
                    shape.fill(LinearGradient(
                        stops: [
                            .init(color: accent.opacity(0.5), location: 0),
                            .init(color: accent.opacity(0.22), location: 0.45),
                            .init(color: accent.opacity(0), location: 0.85),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                }
                .overlay { rim }
        case .fade:
            shape.fill(LinearGradient(stops: Self.fadeStops, startPoint: .top, endPoint: .bottom))
        }
    }

    /// The wash dims the material's own rim light; a hairline brings back a
    /// hint of it along the top.
    private var rim: some View {
        shape.strokeBorder(
            LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom),
            lineWidth: 0.75
        )
    }

    /// Black through the titles and the scrubber, then an eased fall-off to
    /// clear glass at the foot.
    private static let fadeStops: [Gradient.Stop] = [
        .init(color: .black, location: 0),
        .init(color: .black, location: 0.5),
        .init(color: .black.opacity(0.86), location: 0.6),
        .init(color: .black.opacity(0.55), location: 0.72),
        .init(color: .black.opacity(0.22), location: 0.85),
        .init(color: .black.opacity(0.06), location: 0.94),
        .init(color: .clear, location: 1),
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
