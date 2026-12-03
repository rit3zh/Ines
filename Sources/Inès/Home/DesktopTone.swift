//
//  DesktopTone.swift
//  Inès
//
//  The lock screen's light-artwork logic (`BackdropTone`), for the desktop's
//  widgets: over a light cover (a white sleeve, a pencil drawing on paper)
//  the bare cover's title and the sticky player's song, scrub bar and
//  transport turn from white to dark ink, with the same fade (`InkModifier`)
//  and the same thresholds (`ToneLatch`).
//
//  Measured off the cover's 8×8 backdrop, where the type sits, so it costs
//  nothing; one answer per cover is cached, as it's asked on every redraw.
//

import AppKit

enum DesktopTone {
    private struct Entry {
        var id: ObjectIdentifier
        var latch = ToneLatch()
    }

    private static var coverEntry: Entry?
    private static var playerEntry: Entry?

    /// The bare cover's title: its bottom-left, under the scrim that
    /// darkens it while the title is up.
    static func coverTitleIsLight(_ backdrop: NSImage?) -> Bool {
        decide(backdrop, entry: &coverEntry) { image in
            BackdropLuminance.part(of: image, x: 0...0.75, y: 0.7...1).map { $0 * 0.64 }
        }
    }

    /// The sticky player's foot: the cover's bottom edge run on down the
    /// card, blurred, with a little of the floor colour risen into it (see
    /// `StickyPlayerShader.metal`).
    static func playerIsLight(_ backdrop: NSImage?, floor: SIMD3<Float>) -> Bool {
        decide(backdrop, entry: &playerEntry) { image in
            let floorLuma = BackdropLuminance.luma(r: Double(floor.x), g: Double(floor.y), b: Double(floor.z))
            return BackdropLuminance.part(of: image, x: 0...1, y: 0.62...1).map { $0 * 0.85 + floorLuma * 0.15 }
        }
    }

    private static func decide(_ backdrop: NSImage?, entry: inout Entry?, measure: (NSImage) -> Double?) -> Bool {
        guard let backdrop else { return false }
        let id = ObjectIdentifier(backdrop)
        if let entry, entry.id == id { return entry.latch.isLight }
        var next = Entry(id: id)
        if let luma = measure(backdrop) { next.latch.update(luma) }
        entry = next
        return next.latch.isLight
    }
}
