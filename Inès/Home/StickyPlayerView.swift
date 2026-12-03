//
//  StickyPlayerView.swift
//  Inès
//
//  The sticky player: a portrait card artwork mode puts on the desktop
//  beside the big cover (see `HomeWidget`). The cover runs across its top
//  and on down the card, mirrored, sinking into a progressive blur and the
//  cover's own floor colour (`StickyArtwork`); over that sit the song, live
//  level bars, a scrub bar with the times beneath, and the transport.
//
//  Beyond the reference:
//  • the blur is real and live: it runs over the animated cover too, frame
//    for frame, and every change of picture crossfades inside the shader;
//  • every ink is mixed from the cover (`StickyPalette`), and glides to the
//    next song's with the artwork;
//  • the level bars listen to the music (`WaveBars`) instead of being a
//    static glyph; long titles glide along instead of being cut off;
//  • the scrub bar is the card's own (relative drag, rubber-band ends,
//    rolling digits), and the transport's symbols animate as they do on
//    the menu bar card;
//  • the pointer lights the card's rim and lifts the artwork a touch; a
//    click on the cover brings the music app forward;
//  • drag it anywhere and it springs to the nearest of seven spots
//    (`HomeCoverMover`), and it can float over every window.
//

import AppKit
import SwiftUI

struct StickyPlayerView: View {
    let service: NowPlayingService
    let wallpaper: WallpaperController
    let model: HomeOverlayModel

    static func radius(for width: CGFloat) -> CGFloat { (width * 0.072).rounded() }

    /// Layout, as fractions of the card's width (measured off the reference
    /// card: the cover's square, then the song, the scrub bar, the times and
    /// the transport, evenly spaced on 0.188-wide slots).
    private enum Layout {
        static let inset: CGFloat = 0.07
        static let foot: CGFloat = 0.05
        static let title: CGFloat = 0.056
        static let artist: CGFloat = 0.051
        static let bars: CGFloat = 0.05
        static let scrubGap: CGFloat = 0.05
        static let barHeight: CGFloat = 0.021
        static let time: CGFloat = 0.037
        static let controlsGap: CGFloat = 0.012
        static let slot: CGFloat = 0.188
        static let row: CGFloat = 0.15
        /// The cover's clickable part: everything above the song.
        static let coverHit: CGFloat = 0.9
    }

    private var isHovered: Bool { model.isShown && model.showsPlayer && model.playerHovered }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let track = service.track {
                    card(track: track, size: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func card(track: NowPlaying, size: CGSize) -> some View {
        let w = size.width
        let palette = StickyPalette.of(wallpaper.backdrop)
        let radius = Self.radius(for: w)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return ZStack(alignment: .bottom) {
            StickyArtwork(
                player: wallpaper.player,
                still: wallpaper.still ?? service.cardArtwork,
                video: model.isShown && model.showsPlayer ? wallpaper.video : nil,
                tint: palette.floor,
                cornerRadius: radius,
                isLifted: isHovered
            )
            .allowsHitTesting(false)

            // A click on the cover brings the music app forward.
            Color.clear
                .contentShape(Rectangle())
                .frame(height: w * Layout.coverHit)
                .frame(maxHeight: .infinity, alignment: .top)
                .onTapGesture { Self.bringForward(track.source) }

            VStack(spacing: 0) {
                header(track: track, palette: palette, w: w)
                    .padding(.horizontal, w * Layout.inset)

                ScrubBar(
                    track: track,
                    timesBelow: true,
                    barHeight: max(4, (w * Layout.barHeight).rounded()),
                    timeSize: w * Layout.time,
                    timeOpacity: 0.6
                ) { service.send(.seek($0)) }
                .colorMultiply(palette.secondary)
                .padding(.horizontal, w * Layout.inset)
                .padding(.top, w * Layout.scrubGap)
                .opacity(track.duration > 0 ? 1 : 0)
                .allowsHitTesting(track.duration > 0)

                controls(track: track, palette: palette, w: w)
                    .padding(.top, w * Layout.controlsGap)
            }
            .padding(.bottom, w * Layout.foot)
        }
        .frame(width: w, height: size.height)
        .clipShape(shape)
        .overlay { rim(shape: shape, w: w) }
        .environment(\.colorScheme, .dark)
        .animation(.siri, value: track.id)
        .animation(.smooth(duration: 0.7), value: palette)
        .animation(.smooth(duration: 0.3), value: service.isExplicit)
        .animation(.smooth(duration: 0.3), value: isHovered)
    }

    // MARK: Song

    private func header(track: NowPlaying, palette: StickyPalette, w: CGFloat) -> some View {
        HStack(alignment: .center, spacing: w * 0.04) {
            ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: w * 0.004) {
                    HStack(spacing: w * 0.012) {
                        MarqueeText(text: track.title, font: .system(size: w * Layout.title, weight: .semibold))
                            .layoutPriority(1)
                        if service.isExplicit {
                            Image(systemName: "e.square.fill")
                                .font(.system(size: w * Layout.title * 0.78, weight: .medium))
                                .foregroundStyle(palette.secondary.opacity(0.85))
                                .transition(.opacity)
                        }
                    }
                    .foregroundStyle(palette.primary)

                    MarqueeText(text: track.artist, font: .system(size: w * Layout.artist, weight: .regular))
                        .foregroundStyle(palette.secondary.opacity(0.82))
                }
                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                .id(track.id)
                .transition(.siriBlur)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)

            WaveBars(
                isPlaying: track.isPlaying,
                isLive: model.isShown && model.playerOnScreen,
                color: palette.bars,
                capsuleWidth: max(1.6, w * 0.0085),
                capsuleSpacing: max(1, w * 0.005)
            )
            .frame(height: w * Layout.bars)
        }
    }

    // MARK: Transport

    private func controls(track: NowPlaying, palette: StickyPalette, w: CGFloat) -> some View {
        let slot = w * Layout.slot
        let small = w * 0.13, large = w * Layout.row
        return HStack(spacing: 0) {
            Group {
                if let isFavorite = track.isFavorite {
                    FavoriteButton(isOn: isFavorite, size: w * 0.058, diameter: small) {
                        service.send(.toggleFavorite)
                    }
                } else {
                    // Spotify can't like tracks over AppleScript; shuffle instead.
                    ToggleControlButton(symbol: "shuffle", isOn: track.shuffle, size: w * 0.052, diameter: small) {
                        service.send(.toggleShuffle)
                    }
                }
            }
            .colorMultiply(palette.secondary)
            .frame(width: slot)

            SkipButton(direction: .backward, size: w * 0.075, diameter: large) {
                service.send(.previous)
            }
            .frame(width: slot)

            PlayPauseButton(isPlaying: track.isPlaying, size: w * 0.085, diameter: large) {
                service.send(.playPause)
            }
            .frame(width: slot)

            SkipButton(direction: .forward, size: w * 0.075, diameter: large) {
                service.send(.next)
            }
            .frame(width: slot)

            ToggleControlButton(symbol: track.repeatMode.symbol, isOn: track.repeatMode != .off, size: w * 0.052, diameter: small) {
                service.send(.cycleRepeat)
            }
            .colorMultiply(palette.secondary)
            .frame(width: slot)
        }
        .colorMultiply(palette.primary)
        .frame(width: w, height: large)
    }

    // MARK: Edge

    /// A hairline of light round the card, brightest along the top where the
    /// light falls, a glint again at the foot; the pointer lights it up.
    private func rim(shape: RoundedRectangle, w: CGFloat) -> some View {
        let lit = isHovered ? 1.0 : 0.0
        return shape
            .strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.3 + 0.18 * lit), location: 0),
                        .init(color: .white.opacity(0.06 + 0.04 * lit), location: 0.35),
                        .init(color: .white.opacity(0.04 + 0.04 * lit), location: 0.7),
                        .init(color: .white.opacity(0.14 + 0.1 * lit), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: max(0.75, w * 0.0028)
            )
            .allowsHitTesting(false)
    }

    // MARK: Helpers

    private static func bringForward(_ source: PlayerSource) {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier).first {
            app.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
