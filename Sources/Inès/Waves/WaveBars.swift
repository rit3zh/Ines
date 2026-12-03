//
//  WaveBars.swift
//  Inès
//
//  The card's six level bars, after apple-like-waves' CapsuleSpectrumHostView
//  (inspo/apple-like-waves, MIT): one CALayer capsule per band, each riding
//  a critically-tuned spring toward its band's level, a touch wider the
//  taller it gets. Pausing swaps in the softer pause spring and the bars
//  sink back into a row of dots; playing springs them up again.
//
//  The display link only runs while something moves.
//

import AppKit
import QuartzCore
import SwiftUI

struct WaveBars: NSViewRepresentable {
    var isPlaying: Bool
    /// The bars' window is actually on screen (the popover is open, the lock
    /// overlay is up): only then is the system audio listened to.
    var isLive: Bool = true
    var color: NSColor = .white.withAlphaComponent(0.7)
    var capsuleWidth: CGFloat = 2.6
    var capsuleSpacing: CGFloat = 1.55

    func makeNSView(context: Context) -> WaveBarsView {
        let view = WaveBarsView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: WaveBarsView, context: Context) {
        view.capsuleWidth = capsuleWidth
        view.capsuleSpacing = capsuleSpacing
        view.barColor = color
        view.isLive = isLive
        view.isPlaying = isPlaying
    }

    static func dismantleNSView(_ view: WaveBarsView, coordinator: ()) {
        view.teardown()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WaveBarsView, context: Context) -> CGSize? {
        let n = CGFloat(WaveSource.bandCount)
        let width = n * capsuleWidth * (1 + CGFloat(TuningProfile.default.spring.widthExpansion))
            + (n - 1) * capsuleSpacing
        return CGSize(width: width.rounded(.up), height: proposal.height ?? 16)
    }
}

final class WaveBarsView: NSView {
    var capsuleWidth: CGFloat = 2.6 { didSet { if capsuleWidth != oldValue { needsLayout = true } } }
    var capsuleSpacing: CGFloat = 1.55 { didSet { if capsuleSpacing != oldValue { needsLayout = true } } }
    var barColor: NSColor = .white {
        didSet { if barColor != oldValue { applyColor(animated: true) } }
    }

    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            follower.solver = isPlaying ? Self.playSolver : Self.pauseSolver
            updateAudioInterest()
            wake()
        }
    }

    var isLive = true {
        didSet {
            guard isLive != oldValue else { return }
            updateAudioInterest()
            wake()
        }
    }

    private static let profile = TuningProfile.default
    /// Snappier and a little bouncier than the stock 0.325 s / 0.83: at 16pt
    /// tall the stock spring smooths the beats away.
    private static let playSolver = CapsuleSpringSolver.fromDuration(0.2, dampingFraction: 0.66)
    private static let pauseSolver = CapsuleSpringSolver.fromDuration(
        profile.spring.pauseDuration, dampingFraction: profile.spring.pauseDamping
    )

    private let follower = CapsuleSpringFollower(count: WaveSource.bandCount, solver: WaveBarsView.pauseSolver)
    private var capsules: [CALayer] = []
    private var metrics: CapsuleMetrics?
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var wantsAudio = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        capsules = (0..<WaveSource.bandCount).map { _ in
            let capsule = CALayer()
            capsule.actions = ["bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull(), "backgroundColor": NSNull()]
            layer?.addSublayer(capsule)
            return capsule
        }
        applyColor()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        refreshMetrics()
        render()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            link?.invalidate()
            link = nil
        }
        updateAudioInterest()
        wake()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        capsules.forEach { $0.contentsScale = scale }
    }

    func teardown() {
        link?.invalidate()
        link = nil
        if wantsAudio { WaveSource.shared.setWantsAudio(false, for: self) }
        wantsAudio = false
    }

    // MARK: Drawing

    /// Animated, the bars fade to the new colour along with the type around
    /// them (`InkModifier.animation`).
    private func applyColor(animated: Bool = false) {
        let color = barColor.cgColor
        for capsule in capsules {
            if animated, window != nil, let from = capsule.presentation()?.backgroundColor ?? capsule.backgroundColor {
                let fade = CABasicAnimation(keyPath: "backgroundColor")
                fade.fromValue = from
                fade.toValue = color
                fade.duration = 0.7
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                capsule.add(fade, forKey: "ink")
            }
            capsule.backgroundColor = color
        }
    }

    private func refreshMetrics() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        metrics = CapsuleMetrics.centered(
            bounds: bounds,
            count: WaveSource.bandCount,
            capsuleWidth: capsuleWidth,
            capsuleSpacing: capsuleSpacing,
            maxHeightRatio: 1,
            widthExpansion: CGFloat(Self.profile.spring.widthExpansion)
        )
    }

    private func render() {
        guard let metrics else { return }
        let positions = follower.positions
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, capsule) in capsules.enumerated() {
            let f = metrics.frame(for: i, normalizedHeight: CGFloat(positions[i]))
            capsule.position = CGPoint(x: f.midX, y: f.midY)
            capsule.bounds = CGRect(origin: .zero, size: f.size)
            capsule.cornerRadius = f.width / 2
        }
        CATransaction.commit()
    }

    // MARK: Motion

    private var isAnimating: Bool { isPlaying && isLive && window != nil }

    private func updateAudioInterest() {
        let wants = isAnimating
        guard wants != wantsAudio else { return }
        wantsAudio = wants
        WaveSource.shared.setWantsAudio(wants, for: self)
    }

    private func wake() {
        guard window != nil else { return }
        if link == nil {
            let link = displayLink(target: WaveBarsLinkTarget(self), selector: #selector(WaveBarsLinkTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        link?.isPaused = false
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick > 0 ? min(0.1, now - lastTick) : 1.0 / 60
        lastTick = now

        let targets = isAnimating
            ? WaveSource.shared.targets(at: link.targetTimestamp)
            : [Double](repeating: 0, count: WaveSource.bandCount)
        follower.step(targets: targets, dt: dt)
        render()

        if !isAnimating, follower.isSettled(targets: targets) {
            link.isPaused = true
            lastTick = 0
        }
    }
}

/// The display link retains its target; this holds the view weakly.
private final class WaveBarsLinkTarget: NSObject {
    weak var view: WaveBarsView?

    init(_ view: WaveBarsView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        view?.tick(link)
    }
}
