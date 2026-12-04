//
//  SettingsPreviews.swift
//  Inès
//
//  The live previews heading the settings panes: the real lock-screen card
//  over silk, and small drawings of the desktop and the menu bar that
//  follow the settings beneath them as they change.
//

import SwiftUI

// MARK: - Lock screen

/// The real card, playing along (its controls work), over folded silk: clear
/// glass needs sharp edges behind it to show its lens.
struct LockScreenPreview: View {
    let service: NowPlayingService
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
                    wavesLive: isVisible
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

// MARK: - Desktop

/// The desktop in miniature, as artwork mode lays it out: the album's
/// colours for a wallpaper, the cover in the middle at its set size and the
/// sticky player at the right, drawn as itself (cover, song, progress,
/// transport). Nothing else, so the two widgets read at a glance.
struct DesktopPreview: View {
    let service: NowPlayingService
    let coverScale: Double
    let showsPlayer: Bool
    let showsGlass: Bool
    let showsTitle: Bool
    /// Artwork mode is on the desktop; otherwise the widgets are drawn faded.
    let active: Bool

    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let h = size.height
            let playerWidth = (h * 0.42).rounded()
            let playerHeight = (playerWidth * 1.4535).rounded()
            let side = (playerWidth * 0.95 * coverScale).rounded()

            ZStack {
                cover(side: side)
                    .position(x: size.width / 2, y: h / 2)

                if showsPlayer {
                    player(width: playerWidth, height: playerHeight)
                        .position(x: size.width - playerWidth / 2 - h * 0.11, y: h / 2)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .frame(width: size.width, height: size.height)
            .saturation(active ? 1 : 0)
            .opacity(active ? 1 : 0.4)
            .background { wallpaper }
        }
        .animation(.smooth(duration: 0.35), value: coverScale)
        .animation(.smooth(duration: 0.35), value: showsPlayer)
        .animation(.smooth(duration: 0.35), value: showsTitle)
        .animation(.smooth(duration: 0.35), value: showsGlass)
        .animation(.smooth(duration: 0.35), value: active)
        .animation(.smooth(duration: 0.5), value: service.track?.artworkKey)
        .animation(.smooth(duration: 0.35), value: service.track?.id)
    }

    // MARK: Wallpaper

    /// The cover, blown up and blurred, kept to the preview's own frame
    /// (a filled image is otherwise as tall as it is wide).
    private var wallpaper: some View {
        Color(white: 0.12)
            .overlay {
                if let art = service.cardArtwork {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 48)
                        .saturation(1.15)
                        .id(service.track?.artworkKey)
                        .transition(.opacity)
                } else {
                    LinearGradient(colors: [Color(white: 0.24), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
                }
            }
            .overlay {
                LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.38)], startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .saturation(active ? 1 : 0.3)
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
                            .font(.system(size: max(side * 0.08, 8), weight: .semibold))
                        Text(track.artist)
                            .font(.system(size: max(side * 0.07, 7)))
                            .opacity(0.72)
                    }
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .contentTransition(.interpolate)
                    .padding(side * 0.08)
                    .frame(width: side, alignment: .leading)
                    .background {
                        LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                    }
                    .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { if showsGlass { HomeWidgetRim(cornerRadius: radius) } }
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
                .contentTransition(.interpolate)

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
        .overlay { if showsGlass { HomeWidgetRim(cornerRadius: radius, veil: false) } }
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

// MARK: - Menu bar

/// A strip of menu bar over the album's colours, with the song as the menu
/// bar shows it beside Inès's bloom.
struct MenuBarPreview: View {
    let service: NowPlayingService
    let showsSong: Bool
    let showsArtist: Bool
    let cleanTitles: Bool

    var body: some View {
        ZStack(alignment: .top) {
            backdrop

            HStack(spacing: 14) {
                Spacer()
                if showsSong, let track = service.track {
                    Text(MenuBarLabel.text(for: track, artist: showsArtist, clean: cleanTitles))
                        .font(Font(MenuBarLabel.font))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: MenuBarController.maxWidth, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else if showsSong {
                    Text("Song • Artist")
                        .font(Font(MenuBarLabel.font))
                        .opacity(0.5)
                }
                Image("MenuBarIcon")
                    .renderingMode(.template)
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                TimelineView(.everyMinute) { context in
                    Text(context.date, format: .dateTime.weekday(.abbreviated).hour().minute())
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .contentTransition(.numericText(value: context.date.timeIntervalSinceReferenceDate))
                        .animation(.snappy, value: context.date)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(.ultraThinMaterial.opacity(0.6))
            .environment(\.colorScheme, .dark)
        }
        .animation(.smooth(duration: 0.3), value: showsSong)
        .animation(.smooth(duration: 0.3), value: showsArtist)
        .animation(.smooth(duration: 0.3), value: cleanTitles)
    }

    private var backdrop: some View {
        ZStack {
            Color(white: 0.12)
            if let art = service.cardArtwork {
                Image(nsImage: art)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 30)
                    .saturation(1.3)
                    .overlay(Color.black.opacity(0.2))
            } else {
                LinearGradient(colors: [Color(white: 0.3), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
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
