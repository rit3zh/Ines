//
//  GlassSurface.swift
//  Inès
//

import SwiftUI

/// The card's backing: a private, clear glass material. Nothing layered on top —
/// no tint, no scrim, no fake highlight — so the backdrop stays sharp and the
/// material's own lens and specular do the work.
struct GlassSurface: View {
    var cornerRadius: CGFloat
    var style: CardStyle
    var castsShadow = true

    var body: some View {
        PrivateGlassView(material: style.material, cornerRadius: cornerRadius, tuning: style.tuning, castsShadow: castsShadow)
            .allowsHitTesting(false)
    }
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
