//
//  HomeShadowView.swift
//  Inès
//
//  The shadows of the desktop cover and the sticky player.
//
//  Each is drawn in a window of its own, a little larger than the widget,
//  attached under the widget's window as a child window. The window server
//  moves a child with its parent in the same frame, so the shadow stays
//  glued to the widget however it moves: dragged (the window server drags
//  the widget, see `HomeCoverMover`), springing to a spot, or resizing.
//  Earlier the shadows were layers in the gradient's window, moved by hand
//  after the widget, and on a fast drag they could land a frame behind.
//
//  The shadow's window never takes the mouse, so the widget's window stays
//  exactly the widget and clicks around it reach the desktop.
//
//  The plate is only shadow: no fill, and masked to outside the widget's
//  shape, so nothing of it ever shows through the widget.
//

import AppKit
import Observation
import QuartzCore

final class HomeShadow {
    let widget: HomeWidget
    /// The shadow's window: a child of the widget's, just below it.
    let panel: NSPanel
    private let model: HomeOverlayModel
    private let plate = CALayer()
    private let cutout = CAShapeLayer()
    private var isShown = false
    /// The widget size the plate is shaped for.
    private var shapedSize: CGSize = .zero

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
        /// How far past the widget the shadow can reach (blur and drop):
        /// the shadow window's margin around the widget.
        static let reach: CGFloat = radius * 2 + drop + 8
    }

    init(widget: HomeWidget, model: HomeOverlayModel) {
        self.widget = widget
        self.model = model

        panel = HomeShadowPanel(
            contentRect: CGRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]

        let view = NSView()
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        panel.contentView = view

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
        plate.actions = ["position": NSNull(), "bounds": NSNull(), "shadowPath": NSNull(),
                         "cornerRadius": NSNull(), "opacity": NSNull(), "transform": NSNull()]
        // Everything but the widget's own shape.
        cutout.fillRule = .evenOdd
        cutout.fillColor = NSColor.black.cgColor
        cutout.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "frame": NSNull()]
        plate.mask = cutout
        view.layer?.addSublayer(plate)

        track()
    }

    /// Hangs the shadow under the widget's window: from now on it moves,
    /// shows, hides and changes level with it.
    func attach(to widgetPanel: NSWindow) {
        widgetPanel.addChildWindow(panel, ordered: .below)
    }

    /// The shadow's window for a widget at `frame` (AppKit screen space).
    static func frame(around frame: CGRect) -> CGRect {
        frame.insetBy(dx: -Look.reach, dy: -Look.reach)
    }

    /// Fits the shadow to the widget at `frame` (AppKit screen space).
    func place(widgetFrame frame: CGRect) {
        let outer = Self.frame(around: frame)
        if panel.frame != outer { panel.setFrame(outer, display: false) }
        guard frame.size != shapedSize else { return }
        shapedSize = frame.size

        let reach = Look.reach
        let rect = CGRect(origin: CGPoint(x: reach, y: reach), size: frame.size)
            .insetBy(dx: Look.inset, dy: Look.inset)
        let radius = max(widget.cornerRadius(for: frame.size) - Look.inset, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.bounds = CGRect(origin: .zero, size: rect.size)
        plate.position = CGPoint(x: rect.midX, y: rect.midY)
        plate.cornerRadius = radius
        plate.shadowPath = CGPath(roundedRect: plate.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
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
        CATransaction.commit()
    }

    // MARK: - Showing

    /// Follows the model: the cover's shadow is up with artwork mode, the
    /// player's too unless it's off or floating (its window casts its own).
    private func track() {
        let shown = withObservationTracking {
            switch widget {
            case .cover: model.isShown
            case .player: model.isShown && model.showsPlayer && !model.playerFloats
            }
        } onChange: {
            // Fires before the change lands; read the new values a beat later.
            Task { @MainActor [weak self] in self?.track() }
        }
        guard shown != isShown else { return }
        isShown = shown
        fade(shown: shown)
    }

    /// The widgets' own fade (`HomeOverlayView.showAnimation`): opacity and
    /// a touch of scale.
    private func fade(shown: Bool) {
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

/// Never takes focus or the pointer.
private final class HomeShadowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
