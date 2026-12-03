//
//  WaveSource.swift
//  Inès
//
//  The card's level bars, driven the way apple-like-waves drives Apple's own
//  (see inspo/apple-like-waves): system audio → 2048-point FFT → six octave
//  bands with transient punch (`SpectrumAnalyzer`), auto-levelled and
//  contrast-stretched per band (`BandDynamics`). Every bar view on screen
//  reads the same analysis; it's stepped at most once per display frame.
//
//  The tap only runs while a bar view is on screen and the music plays, and
//  lingers a few seconds after, so pausing and resuming doesn't restart it.
//  When it hears nothing for a while although the player says it's playing
//  (no "System Audio Recording" permission, or the tap couldn't start), the
//  bars fall back to a gentle synthetic groove, so they never sit still
//  while music plays.
//

import Foundation
import QuartzCore

final class WaveSource {
    static let shared = WaveSource()
    nonisolated static let bandCount = 6

    /// The analysis, shared with the tap's queue.
    private let audio = AudioState()
    private var tap: SystemAudioTap?
    private var tapFailed = false
    private var clients = Set<ObjectIdentifier>()
    private var stopWork: DispatchWorkItem?

    private var lastStep: CFTimeInterval = 0
    private var latest = [Double](repeating: 0, count: WaveSource.bandCount)

    /// How long the tap may be silent before the synthetic groove takes over.
    private static let silenceGrace: CFTimeInterval = 1.2
    /// How long the tap keeps running once nobody needs it.
    private static let linger: TimeInterval = 4

    // MARK: Clients

    /// A bar view that's on screen with music playing wants live levels.
    func setWantsAudio(_ wants: Bool, for client: AnyObject) {
        let id = ObjectIdentifier(client)
        if wants {
            clients.insert(id)
            stopWork?.cancel()
            stopWork = nil
            startTap()
        } else if clients.remove(id) != nil, clients.isEmpty {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.clients.isEmpty else { return }
                self.stopTap()
            }
            stopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.linger, execute: work)
        }
    }

    // MARK: Levels

    /// Band targets in 0…1 for the frame at `time` (a display link timestamp).
    func targets(at time: CFTimeInterval) -> [Double] {
        if time - lastStep < 1.0 / 240 { return latest }
        let dt = lastStep > 0 ? min(0.1, max(0.001, time - lastStep)) : 1.0 / 60
        lastStep = time

        let now = CACurrentMediaTime()
        let hearing = tap != nil && now - audio.lastSoundAt < Self.silenceGrace
        if hearing {
            latest = audio.step(dt: dt).map(Double.init)
        } else {
            latest = Self.groove(at: now)
        }
        return latest
    }

    // MARK: Tap

    private func startTap() {
        guard tap == nil, !tapFailed else { return }
        let audio = audio
        let tap = SystemAudioTap { samples, rate in audio.push(samples, sampleRate: rate) }
        do {
            try tap.start()
            self.tap = tap
        } catch {
            tap.stop()
            // Don't keep retrying every frame; the next launch tries again.
            tapFailed = true
            NSLog("Inès: system audio tap unavailable (\(error)); level bars use the synthetic groove")
        }
    }

    private func stopTap() {
        tap?.stop()
        tap = nil
        audio.reset()
    }

    // MARK: Fallback

    /// Something that moves like music: a kick on the beat in the lows, a
    /// hat on the off-beats in the highs, slow detuned swells in between.
    private static func groove(at t: CFTimeInterval) -> [Double] {
        let beat = 0.48
        let kick = exp(-6 * (t.truncatingRemainder(dividingBy: beat) / beat))
        let hat = exp(-9 * ((t + beat / 2).truncatingRemainder(dividingBy: beat / 2) / (beat / 2)))
        func swell(_ i: Double, _ speed: Double) -> Double {
            0.5 + 0.5 * sin(t * speed + i * 1.7) * sin(t * speed * 0.37 + i * 2.3)
        }
        return [
            0.30 + 0.55 * kick,
            0.25 + 0.45 * kick + 0.15 * swell(1, 3.1),
            0.25 + 0.45 * swell(2, 4.3),
            0.20 + 0.50 * swell(3, 5.7),
            0.15 + 0.35 * swell(4, 6.9) + 0.20 * hat,
            0.10 + 0.30 * hat + 0.20 * swell(5, 8.3),
        ].map { min(1, max(0, $0)) }
    }
}

/// The analyzer behind a lock: samples arrive on the tap's queue, steps
/// happen on the main thread.
nonisolated private final class AudioState: @unchecked Sendable {
    private let lock = NSLock()
    private var analyzer: SpectrumAnalyzer?
    private var sampleRate: Double = 0
    private var _lastSoundAt: CFTimeInterval = 0

    var lastSoundAt: CFTimeInterval {
        lock.withLock { _lastSoundAt }
    }

    func push(_ samples: [Float], sampleRate rate: Double) {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        lock.withLock {
            if analyzer == nil || sampleRate != rate {
                sampleRate = rate
                let analyzer = SpectrumAnalyzer(bandCount: WaveSource.bandCount, sampleRate: rate)
                // Auto gain + contrast, so the bars use their full height at
                // any volume and on any master (see BandDynamics).
                analyzer.dynamics = BandDynamics(bandCount: WaveSource.bandCount)
                self.analyzer = analyzer
            }
            analyzer?.pushSamples(samples)
            // Digital silence is what a denied permission sounds like.
            if peak > 1e-4 { _lastSoundAt = CACurrentMediaTime() }
        }
    }

    func step(dt: Double) -> [Float] {
        lock.withLock {
            analyzer?.step(dt: dt) ?? [Float](repeating: 0, count: WaveSource.bandCount)
        }
    }

    func reset() {
        lock.withLock {
            analyzer?.reset()
            _lastSoundAt = 0
        }
    }
}
