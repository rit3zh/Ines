//
//  WallpaperViews.swift
//  Inès
//

import LocalAuthentication
import SwiftUI

/// Artwork mode's lock screen wallpaper: the animated cover at full height
/// with mirrored, blurred sides covering the whole screen (see
/// `ArtworkCanvas`), or — while it loads, or for albums without one — the
/// cover screen (`LockCoverScreen`), with a clock and the
/// password prompt drawn in place of the system's own, which it covers.
///
/// It covers everything, the system's prompt included, so there's only ever
/// one picture on screen, and the desktop picture is never touched. While the
/// user is entering their password, Inès's own field shows over the artwork
/// (see `LockPasswordField`), with no opening in it.
///
/// Lives in the lock overlay (a window in a SkyLight space above the lock
/// screen), in the same window as the card, so the card's glass refracts these
/// very pixels: the live video and every crossfade.
struct LockArtworkLayer: View {
    let controller: WallpaperController
    /// The overlay is up; nothing animates while it isn't.
    var isLive: Bool
    /// The main display: the clock and the password prompt are drawn here.
    var isPrimary = true
    /// The system's password field, mirrored over the artwork.
    var password = LockPasswordState()

    private var isLiveLocked: Bool { isLive && controller.isLocked }

    private var showsArtwork: Bool { controller.showsArtwork }

    /// The lyrics are up, beside the cover: on the main display only.
    private var showsLyrics: Bool { isPrimary && controller.showsLyrics }

    private var showsCoverScreen: Bool {
        showsArtwork && controller.still != nil
            && (controller.showsCover || (isPrimary && controller.lyricsNeedCoverScreen))
    }

    var body: some View {
        ZStack {
            LockCoverScreen(
                still: controller.still,
                backdrop: controller.backdrop,
                isPrimary: isPrimary,
                isVisible: showsCoverScreen,
                showsLyrics: showsLyrics,
                animatesChanges: controller.coverChangeAnimates,
                appearsInstantly: controller.coverAppearsUnderVideo
            )

            // Its own reveal: a blur fade in (and out), over the cover screen.
            // It gives way to the cover screen while the lyrics are up.
            ArtworkCanvas(
                player: controller.player,
                video: controller.video,
                isLive: isLiveLocked,
                isRevealed: showsArtwork && !showsLyrics,
                onCoveredScreen: { [controller] in controller.videoDidCoverScreen() }
            )

            if isPrimary {
                Group {
                    LockClock(accent: controller.service.accent)
                        // Dark over a light artwork (see `BackdropTone`).
                        .modifier(InkModifier(
                            darkness: controller.clockIsOnLight ? 1 : 0,
                            shadowOpacity: 0.12, shadowRadius: 12, shadowY: 2
                        ))
                    LockPromptLabel()
                        .modifier(InkModifier(
                            darkness: controller.cardIsOnLight ? 1 : 0,
                            shadowOpacity: 0.35, shadowRadius: 3, shadowY: 1
                        ))
                    LockPasswordField(state: password, darkness: controller.cardIsOnLight ? 1 : 0)
                }
                .animation(InkModifier.animation, value: controller.clockIsOnLight)
                .animation(InkModifier.animation, value: controller.cardIsOnLight)
                .opacity(showsArtwork ? 1 : 0)
                // Once the cover is mostly up.
                .animation(WallpaperController.fadeAnimation.delay(showsArtwork ? 0.35 : 0), value: showsArtwork)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Cover screen

/// While the animated cover loads, or for albums without one: the cover in
/// the middle of the screen, between the clock and the card, over a soft
/// gradient made from its own colours. Comes and goes with a blur fade; a
/// new cover dissolves in over the last one.
///
/// With the lyrics up the cover glides aside to the left, and the cover and
/// the lyrics column beside it (`lyricsFrame`) are centred together.
struct LockCoverScreen: View {
    var still: NSImage?
    var backdrop: NSImage?
    /// The clock and the card are on this display: the cover sits between them.
    var isPrimary: Bool
    var isVisible: Bool
    var showsLyrics = false
    /// A new cover dissolves in over the last (see `DissolvingImage`: the
    /// old one stays opaque underneath, so it never dips to black); false
    /// swaps it in place while nobody can see.
    var animatesChanges = true
    /// Put up at once, beneath a video that's about to fade off it.
    var appearsInstantly = false

    private static let transition = Animation.easeInOut(duration: 0.6)
    /// The cover gliding aside for the lyrics, and back.
    static let lyricsAnimation = Animation.spring(response: 0.7, dampingFraction: 0.88)

    /// The lyrics column's width and its gap from the cover, in cover sides
    /// (measured off the reference: lines wrap at about the cover's width).
    private static let lyricsWidth: CGFloat = 1.08
    private static let lyricsGap: CGFloat = 0.12
    /// Its height: a little more than the cover's, the lines either side
    /// fading out past its top and bottom edges.
    private static let lyricsHeight: CGFloat = 1.2

    /// Where the cover sits in a screen of `size`.
    static func coverFrame(in size: CGSize, isPrimary: Bool, showsLyrics: Bool) -> CGRect {
        // Between the clock (its digits end ≈25% down) and the compact
        // card (its top ≈71% down).
        let side = (size.height * (isPrimary ? 0.36 : 0.5)).rounded()
        let centerY = size.height * (isPrimary ? 0.475 : 0.5)
        var centerX = size.width / 2
        if showsLyrics { centerX -= ((lyricsGap + lyricsWidth) * side / 2).rounded() }
        return CGRect(x: centerX - side / 2, y: centerY - side / 2, width: side, height: side)
    }

    /// Where the lyrics go, beside the cover (main display).
    static func lyricsFrame(in size: CGSize) -> CGRect {
        let cover = coverFrame(in: size, isPrimary: true, showsLyrics: true)
        let height = (cover.height * lyricsHeight).rounded()
        return CGRect(
            x: (cover.maxX + cover.width * lyricsGap).rounded(),
            y: (cover.midY - height / 2).rounded(),
            width: (cover.width * lyricsWidth).rounded(),
            height: height
        )
    }

    /// The lyrics' type size: big and bold, as on the reference.
    static func lyricsFontSize(in size: CGSize) -> CGFloat {
        (coverFrame(in: size, isPrimary: true, showsLyrics: true).width * 0.112).rounded()
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let frame = Self.coverFrame(in: geo.size, isPrimary: isPrimary, showsLyrics: showsLyrics)

            ZStack {
                CoverGradient(backdrop: backdrop, animatesChanges: animatesChanges)
                    .frame(width: w, height: h)

                cover(side: frame.width)
                    .scaleEffect(isVisible ? 1 : 0.97)
                    .position(x: frame.midX, y: frame.midY)
                    .animation(Self.lyricsAnimation, value: showsLyrics)
            }
            .frame(width: w, height: h)
        }
        .opacity(isVisible ? 1 : 0)
        .blur(radius: isVisible ? 0 : 18)
        .animation(isVisible && appearsInstantly ? nil : Self.transition, value: isVisible)
        .allowsHitTesting(false)
    }

    private func cover(side: CGFloat) -> some View {
        // A plain dissolve: often it's the same picture, sharper.
        DissolvingImage(image: still, duration: 0.55, animated: animatesChanges) { still in
            Image(nsImage: still)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.045, style: .continuous))
        }
        .frame(width: side, height: side)
        // The shadow is cast by a plain rounded rect beneath the cover, not
        // by the cover itself: shadowing the dissolve's stack doubled up
        // mid-dissolve, and flattening it first re-rendered the whole cover
        // offscreen on every frame anything moved.
        .background {
            RoundedRectangle(cornerRadius: side * 0.045, style: .continuous)
                .fill(.black)
                .padding(1)
                .shadow(color: .black.opacity(0.32), radius: 30, y: 14)
        }
    }
}

/// The cover's tiny backdrop (see `WallpaperController.backdrop`) blown up: a
/// smooth gradient in the cover's colours, softened further and kept a touch
/// dark so type over it stays readable. Behind the cover screen on the lock
/// screen, and behind the desktop's cover (`HomeOverlayView`).
///
/// The softening is baked into a small picture once per cover (see
/// `SoftBackdrop`) rather than done by a live `.blur`: a radius-60 blur
/// over the whole screen was redone on every frame anything in the window
/// moved, and made the card's springs stutter.
struct CoverGradient: View {
    var backdrop: NSImage?
    /// A new backdrop dissolves in over the last; false swaps it in place.
    var animatesChanges = true

    var body: some View {
        ZStack {
            Color.black
            DissolvingImage(image: backdrop.flatMap { SoftBackdrop.image(for: $0) }, duration: 0.8, animated: animatesChanges) { soft in
                Image(nsImage: soft)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            }
            LinearGradient(
                colors: [.black.opacity(0.12), .clear, .black.opacity(0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipped()
    }
}

/// The backdrop as `CoverGradient` shows it: blown up smoothly, a touch more
/// saturated, and blurred, the way `.saturation(1.15).blur(radius: 60,
/// opaque: true)` drew it over a 1512pt-wide screen. Made once per backdrop
/// and kept for as long as the backdrop is, so it's the same picture every
/// time it's asked for (the dissolve goes by identity).
enum SoftBackdrop {
    /// Pixels on a side: plenty for a gradient this soft.
    private static let side: CGFloat = 256
    /// The blur's sigma, as a fraction of the shown side: matched by eye to
    /// the live `.blur(radius: 60)` on a 1512pt-wide screen, which is a
    /// little wider than a sigma of 60.
    private static let blur: CGFloat = 72 / 1512

    private static let cache = NSMapTable<NSImage, NSImage>.weakToStrongObjects()
    /// Blurs in sRGB, not linear light, as the live blur did.
    /// Thread-safe; also used off the main thread by `warmUp`.
    nonisolated private static let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        .cacheIntermediates: false,
    ])

    /// Core Image's first render sets up its pipeline (≈20ms): done off the
    /// main thread at launch, so the first cover screen doesn't pay for it.
    static func warmUp() {
        Task.detached(priority: .utility) {
            let probe = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
            _ = context.createCGImage(probe.applyingGaussianBlur(sigma: 2).cropped(to: probe.extent), from: probe.extent)
        }
    }

    static func image(for backdrop: NSImage) -> NSImage? {
        if let soft = cache.object(forKey: backdrop) { return soft }
        guard let soft = render(backdrop) else { return nil }
        cache.setObject(soft, forKey: backdrop)
        return soft
    }

    private static func render(_ backdrop: NSImage) -> NSImage? {
        guard let cg = backdrop.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cg.width > 0, cg.height > 0 else { return nil }
        let scale = side / CGFloat(max(cg.width, cg.height))
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(cg.width) * scale, height: CGFloat(cg.height) * scale)
        let image = CIImage(cgImage: cg)
            // Clamped first, so the edge pixels don't blend with nothing.
            .clampedToExtent()
            .samplingLinear()
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.15])
            .applyingGaussianBlur(sigma: blur * side)
            .cropped(to: bounds)
        guard let out = context.createCGImage(image, from: bounds) else { return nil }
        return NSImage(cgImage: out, size: bounds.size)
    }
}

// MARK: - Lock screen pieces

/// Date and time, exactly where and as big as the lock screen's own clock, so
/// the two crossfade in place (measured off the macOS lock screen: date
/// centred 9.9% down, time 18% down, digits ~10% of the screen tall).
struct LockClock: View {
    var accent: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            TimelineView(.everyMinute) { context in
                ZStack {
                    Text(context.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        .contentTransition(.numericText(value: context.date.timeIntervalSinceReferenceDate))
                        .font(.system(size: h * 0.032, weight: .semibold, design: .rounded))
                        .position(x: w / 2, y: h * 0.099)

                    Text(context.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                        .font(.system(size: h * 0.14, weight: .semibold, design: .rounded))
                        .tracking(-h * 0.002)
                        .contentTransition(.numericText(value: context.date.timeIntervalSinceReferenceDate))
                        .position(x: w / 2, y: h * 0.18)
                }
                // The minute rolls over instead of snapping.
                .animation(.snappy(duration: 0.45), value: context.date)
                .foregroundStyle(
                    LinearGradient(
                        colors: [.white.opacity(0.92), accent.mix(with: .white, by: 0.7).opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                // Its shadow is `InkModifier`'s, which fades with dark ink.
            }
        }
        .lineLimit(1)
        .allowsHitTesting(false)
    }
}

/// "Touch ID or Enter Password", where and as the lock screen draws it (12pt
/// semibold, centred 61pt above the bottom edge, measured off the reference),
/// so it stays readable while the artwork covers the system's own.
struct LockPromptLabel: View {
    var body: some View {
        // No Touch ID (or the lid is closed): the system only asks for the password.
        let hasTouchID = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return GeometryReader { geo in
            Text(hasTouchID ? "Touch ID or Enter Password" : "Enter Password")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .position(x: geo.size.width / 2, y: geo.size.height - 61)
        }
        .lineLimit(1)
        .allowsHitTesting(false)
    }
}
