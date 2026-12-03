//
//  WallpaperPlayer.swift
//  Inès
//
//  The animated wallpaper is decoded once, and every surface that shows it —
//  the desktop and the lock overlay — gets the very same frame.
//
//  Frames are pulled from an AVPlayerItemVideoOutput on every display refresh
//  and handed to each surface as plain layer contents (the decoder's
//  IOSurface, no copy). Not AVPlayerLayer: its video is composited by the
//  window server outside the window's own layer tree, so the glass's backdrop
//  couldn't sample it and refracted a stale frame; and several player layers
//  on one player don't reliably all update. Plain contents are ordinary
//  pixels in the window, so the glass bends the live video, in step with the
//  wallpaper around the card.
//

import AVFoundation
import AppKit
import SwiftUI

final class WallpaperPlayer {
    private let avPlayer = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private(set) var url: URL?

    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            applyRate()
            updateDisplayLink()
        }
    }

    /// Everything showing the video right now.
    private let surfaces = NSHashTable<AnyObject>.weakObjects()
    /// The newest frame, and the one before it: kept alive so the decoder
    /// doesn't reuse a buffer a surface may still be showing.
    private var frame: CVReadOnlyPixelBuffer?
    private var previousFrame: CVReadOnlyPixelBuffer?
    /// A frame is owed (just loaded, or a surface is waiting) even if paused.
    private var needsFrame = false

    private var displayLink: CADisplayLink?
    private lazy var linkTarget = DisplayLinkTarget(owner: self)
    private var screenObserver: NSObjectProtocol?

    private static let outputSettings: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]

    init() {
        avPlayer.isMuted = true
        avPlayer.allowsExternalPlayback = false
        // It's decoration: never keep the display (or the lock screen) awake.
        avPlayer.preventsDisplaySleepDuringVideoPlayback = false

        // The display link follows a screen; rebuild it when screens change.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.displayLink?.invalidate()
                self?.displayLink = nil
                self?.updateDisplayLink()
            }
        }
    }

    /// Loops `url` (a local file, so AVPlayerLooper can loop it gaplessly).
    func load(_ url: URL?) {
        guard url != self.url else { return }
        self.url = url
        looper?.disableLooping()
        looper = nil
        avPlayer.removeAllItems()
        frame = nil
        previousFrame = nil
        if let url {
            self.looper = AVPlayerLooper(player: avPlayer, templateItem: AVPlayerItem(url: url))
            attachOutputs()
            needsFrame = true
        }
        applyRate()
        updateDisplayLink()
    }

    // MARK: - Surfaces

    func attach(_ surface: VideoFrameSurface) {
        surfaces.add(surface)
        if let frame {
            surface.show(frame)
        } else {
            needsFrame = true
        }
        updateDisplayLink()
    }

    func detach(_ surface: VideoFrameSurface) {
        surfaces.remove(surface)
        updateDisplayLink()
    }

    // MARK: - Frames

    fileprivate func tick(_ link: CADisplayLink) {
        attachOutputs()
        guard let output = avPlayer.currentItem?.outputs.lazy.compactMap({ $0 as? AVPlayerItemVideoOutput }).first
        else { return }
        let time = output.itemTime(forHostTime: link.targetTimestamp)
        guard output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.pixelBufferAndDisplayTime(forItemTime: time).pixelBuffer
        else { return }
        previousFrame = frame
        frame = buffer
        for case let surface as VideoFrameSurface in surfaces.allObjects {
            surface.show(buffer)
        }
        if needsFrame {
            needsFrame = false
            updateDisplayLink()
        }
    }

    /// Every queued copy of the item needs its own video output, or it
    /// plays without handing out a single frame. AVPlayerLooper makes its
    /// copies lazily and keeps re-enqueuing them, so this runs each tick:
    /// cheap when they all have one already.
    private func attachOutputs() {
        for item in avPlayer.items() where !item.outputs.contains(where: { $0 is AVPlayerItemVideoOutput }) {
            item.add(AVPlayerItemVideoOutput(outputSettings: Self.outputSettings))
        }
    }

    /// Runs only while someone's watching and there's a frame to fetch.
    private func updateDisplayLink() {
        let shouldRun = !surfaces.allObjects.isEmpty && url != nil && (isPlaying || needsFrame)
        if shouldRun, displayLink == nil, let screen = NSScreen.screens.first {
            let link = screen.displayLink(target: linkTarget, selector: #selector(DisplayLinkTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        displayLink?.isPaused = !shouldRun
    }

    private func applyRate() {
        if isPlaying, url != nil {
            avPlayer.play()
        } else {
            avPlayer.pause()
        }
    }
}

/// The display link's target (it retains it; this holds the player weakly).
private final class DisplayLinkTarget: NSObject {
    weak var owner: WallpaperPlayer?

    init(owner: WallpaperPlayer) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        owner?.tick(link)
    }
}

/// Anything that shows the wallpaper player's frames (see `ArtworkCanvasView`).
protocol VideoFrameSurface: AnyObject {
    func show(_ buffer: CVReadOnlyPixelBuffer)
}
