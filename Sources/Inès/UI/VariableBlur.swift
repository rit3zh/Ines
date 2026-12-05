//
//  VariableBlur.swift
//  Inès
//
//  A clear, progressive blur of whatever lies behind it in the window: full
//  strength along one edge, easing to nothing at the other, with no tint or
//  material of its own (unlike `NSVisualEffectView` or SwiftUI's
//  materials). It is a backdrop layer running Core Animation's
//  `variableBlur` filter, masked by a gradient.
//
//  Private API (`CABackdropLayer`, `CAFilter`): looked up at runtime, so if
//  either goes away the view just draws nothing. Fine for direct
//  distribution, not for the Mac App Store.
//

import AppKit
import SwiftUI

struct VariableBlur: NSViewRepresentable {
    /// The blur's radius, in points, where it's strongest.
    var radius: CGFloat = 14
    /// Where it's strongest: `.top` blurs most at the top, fading downward.
    var edge: VerticalEdge = .top
    /// The share of the height held at full strength before the fade.
    var hold: CGFloat = 0.45
    /// Rounds the blur's corners (continuous), on the layer itself: cheaper
    /// than a SwiftUI `clipShape`, whose mask is redrawn whenever the size
    /// changes (every frame of the card's resize).
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> VariableBlurView {
        VariableBlurView()
    }

    func updateNSView(_ view: VariableBlurView, context: Context) {
        view.configure(radius: radius, edge: edge, hold: hold)
        view.setCornerRadius(cornerRadius)
    }
}

final class VariableBlurView: NSView {
    private var radius: CGFloat = 14
    private var edge: VerticalEdge = .top
    private var hold: CGFloat = 0.45

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func makeBackingLayer() -> CALayer {
        guard let backdrop = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return CALayer() }
        let layer = backdrop.init()
        // Blur what this window draws, not what's behind the window.
        layer.setValue(false, forKey: "windowServerAware")
        layer.setValue(UUID().uuidString, forKey: "groupName")
        return layer
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setCornerRadius(_ radius: CGFloat) {
        guard let layer, layer.cornerRadius != radius else { return }
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        layer.masksToBounds = radius > 0
    }

    func configure(radius: CGFloat, edge: VerticalEdge, hold: CGFloat) {
        guard radius != self.radius || edge != self.edge || hold != self.hold || layer?.filters == nil else { return }
        self.radius = radius
        self.edge = edge
        self.hold = hold
        applyFilter()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.contentsScale = window?.backingScaleFactor ?? 2
        applyFilter()
    }

    private func applyFilter() {
        guard let layer, NSStringFromClass(type(of: layer)).contains("Backdrop"),
              let filterClass = NSClassFromString("CAFilter") as? NSObject.Type
        else { return }
        let make = NSSelectorFromString("filterWithType:")
        guard filterClass.responds(to: make),
              let filter = filterClass.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject
        else { return }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(Self.mask(edge: edge, hold: hold), forKey: "inputMaskImage")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        layer.filters = [filter]
    }

    /// Opaque where the blur is full, clear where there's none: a tall thin
    /// gradient, stretched by the filter over the layer.
    private static func mask(edge: VerticalEdge, hold: CGFloat) -> CGImage? {
        let height = 100
        guard let context = CGContext(
            data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ) else { return nil }
        // An eased ramp (smoothstep), so the blur has no visible edge.
        for row in 0..<height {
            // Row 0 is the image's bottom in Core Graphics.
            let fromTop = 1 - (CGFloat(row) + 0.5) / CGFloat(height)
            let t = edge == .top ? fromTop : 1 - fromTop
            let ramp = max(0, min(1, (t - hold) / max(1 - hold, 0.001)))
            let alpha = 1 - ramp * ramp * (3 - 2 * ramp)
            context.setAlpha(alpha)
            context.fill(CGRect(x: 0, y: row, width: 1, height: 1))
        }
        return context.makeImage()
    }
}
