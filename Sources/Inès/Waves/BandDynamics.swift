//
//  BandDynamics.swift
//  Inès
//
//  Puts life into the level bars whatever the song or the volume. The stock
//  analyzer maps band energy to height with fixed gains, so a quiet player
//  leaves the bars crawling along the bottom and a loud, compressed master
//  pins them near the top where they barely twitch. This sits on either side
//  of the analyzer's chain:
//
//  • `level` (before the chain): per-band auto gain. Each band remembers its
//    recent peak (instant attack, slow release) and is scaled so that peak
//    lands just under the top. The gain drops fast and recovers slowly, so a
//    sudden hit doesn't clip and a quiet intro still moves.
//  • `expand` (after the chain): contrast. A per-band floor follows the
//    band's dips (falling fast, rising slowly) and part of it is carved
//    away, so the bars sink between beats instead of hovering at one height.
//

import Foundation

nonisolated final class BandDynamics: @unchecked Sendable {
    struct Settings {
        /// How long a band's loudest recent moment keeps setting its scale.
        var peakRelease = 2.2
        /// Gain eases down this fast when the music gets louder…
        var gainAttack = 0.04
        /// …and back up this slowly when it gets quieter.
        var gainRelease = 0.9
        /// Where a band's recent peak lands, before the chain's curve.
        var headroom = 0.96
        var minBoost = 0.2
        /// Caps how far a near-silent band is lifted, so hiss stays small.
        var maxBoost = 9.0
        /// The contrast floor drops to a dip this fast…
        var floorFall = 0.07
        /// …and climbs back toward a sustained level this slowly.
        var floorRise = 0.9
        /// How much of the floor is carved away (0 = no contrast).
        var floorDepth = 0.85
    }

    let settings: Settings
    private var peak: [Double]
    private var boost: [Double]
    private var floor: [Double]

    init(bandCount: Int, settings: Settings = Settings()) {
        self.settings = settings
        peak = [Double](repeating: 0, count: bandCount)
        boost = [Double](repeating: 1, count: bandCount)
        floor = [Double](repeating: 0, count: bandCount)
    }

    /// Scales raw band energies (`acc`) so each band's recent peak reaches
    /// `headroom` once the chain applies its per-band `chainGains`.
    func level(_ acc: inout [Double], chainGains: [Double], dt: Double) {
        let s = settings
        let decay = exp(-dt / s.peakRelease)
        let down = 1 - exp(-dt / s.gainAttack)
        let up = 1 - exp(-dt / s.gainRelease)
        for i in 0..<min(acc.count, peak.count, chainGains.count) {
            let seen = max(0, acc[i] * chainGains[i])
            peak[i] = max(seen, peak[i] * decay)
            let wanted = peak[i] > 1e-9 ? min(s.maxBoost, max(s.minBoost, s.headroom / peak[i])) : s.maxBoost
            boost[i] += (wanted - boost[i]) * (wanted < boost[i] ? down : up)
            acc[i] *= boost[i]
        }
    }

    /// Stretches the chain's 0…1 output so dips read as dips.
    func expand(_ values: [Float], dt: Double) -> [Float] {
        let s = settings
        let fall = 1 - exp(-dt / s.floorFall)
        let rise = 1 - exp(-dt / s.floorRise)
        var out = values
        for i in 0..<min(values.count, floor.count) {
            let v = Double(values[i])
            floor[i] += (v - floor[i]) * (v < floor[i] ? fall : rise)
            let carved = floor[i] * s.floorDepth
            let stretched = (v - carved) / max(0.05, 1 - carved)
            out[i] = Float(min(1, max(0, stretched)))
        }
        return out
    }

    func reset() {
        peak = peak.map { _ in 0 }
        boost = boost.map { _ in 1 }
        floor = floor.map { _ in 0 }
    }
}
