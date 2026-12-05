//
//  PrivateGlass.swift
//  Inès
//
//  The other glass materials. `NSGlassEffectView` ships 24 private material
//  variants (the ones the Dock, Control Center, AVPlayer, Siri… use), plus named
//  subvariants. SwiftUI's `.glassEffect` only reaches `.regular` and `.clear`.
//  Approach adapted from inspo/LiquidGlassEffects (MIT): the private selectors
//  are looked up at runtime and their type encodings checked before every call,
//  so a renamed selector in a future macOS is skipped instead of crashing.
//
//  Private API: fine for direct distribution, not for the Mac App Store.
//

import AppKit
import ObjectiveC
import SwiftUI

/// A private glass material: `_variant` plus an optional `_subvariant` name.
nonisolated struct GlassMaterial: Equatable, Sendable {
    /// Raw `_variant` (order of `GlassMaterialProvider.Variant`).
    var variant: Int
    var subvariant: String?

    static let regular = 0
    static let loupe = 20
}

/// Optional adjustments on top of a material, written into its
/// `glassBackground` filter.
nonisolated struct GlassTuning: Equatable, Sendable {
    enum Value: Equatable, Sendable {
        /// A fraction of the glass's height, so a small swatch gets a
        /// proportionally small lens.
        case fraction(Double)
        /// The material's own value, times this.
        case scaled(Double)
        /// Exactly this.
        case absolute(Double)
    }

    /// Depth of the refracting band at the rim.
    var lensHeight: Value
    /// Strength of the bend (negative pulls the backdrop inward).
    var lensAmount: Value
    /// The band just outside the edge, for materials that bend it (bubbles).
    var outerLens: Double? = nil
    /// White point of the glass face (nil = the material's own).
    var faceWhite: Double? = nil

    /// The card's drop shadow (the material's own is 0.02 / 8). Kept faint
    /// and tight: over a light artwork anything heavier reads as a grey
    /// smudge around the card.
    static let shadowOpacity = 0.06
    static let shadowRadius = 9.0
}

// MARK: - SwiftUI

/// A real `NSGlassEffectView` showing a private material.
struct PrivateGlassView: NSViewRepresentable {
    var material: GlassMaterial
    var cornerRadius: CGFloat
    var tuning: GlassTuning? = nil
    /// The soft drop shadow; tuned for the card, too heavy for small samples.
    var castsShadow = true

    func makeNSView(context: Context) -> GlassHostView {
        let host = GlassHostView()
        // The card's type is always white, and several materials go milky under
        // the light appearance — pin dark so the glass reads the same everywhere.
        host.glass.appearance = NSAppearance(named: .darkAqua)
        updateNSView(host, context: context)
        return host
    }

    func updateNSView(_ host: GlassHostView, context: Context) {
        let view = host.glass
        // Switching material rebuilds the glass layer tree, so only do it on change.
        if context.coordinator.material != material {
            context.coordinator.material = material
            PrivateGlass.apply(material, to: view)
            view.resetBaseline()
            view.reapplySoon()
        }
        if view.cornerRadius != cornerRadius {
            view.cornerRadius = cornerRadius
            view.reapplySoon()
        }
        view.castsShadow = castsShadow
        view.tuning = tuning
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var material: GlassMaterial?
    }
}

/// Glass that keeps a `GlassTuning` applied. AppKit recomputes the filter
/// whenever the material, appearance or on-screen state changes (e.g. each
/// time the lock-screen panel is shown), so the values are written back after
/// each of those, and on every layout pass.
final class TunedGlassView: NSGlassEffectView {
    var tuning: GlassTuning? {
        didSet { if tuning != oldValue { reapplySoon() } }
    }
    var castsShadow = true {
        didSet { if castsShadow != oldValue { reapplySoon() } }
    }

    private var windowObservers: [NSObjectProtocol] = []
    /// The material's own values for `.scaled` tuning, and what was last
    /// written over them: a value that no longer matches what was written
    /// means AppKit recomputed it, and it becomes the new baseline.
    private var baseline: [String: Double] = [:]
    private var written: [String: Double] = [:]

    /// The material changed: its own values are different now.
    func resetBaseline() {
        baseline = [:]
        written = [:]
        if let hookedLayer { GlassFilterHook.forget(hookedLayer) }
        hookedLayer = nil
    }

    private weak var hookedLayer: CALayer?

    override func layout() {
        super.layout()
        reapply()
    }

    /// A resize (e.g. the card going compact when the artwork becomes the
    /// wallpaper) makes AppKit swap in a fresh filter with stock values
    /// *after* `layout()` returns, so write them again once it has.
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { reapplySoon() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        reapplySoon()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        guard let window else { return }
        let names: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didChangeScreenNotification,
        ]
        for name in names {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reapplySoon() }
            })
        }
        reapplySoon()
    }

    /// A follow-up `reapply` is queued for the next turn of the run loop.
    private var reapplyIsQueued = false
    /// The last, late `reapply`, pushed back by each new call.
    private var trailingReapply: DispatchWorkItem?

    /// Now, and again once AppKit has finished its own pass. Coalesced: the
    /// card's resize calls this every frame of its spring, and each call
    /// used to queue two more passes of its own.
    func reapplySoon() {
        reapply()
        if !reapplyIsQueued {
            reapplyIsQueued = true
            DispatchQueue.main.async { [weak self] in
                self?.reapplyIsQueued = false
                self?.reapply()
            }
        }
        trailingReapply?.cancel()
        let trailing = DispatchWorkItem { [weak self] in self?.reapply() }
        trailingReapply = trailing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: trailing)
    }

    private func reapply() {
        guard let tuning, bounds.height > 0,
              let root = layer, let backdrop = Self.glassBackdrop(in: root) else { return }
        let height = Double(bounds.height)
        var values: [(String, GlassTuning.Value)] = [
            ("inputInnerRefractionHeight", tuning.lensHeight),
            ("inputInnerRefractionAmount", tuning.lensAmount),
        ]
        if let outer = tuning.outerLens {
            values.append(("inputOuterRefractionHeight", .scaled(outer)))
            values.append(("inputOuterRefractionAmount", .scaled(outer)))
        }
        // A soft drop shadow lifts the card off the wallpaper (the material
        // draws it outside the shape only, so the glass stays clear). The ring
        // shadow reads as a dark border, so it stays off.
        values.append(("inputShadowOpacity", .absolute(castsShadow ? GlassTuning.shadowOpacity : 0)))
        values.append(("inputShadowRadius", .absolute(GlassTuning.shadowRadius)))
        values.append(("inputRingShadowOpacity", .absolute(0)))
        values.append(("inputSDRShadowOpacity", .absolute(0)))
        // The rim highlight is drawn offset just outside the shape (-1), which
        // traces a hard dark hairline around the card. Centred on the edge it
        // lights the rim without any outline.
        values.append(("inputKeyFillHighlightEffectOffset", .absolute(0)))
        if let white = tuning.faceWhite {
            values.append(("inputFaceColorMatrixWhite", .absolute(white)))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (key, value) in values {
            let path = "filters.glassBackground.\(key)"
            guard let current = (backdrop.value(forKeyPath: path) as? NSNumber)?.doubleValue else { continue }
            let target: Double
            switch value {
            case let .fraction(f):
                target = f * height
            case let .absolute(v):
                target = v
            case let .scaled(factor):
                if written[key].map({ abs($0 - current) > 0.001 }) ?? true {
                    baseline[key] = current
                }
                target = (baseline[key] ?? current) * factor
            }
            if abs(current - target) > 0.001 {
                backdrop.setValue(NSNumber(value: target), forKeyPath: path)
            }
            written[key] = target
        }
        CATransaction.commit()
        // AppKit rebuilds the filter on every resize (each frame of the card's
        // compact/expanded animation) with stock values, and that frame would
        // render before any `reapply` could catch it. The hook writes these
        // values into each new filter before it reaches the layer.
        GlassFilterHook.register(backdrop, values: written)
        hookedLayer = backdrop
    }

    private static func glassBackdrop(in layer: CALayer) -> CALayer? {
        if layer.filters?.contains(where: { ($0 as? NSObject)?.value(forKey: "name") as? String == "glassBackground" }) == true {
            return layer
        }
        for sublayer in layer.sublayers ?? [] {
            if let found = glassBackdrop(in: sublayer) { return found }
        }
        return nil
    }
}

// MARK: - Resizing

/// Holds the glass and keeps it from being resized on every frame of an
/// animated resize (the card going compact when the artwork becomes the
/// wallpaper, and back).
///
/// AppKit rebuilds the glass's whole filter on every resize, and the card's
/// spring resized it on every frame: a brand-new filter each frame, with the
/// tuning written back over it (see `GlassFilterHook`). Behind a face the
/// churn didn't show, but through the clear Liquid lens the whole move
/// stuttered. Instead the glass keeps its size and is scaled to fit, and is
/// only rebuilt at its real size when the scale has drifted past
/// `tolerance` (a handful of times per resize) and once it settles. Scaling
/// the glass is the same as resizing it for a lens tuned as a fraction of
/// the height; only the corners squash, by at most `tolerance` (≈½pt).
final class GlassHostView: NSView {
    let glass = TunedGlassView()

    /// How far the glass may be stretched before it's rebuilt at size.
    private static let tolerance: CGFloat = 0.02
    /// No resize for this long: the move is over, rebuild at the exact size.
    private static let settleDelay: TimeInterval = 0.12
    private var settle: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizesSubviews = false
        addSubview(glass)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fit()
    }

    override func layout() {
        super.layout()
        fit()
    }

    private func fit() {
        let target = bounds.size
        let current = glass.frame.size
        guard target.width > 0, target.height > 0 else { return }
        guard current != target else {
            setScale(1, 1)
            return
        }
        let sx = current.width > 0 ? target.width / current.width : 0
        let sy = current.height > 0 ? target.height / current.height : 0
        if abs(sx - 1) > Self.tolerance || abs(sy - 1) > Self.tolerance {
            rebuild()
        } else {
            setScale(sx, sy)
        }
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuild() }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
    }

    /// The glass at the host's exact size, unscaled.
    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if glass.frame != bounds { glass.frame = bounds }
        setScale(1, 1)
        CATransaction.commit()
    }

    /// Stretches the glass (which sits at the origin) to `sx`×`sy` of its
    /// size, about the origin, whatever the layer's anchor point.
    private func setScale(_ sx: CGFloat, _ sy: CGFloat) {
        guard let layer else { return }
        let transform: CATransform3D
        if sx == 1, sy == 1 {
            transform = CATransform3DIdentity
        } else {
            // A sublayer transform applies about the anchor point a: a point
            // p lands at a + M(p − a). For it to land at S·p, M(q) must be
            // S·q + (S − 1)·a: scale, then shift.
            let ax = layer.bounds.minX + layer.anchorPoint.x * layer.bounds.width
            let ay = layer.bounds.minY + layer.anchorPoint.y * layer.bounds.height
            transform = CATransform3DConcat(
                CATransform3DMakeScale(sx, sy, 1),
                CATransform3DMakeTranslation((sx - 1) * ax, (sy - 1) * ay, 0)
            )
        }
        if !CATransform3DEqualToTransform(layer.sublayerTransform, transform) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = transform
            CATransaction.commit()
        }
    }
}

// MARK: - Runtime bridge

enum PrivateGlass {
    private typealias IntegerSetter = @convention(c) (AnyObject, Selector, Int) -> Void
    private typealias ObjectSetter = @convention(c) (AnyObject, Selector, AnyObject?) -> Void

    static func apply(_ material: GlassMaterial, to view: NSView) {
        if let (sel, imp) = setter(named: "set_variant:", on: view, argument: { $0 == "q" || $0 == "Q" }) {
            unsafeBitCast(imp, to: IntegerSetter.self)(view, sel, material.variant)
        }
        // "default" rather than nil, so switching away from a subvariant resets it.
        if let (sel, imp) = setter(named: "set_subvariant:", on: view, argument: { $0 == "@" }) {
            unsafeBitCast(imp, to: ObjectSetter.self)(view, sel, (material.subvariant ?? "default") as NSString)
        }
    }

    /// A `(self, _cmd, arg) -> void` method whose argument encoding passes `argument`.
    private static func setter(named name: String, on object: AnyObject, argument accepts: (String) -> Bool) -> (Selector, IMP)? {
        let selector = NSSelectorFromString(name)
        guard let cls = object_getClass(object),
              let method = class_getInstanceMethod(cls, selector),
              method_getNumberOfArguments(method) == 3
        else { return nil }

        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard String(cString: returnType) == "v",
              let argType = method_copyArgumentType(method, 2)
        else { return nil }
        defer { free(argType) }
        guard accepts(String(cString: argType)) else { return nil }

        return (selector, method_getImplementation(method))
    }
}

// MARK: - Filter hook

/// Keeps a `TunedGlassView`'s values on its glass filter across AppKit's
/// rebuilds. AppKit replaces the backdrop layer's whole `filters` array on
/// every resize; `CABackdropLayer.setFilters:` is wrapped once so a
/// registered layer's values are written into the incoming
/// `glassBackground` filter in the same transaction, before it renders.
/// Unregistered layers pass straight through.
nonisolated enum GlassFilterHook {
    private nonisolated(unsafe) static let table = NSMapTable<CALayer, NSDictionary>.weakToStrongObjects()
    private nonisolated(unsafe) static var installed = false

    static func register(_ layer: CALayer, values: [String: Double]) {
        install()
        table.setObject(values as NSDictionary, forKey: layer)
    }

    static func forget(_ layer: CALayer) {
        table.removeObject(forKey: layer)
    }

    private typealias Setter = @convention(c) (AnyObject, Selector, NSArray?) -> Void

    private static func install() {
        guard !installed else { return }
        installed = true
        let selector = NSSelectorFromString("setFilters:")
        guard let cls = NSClassFromString("CABackdropLayer"),
              let method = class_getInstanceMethod(cls, selector),
              let encoding = method_getTypeEncoding(method),
              String(cString: encoding).hasPrefix("v")
        else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let block: @convention(block) (AnyObject, NSArray?) -> Void = { object, filters in
            if let layer = object as? CALayer, let values = table.object(forKey: layer) as? [String: Double],
               let filters = filters as? [NSObject] {
                for filter in filters where filter.value(forKey: "name") as? String == "glassBackground" {
                    for (key, value) in values where filter.value(forKey: key) != nil {
                        filter.setValue(NSNumber(value: value), forKey: key)
                    }
                }
            }
            original(object, selector, filters)
        }
        let imp = imp_implementationWithBlock(block)
        // CABackdropLayer inherits CALayer's setter: add an override on the
        // subclass only, so plain layers are untouched.
        if !class_addMethod(cls, selector, imp, encoding) {
            method_setImplementation(method, imp)
        }
    }
}
