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
//  • the pointer lights the card's rim (Canapé's edge light, shared with
//    the bare cover: `HomeWidgetRim`) and lifts the artwork a touch; a
//    click on the cover brings the music app forward;
//  • drag it anywhere and it springs to the nearest of seven spots
//    (`HomeCoverMover`), and it can float over every window.
//

import AppKit
import CoreAudio
import SwiftUI

struct StickyPlayerView: View {
    let service: NowPlayingService
    let wallpaper: WallpaperController
    let model: HomeOverlayModel

    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false
    @AppStorage(SettingsKey.desktopWidgetGlass) private var showsGlass = true

    /// Canapé's player's corners (a touch tighter than its bare cover's).
    static func radius(for width: CGFloat) -> CGFloat { (width * 0.092).rounded() }

    /// Layout, as fractions of the card's width (measured off Canapé's
    /// player, 344pt wide: the song, the scrub bar, the times and the
    /// transport, evenly spaced on 0.188-wide slots).
    private enum Layout {
        static let inset: CGFloat = 0.07
        static let foot: CGFloat = 0.05
        static let title: CGFloat = 0.044
        static let artist: CGFloat = 0.041
        static let bars: CGFloat = 0.034
        static let scrubGap: CGFloat = 0.039
        static let barHeight: CGFloat = 0.021
        static let time: CGFloat = 0.033
        static let controlsGap: CGFloat = 0.025
        static let slot: CGFloat = 0.188
        static let row: CGFloat = 0.15
        /// The transport's symbols.
        static let skip: CGFloat = 0.085
        static let play: CGFloat = 0.105
        static let heart: CGFloat = 0.056
        static let airPlay: CGFloat = 0.056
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
        // Dark ink over a light cover, as on the lock screen (`DesktopTone`).
        let ink: Double = DesktopTone.playerIsLight(wallpaper.backdrop, floor: palette.floor) ? 1 : 0
        let radius = Self.radius(for: w)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return ZStack(alignment: .bottom) {
            // Apple's tall cut when the album has one (as Canapé's player),
            // otherwise the cover's square.
            let tall = wallpaper.playerVideo != nil || wallpaper.playerStill != nil
            StickyArtwork(
                player: tall ? wallpaper.playerDecoder : wallpaper.player,
                still: wallpaper.playerStill ?? wallpaper.still ?? service.cardArtwork,
                video: model.isShown && model.showsPlayer ? (tall ? wallpaper.playerVideo : wallpaper.video) : nil,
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
                header(track: track, palette: palette, ink: ink, w: w)
                    .padding(.horizontal, w * Layout.inset)

                ScrubBar(
                    track: track,
                    timesBelow: true,
                    barHeight: max(4, (w * Layout.barHeight).rounded()),
                    timeSize: w * Layout.time,
                    timeOpacity: 0.45
                ) { service.send(.seek($0)) }
                .colorMultiply(palette.secondary)
                .modifier(InkModifier(darkness: ink))
                .padding(.horizontal, w * Layout.inset)
                .padding(.top, w * Layout.scrubGap)
                .opacity(track.duration > 0 ? 1 : 0)
                .allowsHitTesting(track.duration > 0)

                controls(track: track, palette: palette, w: w)
                    .modifier(InkModifier(darkness: ink))
                    .padding(.top, w * Layout.controlsGap)
            }
            .padding(.bottom, w * Layout.foot)
        }
        .frame(width: w, height: size.height)
        .clipShape(shape)
        .overlay {
            HomeWidgetRim(cornerRadius: radius, lit: isHovered ? 1 : 0, veil: false)
                .opacity(showsGlass ? 1 : 0)
        }
        .animation(.smooth(duration: 0.45), value: showsGlass)
        .environment(\.colorScheme, .dark)
        .animation(.siri, value: track.id)
        .animation(.smooth(duration: 0.7), value: palette)
        .animation(InkModifier.animation, value: ink)
        .animation(.smooth(duration: 0.3), value: service.isExplicit)
        .animation(.smooth(duration: 0.3), value: isHovered)
    }

    // MARK: Song

    private func header(track: NowPlaying, palette: StickyPalette, ink: Double, w: CGFloat) -> some View {
        HStack(alignment: .center, spacing: w * 0.04) {
            ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: w * 0.004) {
                    HStack(spacing: w * 0.012) {
                        MarqueeText(text: track.displayTitle(clean: cleanTitles), font: .system(size: w * Layout.title, weight: .semibold))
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
                // Its lift off the picture fades out as the ink darkens.
                .modifier(InkModifier(darkness: ink, shadowOpacity: 0.12, shadowRadius: 4, shadowY: 1))
                .id(track.id)
                .transition(.siriBlur)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)

            WaveBars(
                isPlaying: track.isPlaying,
                isLive: model.isShown && model.playerOnScreen,
                color: ink > 0 ? InkModifier.barColor(darkness: ink) : palette.bars,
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
            // Apple Music's favourite, or Spotify's Liked Songs (`SpotifyLibrary`).
            FavoriteButton(isOn: track.isFavorite ?? false, size: w * Layout.heart, diameter: small) {
                service.send(.toggleFavorite)
            }
            .colorMultiply(palette.secondary)
            .frame(width: slot)

            SkipButton(direction: .backward, size: w * Layout.skip, diameter: large) {
                service.send(.previous)
            }
            .frame(width: slot)

            PlayPauseButton(isPlaying: track.isPlaying, size: w * Layout.play, diameter: large) {
                service.send(.playPause)
            }
            .frame(width: slot)

            SkipButton(direction: .forward, size: w * Layout.skip, diameter: large) {
                service.send(.next)
            }
            .frame(width: slot)

            AudioOutputButton(size: w * Layout.airPlay, diameter: small)
                .colorMultiply(palette.secondary)
            .frame(width: slot)
        }
        .colorMultiply(palette.primary)
        .frame(width: w, height: large)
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

// MARK: - AirPlay

/// AirPlay, as on Canapé's player: the Mac's sound outputs (speakers,
/// headphones, AirPlay receivers) in a menu; picking one makes it the
/// system's output.
struct AudioOutputButton: View {
    var size: CGFloat
    var diameter: CGFloat

    var body: some View {
        Button {
            AudioOutputs.showMenu()
        } label: {
            Image(systemName: "airplay.audio")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
        }
        .buttonStyle(PressableStyle(diameter: diameter))
    }
}

enum AudioOutputs {
    private struct Device {
        let id: AudioDeviceID
        let name: String
    }

    @MainActor
    static func showMenu() {
        let menu = NSMenu()
        let current = defaultOutput()
        for device in outputs() {
            menu.addItem(ClosureMenuItem(title: device.name, checked: device.id == current) {
                setDefaultOutput(device.id)
            })
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ClosureMenuItem(title: "Sound Settings…", checked: false) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        })
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Every device that plays sound, but the aggregates (Inès's own tap
    /// among them).
    private static func outputs() -> [Device] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var devices = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &devices, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &devices, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            var streamsSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamsSize) == noErr, streamsSize > 0 else { return nil }

            var transport = address(kAudioDevicePropertyTransportType)
            var kind: UInt32 = 0
            var kindSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(id, &transport, 0, nil, &kindSize, &kind) == noErr,
               kind == kAudioDeviceTransportTypeAggregate {
                return nil
            }

            var nameAddress = address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let status = withUnsafeMutablePointer(to: &name) {
                AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, $0)
            }
            guard status == noErr, let string = name?.takeRetainedValue() as String? else { return nil }
            return Device(id: id, name: string)
        }
    }

    private static func defaultOutput() -> AudioDeviceID {
        var current = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &current, 0, nil, &size, &id)
        return id
    }

    private static func setDefaultOutput(_ device: AudioDeviceID) {
        var current = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = device
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &current, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }
}

/// A menu item that runs a closure.
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, checked: Bool, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func fire() {
        handler()
    }
}
