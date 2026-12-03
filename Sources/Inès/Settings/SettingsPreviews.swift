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

/// The desktop in miniature: the album's colours across it, the cover in the
/// middle at its set size, the sticky player at the right.
struct DesktopPreview: View {
    let service: NowPlayingService
    let coverScale: Double
    let showsPlayer: Bool
    let showsGlass: Bool
    let showsTitle: Bool
    /// Artwork mode is on the desktop; otherwise it's drawn faded.
    let active: Bool

    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let side = (h * 0.2575 * coverScale * 1.25).rounded()
            let playerWidth = (h * 0.36).rounded()
            let playerHeight = (playerWidth * 1.4535).rounded()

            ZStack {
                backdrop

                cover(side: side)
                    .position(x: geo.size.width / 2, y: h * 0.5)

                if showsPlayer {
                    player(width: playerWidth, height: playerHeight)
                        .position(x: geo.size.width - playerWidth / 2 - h * 0.06, y: h * 0.5)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .saturation(active ? 1 : 0)
            .opacity(active ? 1 : 0.55)
        }
        .animation(.smooth(duration: 0.35), value: coverScale)
        .animation(.smooth(duration: 0.35), value: showsPlayer)
        .animation(.smooth(duration: 0.35), value: showsTitle)
        .animation(.smooth(duration: 0.35), value: active)
    }

    private var backdrop: some View {
        ZStack {
            Color(white: 0.12)
            if let art = service.cardArtwork {
                Image(nsImage: art)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 40)
                    .saturation(1.3)
                    .overlay(Color.black.opacity(0.25))
            } else {
                LinearGradient(colors: [Color(white: 0.28), Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipped()
    }

    private func cover(side: CGFloat) -> some View {
        let radius = HomeCoverTile.radius(for: side)
        return ZStack(alignment: .bottomLeading) {
            artwork
            if showsTitle, let track = service.track {
                LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.displayTitle(clean: cleanTitles)).font(.system(size: max(side * 0.075, 7), weight: .semibold))
                    Text(track.artist).font(.system(size: max(side * 0.06, 6), weight: .medium)).opacity(0.72)
                }
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(side * 0.07)
                .transition(.opacity)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay { if showsGlass { HomeWidgetRim(cornerRadius: radius) } }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
    }

    private func player(width: CGFloat, height: CGFloat) -> some View {
        let radius = StickyPlayerView.radius(for: width)
        return VStack(spacing: 0) {
            artwork
                .frame(width: width, height: width)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height)
        .background {
            ZStack {
                artwork.blur(radius: 14)
                Color.black.opacity(0.35)
            }
        }
        .overlay(alignment: .bottom) {
            VStack(alignment: .leading, spacing: height * 0.035) {
                Capsule().fill(.white.opacity(0.9)).frame(width: width * 0.5, height: height * 0.022)
                Capsule().fill(.white.opacity(0.5)).frame(width: width * 0.32, height: height * 0.02)
                Capsule().fill(.white.opacity(0.3)).frame(height: height * 0.012).padding(.top, height * 0.02)
                HStack {
                    Spacer()
                    ForEach(0..<3) { i in
                        Circle().fill(.white.opacity(i == 1 ? 0.9 : 0.55)).frame(width: height * (i == 1 ? 0.05 : 0.036))
                        Spacer()
                    }
                }
                .frame(height: height * 0.06)
            }
            .padding(.horizontal, width * 0.08)
            .padding(.bottom, height * 0.06)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay { if showsGlass { HomeWidgetRim(cornerRadius: radius, veil: false) } }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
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
                Color(white: 0.2)
                Image(systemName: "music.note")
                    .foregroundStyle(.white.opacity(0.5))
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
                Text(Date.now, format: .dateTime.weekday(.abbreviated).hour().minute())
                    .font(.system(size: 13, weight: .medium))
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
