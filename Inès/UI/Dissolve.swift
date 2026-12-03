//
//  Dissolve.swift
//  Inès
//
//  A crossfade that never dips. SwiftUI's `.transition(.opacity)` fades the
//  old picture out while the new one fades in, so halfway through both are
//  half transparent and whatever is behind them (often black) shows through:
//  the "black flash" between songs. Here the old picture stays fully opaque
//  underneath until the new one has fully faded in over it, then it's let go.
//

import AppKit
import SwiftUI

struct DissolvingImage<Content: View>: View {
    let image: NSImage?
    var duration: Double = 0.5
    /// False: changes swap in place (e.g. while the view isn't visible).
    var animated = true
    /// Whether a first picture fades in over nothing, or just appears.
    var fadesInFromNothing = false
    @ViewBuilder var content: (NSImage) -> Content

    private struct Layer: Identifiable {
        let id: ObjectIdentifier
        let image: NSImage
        var opacity: Double
    }

    @State private var layers: [Layer] = []

    var body: some View {
        ZStack {
            ForEach(layers) { layer in
                content(layer.image)
                    .opacity(layer.opacity)
            }
        }
        .onAppear {
            if layers.isEmpty, let image {
                layers = [Layer(id: ObjectIdentifier(image), image: image, opacity: 1)]
            }
        }
        .onChange(of: image.map(ObjectIdentifier.init)) { _, _ in
            show(image)
        }
    }

    private func show(_ image: NSImage?) {
        guard let image else {
            // Nothing to show: fade what's there away.
            guard animated, !layers.isEmpty else {
                layers = []
                return
            }
            withAnimation(.easeInOut(duration: duration)) {
                for i in layers.indices { layers[i].opacity = 0 }
            } completion: {
                layers.removeAll { $0.opacity == 0 }
            }
            return
        }

        let id = ObjectIdentifier(image)
        let hasOpaqueBase = layers.contains { $0.opacity >= 1 && $0.id != id }
        guard animated, hasOpaqueBase || fadesInFromNothing else {
            layers = [Layer(id: id, image: image, opacity: 1)]
            return
        }

        layers.removeAll { $0.id == id }
        layers.append(Layer(id: id, image: image, opacity: 0))
        withAnimation(.easeInOut(duration: duration)) {
            if let i = layers.firstIndex(where: { $0.id == id }) { layers[i].opacity = 1 }
        } completion: {
            // Everything beneath the new picture is hidden now.
            guard let i = layers.firstIndex(where: { $0.id == id }), layers[i].opacity >= 1 else { return }
            layers.removeFirst(i)
        }
    }
}
