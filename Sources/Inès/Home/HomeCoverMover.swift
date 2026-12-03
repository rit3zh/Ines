//
//  HomeCoverMover.swift
//  Inès
//
//  The desktop's cover and sticky player can be dragged anywhere, as
//  Canapé's cover can. Let go, one springs to the nearest of nine spots —
//  three across the top, three across the middle, three across the bottom —
//  carrying the speed it was flung with, so a flick towards a corner lands
//  in that corner. Each remembers its spot. They never come to rest on top
//  of each other: land one where the other is and the other glides over to
//  where the first came from.
//
//  The window itself moves (it's exactly the cover's or the card's size,
//  see `HomeScreenController`), driven frame by frame off the display's
//  refresh — while dragged as well as while settling: each frame reads the
//  pointer and puts the window under it, rather than moving on every mouse
//  event (which can come far faster than the screen draws). Its shadow in
//  the gradient window (`HomeShadowView`) is a bare layer that moves in the
//  same frame; nothing on the way re-renders SwiftUI.
//

import AppKit
import QuartzCore

/// Where a desktop widget can rest.
enum HomeCoverSpot: String, CaseIterable {
    case topLeading, top, topTrailing
    case leading, center, trailing
    case bottomLeading, bottom, bottomTrailing

    static func saved(for widget: HomeWidget) -> HomeCoverSpot {
        UserDefaults.standard.string(forKey: widget.spotKey).flatMap(HomeCoverSpot.init) ?? widget.defaultSpot
    }

    static func save(_ spot: HomeCoverSpot, for widget: HomeWidget) {
        UserDefaults.standard.set(spot.rawValue, forKey: widget.spotKey)
    }
}

/// Moves one display's cover or player window.
final class HomeCoverMover: NSObject {
    let widget: HomeWidget
    private let panel: NSPanel
    private let model: HomeOverlayModel
    /// Where its shadow is drawn, in the gradient window.
    weak var shadow: HomeShadowView?
    /// The display's other widget, kept clear of.
    weak var partner: HomeCoverMover?

    private var screenFrame: CGRect = .zero
    private var visibleFrame: CGRect = .zero
    private var size: CGSize = .zero
    private(set) var spot: HomeCoverSpot

    private enum Tuning {
        /// Clear of the screen's edges, the menu bar and the Dock.
        static let margin: CGFloat = 0.028
        /// How far ahead a fling is projected when picking where it lands
        /// (seconds of its release speed).
        static let projection: CGFloat = 0.2
        /// The settle: quick, with the slightest overshoot.
        static let response: Double = 0.5
        static let dampingRatio: Double = 0.78
    }

    // Dragging.
    private var dragStartMouse: CGPoint?
    private var lastMouse: CGPoint?
    private var dragStartOrigin: CGPoint = .zero
    private var dragStartSpot: HomeCoverSpot = .center
    private var samples: [(time: TimeInterval, point: CGPoint)] = []

    // Settling, in AppKit screen space (the window's origin).
    private var position: CGPoint = .zero
    private var velocity: CGPoint = .zero
    private var target: CGPoint = .zero
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval?

    init(panel: NSPanel, model: HomeOverlayModel, widget: HomeWidget) {
        self.panel = panel
        self.model = model
        self.widget = widget
        self.spot = HomeCoverSpot.saved(for: widget)
        super.init()
    }

    var isMoving: Bool { dragStartMouse != nil || link != nil }

    // MARK: - Layout

    /// The display's frames changed (or it's the first time): the window
    /// goes to its spot on it, unless it's in the middle of a move.
    func place(screen: CGRect, visible: CGRect) {
        screenFrame = screen
        visibleFrame = visible
        size = widget.size(on: screen.size)
        if panel.frame.size != size {
            panel.setContentSize(size)
        }
        guard !isMoving else { return }
        move(to: origin(for: spot))
    }

    /// The window's origin (bottom-left, AppKit screen space) at a spot.
    private func origin(for spot: HomeCoverSpot) -> CGPoint {
        let margin = (screenFrame.height * Tuning.margin).rounded()
        let home = widget.centeredRect(on: screenFrame.size)

        let leading = visibleFrame.minX + margin
        let middle = screenFrame.minX + home.minX
        let trailing = visibleFrame.maxX - margin - size.width
        let top = visibleFrame.maxY - margin - size.height
        let centre = screenFrame.maxY - home.maxY
        let bottom = visibleFrame.minY + margin

        switch spot {
        case .topLeading: return CGPoint(x: leading, y: top)
        case .top: return CGPoint(x: middle, y: top)
        case .topTrailing: return CGPoint(x: trailing, y: top)
        case .leading: return CGPoint(x: leading, y: centre)
        case .center: return CGPoint(x: middle, y: centre)
        case .trailing: return CGPoint(x: trailing, y: centre)
        case .bottomLeading: return CGPoint(x: leading, y: bottom)
        case .bottom: return CGPoint(x: middle, y: bottom)
        case .bottomTrailing: return CGPoint(x: trailing, y: bottom)
        }
    }

    /// The window's frame at a spot, AppKit screen space.
    func frame(at spot: HomeCoverSpot) -> CGRect {
        CGRect(origin: origin(for: spot), size: size)
    }

    /// Where it is now, or where it's settling to.
    private var restingFrame: CGRect {
        dragStartMouse != nil ? CGRect(origin: position, size: size) : frame(at: spot)
    }

    /// Moves the window, and its shadow with it.
    private func move(to origin: CGPoint) {
        position = origin
        // The shadow's layer change is committed first (it goes through the
        // render server), then the window moves: they reach the screen in
        // the same frame instead of the shadow trailing by one.
        shadow?.place(widget, frame: CGRect(
            x: origin.x - screenFrame.minX,
            y: origin.y - screenFrame.minY,
            width: size.width,
            height: size.height
        ))
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private func setHovered(_ hovering: Bool) {
        switch widget {
        case .cover: if model.isHovered != hovering { model.isHovered = hovering }
        case .player: if model.playerHovered != hovering { model.playerHovered = hovering }
        }
    }

    // MARK: - Dragging

    /// The pointer moved with the button down on the window. The first
    /// call picks the window up; from then on the display link keeps it
    /// under the pointer (see `followPointer`).
    func dragChanged() {
        guard dragStartMouse == nil else { return }
        let mouse = NSEvent.mouseLocation
        velocity = .zero
        dragStartMouse = mouse
        lastMouse = nil
        // Picked up mid-settle: from where it is on screen right now.
        dragStartOrigin = position
        dragStartSpot = spot
        samples = []
        followPointer()
        startLink()
    }

    /// One frame of a drag: the window goes where the pointer is now.
    private func followPointer() {
        guard let start = dragStartMouse else { return }
        let mouse = NSEvent.mouseLocation
        guard mouse != lastMouse else { return }
        lastMouse = mouse
        move(to: CGPoint(x: dragStartOrigin.x + mouse.x - start.x, y: dragStartOrigin.y + mouse.y - start.y))

        let now = ProcessInfo.processInfo.systemUptime
        samples.append((now, mouse))
        samples.removeAll { now - $0.time > 0.1 }
    }

    /// Let go: off to the nearest spot, the way it was going.
    func dragEnded() {
        guard dragStartMouse != nil else { return }
        followPointer()
        dragStartMouse = nil
        lastMouse = nil

        var release = CGPoint.zero
        if let first = samples.first, let last = samples.last, last.time - first.time > 0.008 {
            let dt = last.time - first.time
            release = CGPoint(x: (last.point.x - first.point.x) / dt, y: (last.point.y - first.point.y) / dt)
        }
        // Released after stopping: no fling.
        if let last = samples.last, ProcessInfo.processInfo.systemUptime - last.time > 0.06 {
            release = .zero
        }
        samples = []

        let projected = CGPoint(
            x: position.x + release.x * Tuning.projection,
            y: position.y + release.y * Tuning.projection
        )
        let nearest = HomeCoverSpot.allCases.min { a, b in
            distance(origin(for: a), projected) < distance(origin(for: b), projected)
        } ?? spot
        spot = nearest
        HomeCoverSpot.save(nearest, for: widget)
        settle(to: origin(for: nearest), velocity: release)
        partner?.makeRoom(for: frame(at: nearest), vacated: dragStartSpot)
    }

    /// Back to where it starts out (Settings' "Reset positions").
    func returnHome() {
        if dragStartMouse != nil { dragStartMouse = nil; samples = [] }
        spot = widget.defaultSpot
        HomeCoverSpot.save(spot, for: widget)
        if panel.isVisible {
            settle(to: origin(for: spot), velocity: .zero)
        } else {
            stopSettling()
            move(to: origin(for: spot))
        }
    }

    /// The other widget landed on this one: it glides off to the spot the
    /// other came from, or failing that the nearest one clear of it.
    func makeRoom(for occupied: CGRect, vacated: HomeCoverSpot) {
        let clearance: CGFloat = -8
        guard restingFrame.insetBy(dx: clearance, dy: clearance).intersects(occupied) else { return }
        let here = frame(at: spot).origin
        let candidates = [vacated] + HomeCoverSpot.allCases.sorted {
            distance(origin(for: $0), here) < distance(origin(for: $1), here)
        }
        guard let free = candidates.first(where: { !frame(at: $0).insetBy(dx: clearance, dy: clearance).intersects(occupied) })
        else { return }
        if dragStartMouse != nil { dragStartMouse = nil; samples = [] }
        spot = free
        HomeCoverSpot.save(free, for: widget)
        settle(to: origin(for: free), velocity: velocity)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: - Spring

    private func settle(to target: CGPoint, velocity: CGPoint) {
        self.target = target
        self.velocity = velocity
        lastTick = nil
        startLink()
    }

    /// Frame by frame off the refresh of the display the window is on.
    private func startLink() {
        guard link == nil, let view = panel.contentView else { return }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        // Allow ProMotion displays their full rate.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopSettling() {
        link?.invalidate()
        link = nil
        lastTick = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        if dragStartMouse != nil {
            followPointer()
            return
        }
        let now = link.timestamp
        let elapsed = min(lastTick.map { now - $0 } ?? (1.0 / 120), 1.0 / 30)
        lastTick = now

        let stiffness = pow(2 * .pi / Tuning.response, 2)
        let damping = 4 * .pi * Tuning.dampingRatio / Tuning.response
        // Small fixed steps keep the spring stable whatever the refresh rate.
        let steps = max(1, Int((elapsed / (1.0 / 480)).rounded(.up)))
        let dt = elapsed / Double(steps)
        var p = position, v = velocity
        for _ in 0..<steps {
            let ax = -stiffness * Double(p.x - target.x) - damping * Double(v.x)
            let ay = -stiffness * Double(p.y - target.y) - damping * Double(v.y)
            v.x += CGFloat(ax * dt)
            v.y += CGFloat(ay * dt)
            p.x += v.x * CGFloat(dt)
            p.y += v.y * CGFloat(dt)
        }
        velocity = v

        if distance(p, target) < 0.25, hypot(v.x, v.y) < 4 {
            move(to: target)
            velocity = .zero
            stopSettling()
            // The window may have left the pointer behind.
            setHovered(panel.frame.contains(NSEvent.mouseLocation))
        } else {
            move(to: p)
        }
    }
}
