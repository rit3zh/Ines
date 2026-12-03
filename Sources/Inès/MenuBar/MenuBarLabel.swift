//
//  MenuBarLabel.swift
//  Inès
//
//  The status item itself: "Title • Artist" (or just the title, as set),
//  gliding along when it doesn't fit (`MarqueeText`), and nothing else.
//

import SwiftUI

struct MenuBarLabel: View {
    let service: NowPlayingService

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.menuBarShowsArtist) private var showsArtist = true
    @AppStorage(SettingsKey.cleanTitles) private var cleanTitles = false

    static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let inset: CGFloat = 6

    static func text(for track: NowPlaying, artist: Bool, clean: Bool) -> String {
        let title = track.displayTitle(clean: clean)
        return artist && !track.artist.isEmpty ? "\(title) • \(track.artist)" : title
    }

    /// As the settings have it now.
    static func text(for track: NowPlaying) -> String {
        let defaults = UserDefaults.standard
        return text(
            for: track,
            artist: defaults.object(forKey: SettingsKey.menuBarShowsArtist) as? Bool ?? true,
            clean: defaults.bool(forKey: SettingsKey.cleanTitles)
        )
    }

    var body: some View {
        ZStack {
            if let track = service.track {
                MarqueeText(text: Self.text(for: track, artist: showsArtist, clean: cleanTitles), font: Font(Self.font))
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                    .id(track.id)
                    .transition(.siriBlur)
            }
        }
        .padding(.horizontal, Self.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipped()
        .animation(.siri, value: service.track?.id)
    }
}
