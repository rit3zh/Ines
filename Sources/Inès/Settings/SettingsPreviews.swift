//
//  SettingsPreviews.swift
//  Inès
//
//  The live previews heading the settings panes: the real lock-screen card
//  over silk, and small drawings of the desktop and the menu bar that
//  follow the settings beneath them as they change.
//

import ImageIO
import SwiftUI

// MARK: - Lock screen

/// The real card, playing along (its controls work), over folded silk: clear
/// glass needs sharp edges behind it to show its lens.
struct LockScreenPreview: View {
    let service: NowPlayingService
    let lyrics: LyricsController
    let style: CardStyle

    /// Animated covers and level bars only run while the window is on screen.
    @State private var isVisible = false

    var body: some View {
        ZStack {
            SilkBackdrop()

            if let track = service.track {
                NowPlayingCard(
                    track: track,
                    artwork: service.cardArtwork,
                    accent: service.accent,
                    isExplicit: service.isExplicit,
                    style: style,
                    motion: service.motion(isLive: isVisible),
                    onArtworkTap: { service.toggleMotionArtwork() },
                    wavesLive: isVisible,
                    // The lock screen's row: lyrics in the first slot, not repeat.
                    lyrics: .init(isOn: lyrics.isEnabled) { lyrics.toggle() }
                ) { service.send($0) }
                .transition(.siriBlur)
            } else {
                NothingPlaying()
                    .transition(.opacity)
            }
        }
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .animation(.siri, value: service.track == nil)
    }
}

// MARK: - Desktop backdrop

/// The desktop behind the previews: your own desktop picture, and over it,
/// while artwork mode is on the desktop, the album's colours, as Inès paints
/// them. The two crossfade as the setting changes and from song to song.
struct DesktopBackdrop: View {
    let service: NowPlayingService
    /// Artwork mode is on the desktop.
    let showsArtwork: Bool

    @State private var picture: CGImage? = DesktopPicture.cached

    var body: some View {
        Color(white: 0.12)
            .overlay {
                if let picture {
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    LinearGradient(colors: [Color(white: 0.3), Color(white: 0.12)], startPoint: .top, endPoint: .bottom)
                }
            }
            .overlay {
                if showsArtwork, let art = service.cardArtwork {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(1.25)
                        .blur(radius: 52)
                        .saturation(1.15)
                        .overlay {
                            LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.48)], startPoint: .top, endPoint: .bottom)
                        }
                        .id(service.track?.artworkKey)
                        .transition(.opacity)
                }
            }
            .clipped()
            .animation(.smooth(duration: 0.6), value: showsArtwork)
            .animation(.smooth(duration: 0.6), value: service.track?.artworkKey)
            .animation(.smooth(duration: 0.4), value: picture != nil)
            .task { picture = await DesktopPicture.load() }
    }
}

/// The main screen's desktop picture, scaled down for the previews.
enum DesktopPicture {
    private(set) static var cached: CGImage?

    static func load() async -> CGImage? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              let url = NSWorkspace.shared.desktopImageURL(for: screen)
        else { return cached }
        let image = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1400,
            ]
            // A dynamic wallpaper holds several pictures: the first will do.
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
        if let image { cached = image }
        return cached
    }
}

// MARK: - Desktop

/// The desktop in miniature, as artwork mode lays it out: the cover in the
/// middle at its set size and the sticky player at the right, drawn as
/// itself, over the album's colours. With artwork mode off the desktop, it
/// is just your desktop.
///
/// Every change glides: the cover is drawn once and scaled (so resizing is
/// smooth, never stepped), and each part comes and goes with its own
/// transition.
struct DesktopPreview: View {
    let service: NowPlayingService
    let coverScale: Double
    let showsPlayer: Bool
    let showsGlass: Bool
    let showsTitle: Bool
    /// Artwork mode is on the desktop.
    let active: Bool

    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let h = size.height
            let playerWidth = (h * 0.42).rounded()
            let playerHeight = (playerWidth * 1.4535).rounded()
            let side = (playerWidth * 0.95).rounded()

            ZStack {
                if active {
                    cover(side: side)
                        .scaleEffect(coverScale)
                        .position(x: size.width / 2, y: h / 2)
                        .transition(.widget)

                    if showsPlayer {
                        player(width: playerWidth, height: playerHeight)
                            .position(x: size.width - playerWidth / 2 - h * 0.11, y: h / 2)
                            .transition(.widget)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .background { DesktopBackdrop(service: service, showsArtwork: active) }
        .animation(.interactiveSpring(response: 0.3, dampingFraction: 0.86), value: coverScale)
        .animation(.smooth(duration: 0.4), value: showsPlayer)
        .animation(.smooth(duration: 0.35), value: showsTitle)
        .animation(.smooth(duration: 0.35), value: showsGlass)
        .animation(.smooth(duration: 0.5), value: active)
        .animation(.smooth(duration: 0.4), value: service.track?.id)
        .animation(.smooth(duration: 0.3), value: cleanTitles)
    }

    // MARK: Cover

    private func cover(side: CGFloat) -> some View {
        let radius = HomeCoverTile.radius(for: side)
        return artwork
            .frame(width: side, height: side)
            .overlay(alignment: .bottomLeading) {
                if showsTitle, let track = service.track {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.displayTitle(clean: cleanTitles))
                            .font(.system(size: side * 0.085, weight: .semibold))
                        Text(track.artist)
                            .font(.system(size: side * 0.072))
                            .opacity(0.72)
                    }
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .padding(side * 0.08)
                    .frame(width: side, alignment: .leading)
                    .background {
                        LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    }
                    .transition(.blurReplace.combined(with: .move(edge: .bottom)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                HomeWidgetRim(cornerRadius: radius)
                    .opacity(showsGlass ? 1 : 0)
            }
            .shadow(color: .black.opacity(0.32), radius: side * 0.12, y: side * 0.05)
    }

    // MARK: Player

    /// The sticky player, small: the cover across its top, sinking into its
    /// own blur, then the song, its progress and the transport.
    private func player(width w: CGFloat, height: CGFloat) -> some View {
        let radius = StickyPlayerView.radius(for: w)
        let track = service.track
        return VStack(spacing: 0) {
            artwork
                .frame(width: w, height: w)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                }
            Spacer(minLength: 0)
        }
        .frame(width: w, height: height)
        .background {
            artwork
                .scaleEffect(1.4)
                .blur(radius: w * 0.18)
                .overlay(Color.black.opacity(0.38))
        }
        .overlay(alignment: .bottom) {
            VStack(alignment: .leading, spacing: w * 0.075) {
                VStack(alignment: .leading, spacing: w * 0.01) {
                    Text(track?.displayTitle(clean: cleanTitles) ?? "Not Playing")
                        .font(.system(size: w * 0.088, weight: .semibold))
                    Text(track?.artist ?? "Play something")
                        .font(.system(size: w * 0.076))
                        .opacity(0.62)
                }
                .lineLimit(1)
                .contentTransition(.numericText())

                progress(track: track, height: max((w * 0.022).rounded(), 2))

                HStack(spacing: 0) {
                    Image(systemName: "backward.fill").font(.system(size: w * 0.08))
                        .frame(maxWidth: .infinity)
                    Image(systemName: track?.isPlaying == true ? "pause.fill" : "play.fill").font(.system(size: w * 0.105))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity)
                    Image(systemName: "forward.fill").font(.system(size: w * 0.08))
                        .frame(maxWidth: .infinity)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, w * 0.09)
            .padding(.bottom, w * 0.1)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            HomeWidgetRim(cornerRadius: radius, veil: false)
                .opacity(showsGlass ? 1 : 0)
        }
        .shadow(color: .black.opacity(0.32), radius: w * 0.12, y: w * 0.05)
    }

    /// The song's progress, moving along once a second while it plays.
    private func progress(track: NowPlaying?, height: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let fraction: Double = {
                guard let track, track.duration > 0 else { return 0 }
                return min(max(track.elapsed(at: context.date) / track.duration, 0), 1)
            }()
            Capsule()
                .fill(.white.opacity(0.22))
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule()
                            .fill(.white.opacity(0.9))
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: height)
                .animation(.linear(duration: 1), value: fraction)
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let art = service.cardArtwork {
            Image(nsImage: art)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Color(white: 0.3), Color(white: 0.18)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note")
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
    }
}

extension AnyTransition {
    /// A desktop widget coming or going: it settles in from a touch smaller,
    /// out of a blur.
    static var widget: AnyTransition {
        AnyTransition(.blurReplace)
            .combined(with: .scale(scale: 0.9))
    }
}

// MARK: - Menu bar

/// The top of your screen: the menu bar over your desktop (or the album's
/// colours, in artwork mode), with the song where Inès puts it, beside its
/// bloom, lightly picked out so it's the first thing you see.
struct MenuBarPreview: View {
    let service: NowPlayingService
    let showsSong: Bool
    let showsArtist: Bool
    let cleanTitles: Bool

    @AppStorage(SettingsKey.showOnDesktop) private var showsDesktop = true

    private var artworkOnDesktop: Bool { service.showsMotionArtwork && showsDesktop }

    var body: some View {
        VStack(spacing: 0) {
            menuBar
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { DesktopBackdrop(service: service, showsArtwork: artworkOnDesktop) }
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.35), value: showsSong)
        .animation(.smooth(duration: 0.35), value: showsArtist)
        .animation(.smooth(duration: 0.35), value: cleanTitles)
        .animation(.smooth(duration: 0.4), value: service.track?.id)
    }

    private var menuBar: some View {
        HStack(spacing: 15) {
            Image(systemName: "apple.logo")
                .font(.system(size: 14))
            Text("Finder")
                .fontWeight(.bold)

            Spacer(minLength: 12)

            if showsSong {
                song
                    .transition(.blurReplace.combined(with: .move(edge: .trailing)))
            }
            Image("MenuBarIcon")
                .renderingMode(.template)
            Image(systemName: "wifi")
            Image(systemName: "switch.2")
            TimelineView(.everyMinute) { context in
                Text(context.date, format: .dateTime.weekday(.abbreviated).hour().minute())
                    .monospacedDigit()
                    .fixedSize()
                    .contentTransition(.numericText(value: context.date.timeIntervalSinceReferenceDate))
                    .animation(.snappy, value: context.date)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 2, y: 0.5)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background {
            LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0.12)], startPoint: .top, endPoint: .bottom)
        }
    }

    private var song: some View {
        let text = service.track.map { MenuBarLabel.text(for: $0, artist: showsArtist, clean: cleanTitles) } ?? "Nothing playing"
        // As wide as the words, up to the item's own limit.
        let width = (text as NSString).size(withAttributes: [.font: MenuBarLabel.font]).width.rounded(.up)
        return Text(text)
            .truncationMode(.tail)
            .contentTransition(.numericText())
            .opacity(service.track == nil ? 0.55 : 1)
            .frame(width: min(width, MenuBarController.maxWidth), alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.white.opacity(0.16), in: Capsule())
    }
}

// MARK: - Nothing playing

private struct NothingPlaying: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note")
                .font(.system(size: 24, weight: .medium))
            Text("Nothing playing")
                .font(.system(size: 14, weight: .semibold))
            Text("Play something in Spotify or Apple Music.")
                .font(.system(size: 12))
                .opacity(0.7)
        }
        .foregroundStyle(.white)
    }
}
