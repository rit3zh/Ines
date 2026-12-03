//
//  MotionArtworkPlayer.swift
//  Inès
//
//  Apple Music's animated cover, looping silently behind the still one.
//

import AVFoundation
import SwiftUI

/// Plays `url` muted, on a loop, filling its frame. Calls `onReady` once the
/// first frame can be drawn, so the still cover can stay up until then.
struct MotionArtworkPlayer: NSViewRepresentable {
    let url: URL
    /// Paused (on the current frame) while false.
    var isPlaying: Bool
    var onReady: () -> Void

    func makeNSView(context: Context) -> LoopingVideoView {
        let view = LoopingVideoView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: LoopingVideoView, context: Context) {
        view.onReady = onReady
        view.load(url)
        view.isPlaying = isPlaying
    }

    static func dismantleNSView(_ view: LoopingVideoView, coordinator: ()) {
        view.stop()
    }
}

final class LoopingVideoView: NSView {
    var onReady: (() -> Void)?
    var isPlaying = false {
        didSet { if isPlaying != oldValue { applyRate() } }
    }

    private let player = AVPlayer()
    private var url: URL?
    private var endObserver: NSObjectProtocol?
    private var readyObservation: NSKeyValueObservation?

    private var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        player.isMuted = true
        player.allowsExternalPlayback = false
        // It's decoration: never keep the display (or the lock screen) awake.
        player.preventsDisplaySleepDuringVideoPlayback = false
        // Loop by seeking back at the end (AVPlayerLooper doesn't take HLS).
        player.actionAtItemEnd = .none

        if let playerLayer {
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
            readyObservation = Self.observeReady(playerLayer) { [weak self] in
                DispatchQueue.main.async { self?.onReady?() }
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        AVPlayerLayer()
    }

    /// Video never takes clicks; the cover underneath handles them.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func load(_ url: URL) {
        guard url != self.url else { return }
        self.url = url

        let item = AVPlayerItem(url: url)
        removeEndObserver()
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // actionAtItemEnd is .none, so the rate is kept and it plays on.
                self?.player.seek(to: .zero)
            }
        }
        player.replaceCurrentItem(with: item)
        applyRate()
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        removeEndObserver()
        readyObservation?.invalidate()
        readyObservation = nil
        url = nil
    }

    private func applyRate() {
        if isPlaying, player.currentItem != nil {
            player.play()
        } else {
            player.pause()
        }
    }

    private func removeEndObserver() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
    }

    /// KVO can call back on any thread; built outside the main actor so the
    /// handler isn't assumed to run on it.
    nonisolated private static func observeReady(
        _ layer: AVPlayerLayer,
        _ handler: @escaping @Sendable () -> Void
    ) -> NSKeyValueObservation {
        layer.observe(\.isReadyForDisplay, options: [.new]) { layer, _ in
            if layer.isReadyForDisplay { handler() }
        }
    }
}

// MARK: - Window visibility

/// Reports whether the window this sits in is actually on screen, so video can
/// stop while the menu bar window is closed (SwiftUI keeps its views alive).
struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.onChange = { isVisible = $0 }
        return view
    }

    func updateNSView(_ view: VisibilityView, context: Context) {
        view.onChange = { isVisible = $0 }
    }

    final class VisibilityView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if let window {
                observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                }
            }
            report()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func report() {
            let visible = window?.occlusionState.contains(.visible) ?? false
            // Not during a view update.
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }
    }
}
