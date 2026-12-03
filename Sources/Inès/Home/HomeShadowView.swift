//
//  HomeShadowView.swift
//  Inès
//
//  The shadows of the desktop cover and the sticky player, drawn in the
//  gradient's window (below the desktop icons) so the widgets' own windows
//  are exactly the widget and never take a click meant for the desktop.
//
//  They're plain Core Animation layers, laid over the gradient's SwiftUI
//  view and moved directly by `HomeCoverMover` every frame of a drag or a
//  settle. Moving them through SwiftUI re-rendered the whole full-screen
//  gradient (with its 60 pt blur) on every mouse event, which is what made
//  dragging choppy; a layer with a fixed `shadowPath` costs next to nothing
//  to move.
//
//  The plates are only shadow: no fill, and masked to outside the widget's
//  shape. The widget's window and this one are composited separately, so
//  on a fast drag the shadow can land a frame behind the window; a filled
//  plate then showed as a black slab trailing the widget. Now all that can
//  trail is a soft edge of shadow, and each move is committed straight away
//  rather than at the end of the run loop, so the two land together.
//

import AppKit
import Observation
import QuartzCore

final class HomeShadowView: NSView {
    private let model: HomeOverlayModel
    private let coverPlate = CALayer()
    private let playerPlate = CALayer()
    private var coverShown = false
    private var playerShown = false

    private enum Look {
        // Canapé's: tight, and dropped a little.
        static let opacity: Float = 0.35
        static let radius: CGFloat = 20
        static let drop: CGFloat = 10
        /// The plate sits just inside the widget, so none of it shows at
        /// the widget's rounded corners.
        static let inset: CGFloat = 2
        /// Hidden, it shrinks a touch, as the widget does.
        static let hiddenScale: CGFloat = 0.96
        /// How far past the widget the shadow can reach (blur and drop).
        static let reach: CGFloat = radius * 2 + drop + 8
    }

    private let coverCutout = CAShapeLayer()
    private let playerCutout = CAShapeLayer()

    init(model: HomeOverlayModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for (plate, cutout) in [(coverPlate, coverCutout), (playerPlate, playerCutout)] {
            // Shadow only: drawn off `shadowPath`, with nothing filled in.
            plate.backgroundColor = nil
            plate.cornerCurve = .continuous
            plate.shadowColor = NSColor.black.cgColor
            plate.shadowOpacity = Look.opacity
            plate.shadowRadius = Look.radius
            // Layer space is bottom-up here: a drop is a negative offset.
            plate.shadowOffset = CGSize(width: 0, height: -Look.drop)
            plate.opacity = 0
            plate.transform = CATransform3DMakeScale(Look.hiddenScale, Look.hiddenScale, 1)
            // Nothing moves on its own: the mover drives every frame.
            plate.actions = ["position": NSNull(), "bounds": NSNull(), "shadowPath": NSNull(),
                             "cornerRadius": NSNull(), "opacity": NSNull(), "transform": NSNull()]
            // Everything but the widget's own shape: the shadow never shows
            // through where the widget is (or where it was a frame ago).
            cutout.fillRule = .evenOdd
            cutout.fillColor = NSColor.black.cgColor
            cutout.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "frame": NSNull()]
            plate.mask = cutout
            plate.isHidden = true
            layer?.addSublayer(plate)
        }
        track()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Puts a widget's shadow under it. `frame` is the widget's window frame
    /// relative to the display's bottom-left corner (AppKit orientation).
    func place(_ widget: HomeWidget, frame: CGRect) {
        let plate = plate(for: widget)
        let rect = frame.insetBy(dx: Look.inset, dy: Look.inset)
        let radius = max(widget.cornerRadius(for: frame.size) - Look.inset, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if plate.bounds.size != rect.size || plate.cornerRadius != radius {
            plate.bounds = CGRect(origin: .zero, size: rect.size)
            plate.cornerRadius = radius
            plate.shadowPath = CGPath(
                roundedRect: plate.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil
            )
            let cutout = cutout(for: widget)
            let reach = Look.reach
            cutout.frame = plate.bounds.insetBy(dx: -reach, dy: -reach)
            let path = CGMutablePath()
            path.addRect(CGRect(origin: .zero, size: cutout.frame.size))
            // The widget itself, in the cutout's space.
            let widgetRadius = widget.cornerRadius(for: frame.size)
            path.addRoundedRect(
                in: CGRect(origin: .zero, size: frame.size).offsetBy(dx: reach - Look.inset, dy: reach - Look.inset),
                cornerWidth: widgetRadius, cornerHeight: widgetRadius
            )
            cutout.path = path
        }
        plate.position = CGPoint(x: rect.midX, y: rect.midY)
        plate.isHidden = false
        CATransaction.commit()
        // Off to the window server now, with the widget's window move.
        CATransaction.flush()
    }

    private func cutout(for widget: HomeWidget) -> CAShapeLayer {
        switch widget {
        case .cover: coverCutout
        case .player: playerCutout
        }
    }

    private func plate(for widget: HomeWidget) -> CALayer {
        switch widget {
        case .cover: coverPlate
        case .player: playerPlate
        }
    }

    // MARK: - Showing

    /// Follows the model: the cover's shadow is up with artwork mode, the
    /// player's too unless it's off or floating (its window casts its own).
    private func track() {
        let shown = withObservationTracking {
            (model.isShown, model.isShown && model.showsPlayer && !model.playerFloats)
        } onChange: {
            // Fires before the change lands; read the new values a beat later.
            Task { @MainActor [weak self] in self?.track() }
        }
        if shown.0 != coverShown {
            coverShown = shown.0
            fade(coverPlate, shown: shown.0)
        }
        if shown.1 != playerShown {
            playerShown = shown.1
            fade(playerPlate, shown: shown.1)
        }
    }

    /// The widgets' own fade (`HomeOverlayView.showAnimation`): opacity and
    /// a touch of scale.
    private func fade(_ plate: CALayer, shown: Bool) {
        let presented = plate.presentation()
        let fromOpacity = presented?.opacity ?? plate.opacity
        let fromTransform = presented?.transform ?? plate.transform
        let toOpacity: Float = shown ? 1 : 0
        let scale = shown ? 1 : Look.hiddenScale
        let toTransform = CATransform3DMakeScale(scale, scale, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.opacity = toOpacity
        plate.transform = toTransform
        CATransaction.commit()

        let timing = CAMediaTimingFunction(name: shown ? .easeOut : .easeInEaseOut)
        let duration = shown ? HomeOverlayView.showDuration : HomeOverlayView.hideDuration

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = fromOpacity
        opacity.toValue = toOpacity
        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: fromTransform)
        transform.toValue = NSValue(caTransform3D: toTransform)
        let group = CAAnimationGroup()
        group.animations = [opacity, transform]
        group.duration = duration
        group.timingFunction = timing
        plate.add(group, forKey: "fade")
    }
}
