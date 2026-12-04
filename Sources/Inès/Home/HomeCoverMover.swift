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
//  see `HomeScreenController`). While it's dragged the window server moves
//  it, as it drags any window: glued to the pointer at the display's full
//  rate, whatever Inès's main thread is busy with (the title's marquee, the
//  level bars, the player's Metal artwork). Its shadow is a child window
//  (`HomeShadow`), which the window server carries along in the same
//  frame. Here we only follow the pointer to know how fast it was going
//  when let go.
//
//  Settling, and resizing when the cover's size changes in Settings, run
//  frame by frame off the display's refresh on one spring, so a resize
//  glides instead of jumping in steps.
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
    /// Its shadow, in a child window under it.
    var shadow: HomeShadow?
    /// The display's other widget, kept clear of.
    weak var partner: HomeCoverMover?

    private var screenFrame: CGRect = .zero
    private var visibleFrame: CGRect = .zero
    /// The size it's at, or resizing to.
    private var size: CGSize = .zero
    /// The size on screen this frame (differs from `size` while resizing).
    private var shownSize: CGSize = .zero
    private var sizeVelocity: CGSize = .zero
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
    private var isDragging: Bool { dragStartMouse != nil }

    /// It can be picked up: it's on the desktop, not fading out.
    var canDrag: Bool {
        switch widget {
        case .cover: model.isShown
        case .player: model.isShown && model.showsPlayer
        }
    }

    // MARK: - Layout

    /// The display's frames changed, or the cover's size did (or it's the
    /// first time): the window goes to its spot. A new size on the same
    /// display, with the window up, glides there; anything else is placed
    /// at once.
    func place(screen: CGRect, visible: CGRect) {
        let sameScreen = screen == screenFrame && visible == visibleFrame
        screenFrame = screen
        visibleFrame = visible
        let newSize = widget.size(on: screen.size)
        let resizing = newSize != size
        size = newSize

        if resizing, sameScreen, panel.isVisible, shownSize != .zero {
            // Resized from Settings: spring to the new size in its spot (or
            // under the pointer, mid-drag, where only the size changes).
            if isDragging {
                apply(origin: position, size: newSize)
            } else {
                settle(to: origin(for: spot), velocity: velocity)
            }
            return
        }
        guard !isMoving || !sameScreen else { return }
        if !sameScreen, isMoving { cancelMoves() }
        sizeVelocity = .zero
        apply(origin: origin(for: spot), size: newSize)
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

    /// Puts the window (and its shadow) at `origin`, `size` big, snapped
    /// to the display's pixels.
    private func apply(origin: CGPoint, size newSize: CGSize) {
        let scale = panel.backingScaleFactor > 0 ? panel.backingScaleFactor : 2
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        position = origin
        shownSize = newSize
        let frame = CGRect(x: snap(origin.x), y: snap(origin.y), width: snap(newSize.width), height: snap(newSize.height))
        if panel.frame.size != frame.size {
            panel.setFrame(frame, display: true)
        } else if panel.frame.origin != frame.origin {
            panel.setFrameOrigin(frame.origin)
        }
        // The child follows a move on its own; set it anyway, so a resize
        // (and the very first placing) lands it exactly.
        shadow?.place(widgetFrame: frame)
    }

    private func move(to origin: CGPoint) {
        apply(origin: origin, size: shownSize == .zero ? size : shownSize)
    }

    private func setHovered(_ hovering: Bool) {
        switch widget {
        case .cover: if model.isHovered != hovering { model.isHovered = hovering }
        case .player: if model.playerHovered != hovering { model.playerHovered = hovering }
        }
    }

    // MARK: - Dragging

    /// The window server has started dragging the window (see
    /// `HomeScreenPanel`). From here until it's let go, the display link
    /// only watches the pointer, for the speed it's let go at.
    func dragBegan() {
        guard dragStartMouse == nil else { return }
        let mouse = NSEvent.mouseLocation
        stopSettling()
        velocity = .zero
        dragStartMouse = mouse
        // Picked up mid-settle: from where it is on screen right now.
        dragStartOrigin = panel.frame.origin
        position = dragStartOrigin
        dragStartSpot = spot
        samples = [(ProcessInfo.processInfo.systemUptime, mouse)]
        startLink()
    }

    /// One frame of a drag: where the window server has the window now (it
    /// keeps it under the pointer), and the pointer, for the fling.
    private func followPointer() {
        guard let start = dragStartMouse else { return }
        let mouse = NSEvent.mouseLocation
        position = CGPoint(x: dragStartOrigin.x + mouse.x - start.x, y: dragStartOrigin.y + mouse.y - start.y)
        let now = ProcessInfo.processInfo.systemUptime
        if samples.last?.point != mouse { samples.append((now, mouse)) }
        samples.removeAll { now - $0.time > 0.1 }
    }

    /// Let go: off to the nearest spot, the way it was going.
    func dragEnded() {
        guard dragStartMouse != nil else { return }
        // Where the window server left it: it keeps the window at a fixed
        // offset from the pointer, so that's the pointer's travel (AppKit's
        // own frame can still be a beat behind at this point).
        followPointer()
        dragStartMouse = nil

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

    /// A move in progress is dropped (the display changed under it).
    private func cancelMoves() {
        dragStartMouse = nil
        samples = []
        stopSettling()
        velocity = .zero
    }

    /// Back to where it starts out (Settings' "Reset positions").
    func returnHome() {
        if isDragging { return }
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
        // It's in someone's hand: they decide where it goes.
        if isDragging { return }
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
        if isDragging {
            followPointer()
            // Let go outside any of our windows: the mouse-up never came.
            if NSEvent.pressedMouseButtons & 1 == 0 { dragEnded() }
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
        // Origin and size on the same spring: a widget resizing in a spot
        // stays anchored to it the whole way.
        var p = position, v = velocity
        var s = shownSize, sv = sizeVelocity
        for _ in 0..<steps {
            func step(_ x: inout CGFloat, _ vel: inout CGFloat, to goal: CGFloat) {
                let a = -stiffness * Double(x - goal) - damping * Double(vel)
                vel += CGFloat(a * dt)
                x += vel * CGFloat(dt)
            }
            step(&p.x, &v.x, to: target.x)
            step(&p.y, &v.y, to: target.y)
            step(&s.width, &sv.width, to: size.width)
            step(&s.height, &sv.height, to: size.height)
        }
        velocity = v
        sizeVelocity = sv

        let settled = distance(p, target) < 0.25 && hypot(v.x, v.y) < 4
            && abs(s.width - size.width) < 0.25 && abs(s.height - size.height) < 0.25
            && hypot(sv.width, sv.height) < 4
        if settled {
            apply(origin: target, size: size)
            velocity = .zero
            sizeVelocity = .zero
            stopSettling()
            // The window may have left the pointer behind.
            setHovered(panel.frame.contains(NSEvent.mouseLocation))
        } else {
            apply(origin: p, size: s)
        }
    }
}
