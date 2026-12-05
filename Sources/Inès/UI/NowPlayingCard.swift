//
//  NowPlayingCard.swift
//  Inès
//
//  Geometry is taken from the reference design (measured at 510×240 px and
//  scaled to a 360pt card), so the numbers below are deliberate, not round.
//

import SwiftUI

/// Apple Music's animated cover, as the card shows it.
struct MotionArtworkState: Equatable {
    var url: URL?
    var isLoading = false
    /// Bumped when a click found no animated cover: the cover shakes.
    var misses = 0
    /// Whether video may play at all (false while the window is off screen).
    var isLive = true
}

struct NowPlayingCard: View {
    let track: NowPlaying
    let artwork: NSImage?
    var accent: Color = .white
    var isExplicit: Bool = false
    var style: CardStyle = .default
    var motion = MotionArtworkState()
    /// The artwork is the wallpaper right behind the card (lock screen): the
    /// cover steps aside and the titles centre, as there's no need to show the
    /// art twice. Clicking the titles then turns artwork mode back off.
    var artworkIsWallpaper = false
    /// Clicking the cover; nil leaves it inert.
    var onArtworkTap: (() -> Void)? = nil

    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false
    /// The card's window is on screen: the level bars listen to the music.
    var wavesLive = true
    /// 0: white type (the default); 1: dark ink, for a light artwork behind
    /// the glass (see `BackdropTone`). Changes fade.
    var inkDarkness: Double = 0
    /// The ink as drawn: the dark-faced styles keep white type over anything.
    private var ink: Double { style.keepsWhiteInk ? 0 : inkDarkness }
    /// The lock screen's lyrics button, in the first slot in place of repeat
    /// (as on the reference); nil keeps repeat.
    var lyrics: LyricsToggle? = nil
    var onControl: (PlayerControl) -> Void = { _ in }

    struct LyricsToggle {
        var isOn: Bool
        var action: () -> Void
    }

    static let width: CGFloat = 360
    static let cornerRadius: CGFloat = 26.5
    private static let artworkSize: CGFloat = 58
    static let artworkRadius: CGFloat = 12

    /// Where the thumbnail sits (full-size header) in a card whose frame is
    /// `card`: the lock screen's cover grows out of it.
    static func artworkFrame(inCard card: CGRect) -> CGRect {
        CGRect(x: card.minX + 18.5, y: card.minY + 17.5, width: artworkSize, height: artworkSize)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.leading, Self.headerLeading)
                .padding(.trailing, Self.headerTrailing)
                .padding(.top, 17.5)

            ScrubBar(track: track, accent: accent) { onControl(.seek($0)) }
                .modifier(InkModifier(darkness: ink))
                .padding(.leading, 25)
                .padding(.trailing, 25.5)
                .padding(.top, 10)
                .opacity(track.duration > 0 ? 1 : 0)
                .allowsHitTesting(track.duration > 0)

            controls
                .modifier(InkModifier(darkness: ink))
                .padding(.top, 6)
                .padding(.bottom, 16.9)
        }
        .frame(width: Self.width)
        .foregroundStyle(.white)
        .background {
            GlassSurface(cornerRadius: Self.cornerRadius, style: style, accent: accent)
        }
        .environment(\.colorScheme, .dark)
        .animation(.siri, value: track.id)
        .animation(.smooth(duration: 0.35), value: style)
        .animation(Self.modeAnimation, value: artworkIsWallpaper)
        .animation(InkModifier.animation, value: ink)
    }

    // MARK: Header

    private static let headerLeading: CGFloat = 18.5
    private static let headerTrailing: CGFloat = 30
    /// The level bars' box (six capsules, a little room to widen).
    private static let barsSize = CGSize(width: 24, height: 16)
    /// The cover stepping aside and the titles gliding to the middle (and
    /// back): one spring for both, so they move as one gesture.
    static let modeAnimation = Animation.spring(response: 0.62, dampingFraction: 0.86)
    /// About when `modeAnimation` has visibly come to rest.
    static let modeSettleTime: TimeInterval = 0.7

    /// The header while the cover is the wallpaper (as on the reference).
    private static let compactHeaderHeight: CGFloat = 40
    /// How much shorter that makes the card.
    static let compactHeaderShrink: CGFloat = artworkSize - compactHeaderHeight

    /// Header height: the cover's, or a compact one while the cover is the
    /// wallpaper.
    private var headerHeight: CGFloat { artworkIsWallpaper ? Self.compactHeaderHeight : Self.artworkSize }

    /// Where the titles may run, as insets inside the header. Beside the
    /// cover they start right after it; in artwork mode they're centred on
    /// the card (the header is offset 18.5 / 30 in it) and stay clear of the
    /// level bars. Changing between the two slides the titles across.
    private var titleInsets: (leading: CGFloat, trailing: CGFloat) {
        let barsLeft = Self.width - Self.headerLeading - Self.headerTrailing - Self.barsSize.width
        if artworkIsWallpaper {
            let center = Self.width / 2 - Self.headerLeading
            let half = barsLeft - 8 - center
            return (center - half, Self.width - Self.headerLeading - Self.headerTrailing - (center + half))
        }
        return (Self.artworkSize + 12.5, Self.barsSize.width + 12)
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            ArtworkView(
                image: artwork,
                cornerRadius: Self.artworkRadius,
                motion: motion,
                // The loop rests with the music, like Apple Music's own covers.
                isPlaying: track.isPlaying,
                onTap: onArtworkTap
            )
            .frame(width: Self.artworkSize, height: Self.artworkSize)
            // Blur-fades in place as it becomes (and stops being) the wallpaper.
            .modifier(SiriBlurModifier(active: artworkIsWallpaper))
            // Hidden in artwork mode, it mustn't keep the header 58pt tall.
            .frame(height: headerHeight, alignment: .top)
            .allowsHitTesting(!artworkIsWallpaper)

            titles
                .modifier(InkModifier(darkness: ink))
                .padding(.leading, titleInsets.leading)
                .padding(.trailing, titleInsets.trailing)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: artworkIsWallpaper ? .center : .leading)
                .allowsHitTesting(false)

            WaveBars(isPlaying: track.isPlaying, isLive: wavesLive, color: barColor)
                .frame(width: Self.barsSize.width, height: Self.barsSize.height)
                // Level with the title's line.
                .padding(.top, artworkIsWallpaper ? 3 : 13)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: headerHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            if artworkIsWallpaper { onArtworkTap?() }
        }
        .pointerStyle(artworkIsWallpaper && onArtworkTap != nil ? .link : nil)
        .animation(.smooth(duration: 0.3), value: isExplicit)
        .animation(Self.modeAnimation, value: artworkIsWallpaper)
    }

    private var barColor: NSColor {
        style.accentBars ? NSColor(accent).withAlphaComponent(0.85) : InkModifier.barColor(darkness: ink)
    }

    private var titles: some View {
        ZStack {
            VStack(alignment: artworkIsWallpaper ? .center : .leading, spacing: 1.3) {
                HStack(spacing: 2.5) {
                    MarqueeText(text: track.displayTitle(clean: cleanTitles), font: .system(size: 16, weight: .semibold))
                        .layoutPriority(1)
                    if isExplicit {
                        Image(systemName: "e.square.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .transition(.opacity)
                    }
                }
                MarqueeText(text: track.artist, font: .system(size: 16, weight: .regular))
                    .foregroundStyle(.white.opacity(0.88))
            }
            .offset(y: 1.1)
            .id(track.id)
            .transition(.siriBlur)
        }
    }

    // MARK: Controls

    /// Five evenly spaced slots, 71pt apart, centred on the card.
    private static let slot: CGFloat = 71

    private var controls: some View {
        HStack(spacing: 0) {
            Group {
                if let lyrics {
                    LyricsButton(isOn: lyrics.isOn, size: 19, diameter: 42, action: lyrics.action)
                } else {
                    ToggleControlButton(symbol: track.repeatMode.symbol, isOn: track.repeatMode != .off, size: 20, diameter: 42) {
                        onControl(.cycleRepeat)
                    }
                }
            }
            .frame(width: Self.slot)

            SkipButton(direction: .backward, size: 28.5, diameter: 46) {
                onControl(.previous)
            }
            .offset(x: -1)
            .frame(width: Self.slot)

            PlayPauseButton(isPlaying: track.isPlaying, size: 35, diameter: 48) {
                onControl(.playPause)
            }
            .frame(width: Self.slot)

            SkipButton(direction: .forward, size: 28.5, diameter: 46) {
                onControl(.next)
            }
            .offset(x: 1)
            .frame(width: Self.slot)

            // Apple Music's favourite, or Spotify's Liked Songs (`SpotifyLibrary`).
            FavoriteButton(isOn: track.isFavorite ?? false, size: 20, diameter: 42) {
                onControl(.toggleFavorite)
            }
            .frame(width: Self.slot)
        }
        .frame(height: 44)
    }
}

// MARK: - Pieces

/// One line, as wide as its text but never wider than it's given. A title
/// that doesn't fit rests at its start, then glides along to show the rest
/// and loops round seamlessly (as Apple Music does), its edges softly faded;
/// it never pushes the card's layout around.
struct MarqueeText: View {
    let text: String
    let font: Font

    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    /// When the current scroll cycle began.
    @State private var start = Date.now

    private static let gap: CGFloat = 40
    private static let speed: CGFloat = 30
    private static let rest: TimeInterval = 2.6
    private static let fade: CGFloat = 16

    private var overflows: Bool { boxWidth > 0 && textWidth > boxWidth + 0.5 }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !overflows)) { context in
            let offset = overflows ? scroll(at: context.date) : 0
            FitWidth {
                label
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
                    .overlay(alignment: .leading) {
                        if overflows {
                            label.offset(x: textWidth + Self.gap)
                        }
                    }
                    .offset(x: -offset)
            }
            .mask { edgeMask(offset: offset) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
        // One piece while the card's layout springs (see `ScrubBar`): the
        // timeline's ticks mustn't re-place the text on their own.
        .geometryGroup()
        .onChange(of: text) { start = .now }
        .onChange(of: overflows) { start = .now }
    }

    private var label: some View {
        Text(text)
            .font(font)
            .lineLimit(1)
            .fixedSize()
    }

    /// Rest at the start, glide one text-plus-gap along (where the copy sits
    /// exactly where the text began), repeat.
    private func scroll(at date: Date) -> CGFloat {
        let distance = textWidth + Self.gap
        let cycle = Self.rest + Double(distance / Self.speed)
        let phase = date.timeIntervalSince(start).truncatingRemainder(dividingBy: cycle)
        guard phase > Self.rest else { return 0 }
        // Eased in and out, so it never jolts into motion.
        let x = (phase - Self.rest) / (cycle - Self.rest)
        let eased = x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
        return distance * CGFloat(eased)
    }

    @ViewBuilder
    private func edgeMask(offset: CGFloat) -> some View {
        if overflows {
            // The leading fade only appears once the text has moved off its
            // start, and eases away again as the copy glides into the start's
            // place: at the end of a loop the offset snaps back to 0, and a
            // fade still up then would vanish in one frame.
            let distance = textWidth + Self.gap
            let leading = Self.fade * max(0, min(1, offset / Self.fade, (distance - offset) / Self.fade))
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: leading)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.fade)
            }
        } else {
            Color.black
        }
    }
}

/// Reports `min(proposed, ideal)` as its width but lays its one subview out
/// at full ideal width from the leading edge: the text's real length is
/// kept (for scrolling) without it ever widening what contains it.
private struct FitWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let ideal = subview.sizeThatFits(.unspecified)
        let width = proposal.width.map { min($0, ideal.width) } ?? ideal.width
        return CGSize(width: max(0, width), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let ideal = subview.sizeThatFits(.unspecified)
        subview.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(ideal))
    }
}

/// The cover. Clicking it toggles artwork mode: Apple Music's animated version
/// fades in over the still once its first frame is ready, and the artwork
/// becomes the wallpaper (`WallpaperController`).
private struct ArtworkView: View {
    let image: NSImage?
    let cornerRadius: CGFloat
    var motion: MotionArtworkState
    var isPlaying: Bool
    var onTap: (() -> Void)?

    /// The URL whose first frame is on screen.
    @State private var readyURL: URL?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            shape
                .fill(.white.opacity(0.14))
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }

            // The last cover stays up until the next one has faded in over it.
            DissolvingImage(image: image, duration: 0.45, fadesInFromNothing: true) { image in
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            }

            if let url = motion.url, motion.isLive {
                MotionArtworkPlayer(url: url, isPlaying: isPlaying) { readyURL = url }
                    .id(url)
                    .opacity(readyURL == url ? 1 : 0)
                    .transition(.opacity)
            }

            if motion.isLoading {
                LoadingSheen()
                    .transition(.opacity)
            }
        }
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { onTap?() }
        .pointerStyle(onTap == nil ? nil : .link)
        .keyframeAnimator(initialValue: 0.0, trigger: motion.misses) { content, x in
            content.offset(x: x)
        } keyframes: { _ in
            // "Nothing here": a short, damped head-shake.
            KeyframeTrack {
                LinearKeyframe(-5, duration: 0.06)
                LinearKeyframe(4.5, duration: 0.09)
                LinearKeyframe(-3, duration: 0.08)
                LinearKeyframe(1.5, duration: 0.07)
                SpringKeyframe(0, duration: 0.2)
            }
        }
        .onChange(of: motion.url) { _, url in
            if url != readyURL { readyURL = nil }
        }
        .onChange(of: motion.isLive) { _, isLive in
            // The player is rebuilt next time; fade it in again, not pop.
            if !isLive { readyURL = nil }
        }
        .animation(.smooth(duration: 0.6), value: readyURL)
        .animation(.smooth(duration: 0.4), value: motion.url)
        .animation(.smooth(duration: 0.3), value: motion.isLoading)
    }
}

/// A soft band of light sweeping across the cover while the animated one is
/// looked up.
private struct LoadingSheen: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.4) / 1.4)
            GeometryReader { geo in
                LinearGradient(
                    colors: [.clear, .white.opacity(0.28), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 0.8)
                .rotationEffect(.degrees(20))
                .offset(x: (phase * 2.2 - 1) * geo.size.width)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(.black.opacity(0.12))
        }
        .allowsHitTesting(false)
    }
}
