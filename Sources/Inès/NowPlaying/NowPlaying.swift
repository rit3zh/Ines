//
//  NowPlaying.swift
//  Inès
//

import Foundation
import AppKit

/// A music player Inès knows how to read from.
nonisolated enum PlayerSource: String, CaseIterable, Sendable {
    case spotify
    case music

    var bundleIdentifier: String {
        switch self {
        case .spotify: "com.spotify.client"
        case .music: "com.apple.Music"
        }
    }

    var displayName: String {
        switch self {
        case .spotify: "Spotify"
        case .music: "Apple Music"
        }
    }

    /// Distributed notification the player posts whenever playback changes.
    var playbackNotification: Notification.Name {
        switch self {
        case .spotify: Notification.Name("com.spotify.client.PlaybackStateChanged")
        case .music: Notification.Name("com.apple.Music.playerInfo")
        }
    }

    @MainActor var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }
}

nonisolated enum RepeatMode: String, Sendable {
    case off, all, one

    var symbol: String { self == .one ? "repeat.1" : "repeat" }

    /// Spotify's scripting API only exposes repeat on/off; Music has off → all → one.
    func next(for source: PlayerSource) -> RepeatMode {
        switch (self, source) {
        case (.off, _): .all
        case (.all, .music): .one
        default: .off
        }
    }
}

/// Snapshot of what a player is doing at `fetchedAt`.
nonisolated struct NowPlaying: Equatable, Sendable {
    var source: PlayerSource
    var id: String
    var title: String
    var artist: String
    var album: String
    /// Seconds. 0 when unknown (e.g. radio streams).
    var duration: TimeInterval
    /// Seconds into the track at `fetchedAt`.
    var position: TimeInterval
    var isPlaying: Bool
    var shuffle: Bool
    var repeatMode: RepeatMode
    /// Spotify hands us a CDN URL; Apple Music artwork is fetched separately.
    var artworkURL: URL?
    /// Favourite ("loved", or Spotify's Liked Songs) state. nil while it's
    /// not known yet, or when the player can't tell (a local file).
    var isFavorite: Bool? = nil
    var fetchedAt: Date

    /// Key used for artwork caching — tracks on the same album share art.
    var artworkKey: String { "\(source.rawValue)|\(artist)|\(album.isEmpty ? id : album)" }

    /// The title to show: as the player has it, or with `clean`, without the
    /// release's packaging ("Song - Remastered 2011", "Song (Radio Edit)",
    /// "Song [feat. X]"). Matching (lyrics, artwork) always uses `title`.
    func displayTitle(clean: Bool) -> String {
        clean ? Self.cleanTitle(title) : title
    }

    /// Packaging: a bracket or a " - " tail made of these is dropped…
    private static let extra = try! NSRegularExpression(
        pattern: #"\b(remaster(ed)?|version|edit|mono|stereo|deluxe|bonus|anniversary|explicit|clean|single)\b|^(feat\.?|ft\.?|with|from|taken from)\s"#,
        options: [.caseInsensitive]
    )
    /// …unless it names a different recording: "(Live Version)", "(Acoustic)", "- Remix" stay.
    private static let recording = try! NSRegularExpression(
        pattern: #"\b(live|acoustic|remix|mix|demo|instrumental|cover|unplugged|session)\b"#,
        options: [.caseInsensitive]
    )
    private static let bracket = try! NSRegularExpression(pattern: #"\s*[\(\[]([^\(\)\[\]]*)[\)\]]"#)

    static func cleanTitle(_ title: String) -> String {
        func isExtra(_ part: some StringProtocol) -> Bool {
            let text = String(part).trimmingCharacters(in: .whitespaces)
            let range = NSRange(text.startIndex..., in: text)
            return extra.firstMatch(in: text, range: range) != nil
                && recording.firstMatch(in: text, range: range) == nil
        }
        var result = title
        // Bracketed extras anywhere: "(Remastered 2011)", "[feat. X]".
        for match in bracket.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            guard let whole = Range(match.range, in: result), let inner = Range(match.range(at: 1), in: result) else { continue }
            if isExtra(result[inner]) { result.removeSubrange(whole) }
        }
        // A " - " tail: "Song - 2011 Remaster", "Song - Radio Edit".
        if let dash = result.range(of: " - ", options: .backwards), isExtra(result[dash.upperBound...]) {
            result = String(result[..<dash.lowerBound])
        }
        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? title : trimmed
    }

    func elapsed(at date: Date) -> TimeInterval {
        let live = isPlaying ? date.timeIntervalSince(fetchedAt) : 0
        let value = max(0, position + live)
        return duration > 0 ? min(value, duration) : value
    }
}

nonisolated enum PlayerControl: Sendable {
    case playPause
    case next
    case previous
    case seek(TimeInterval)
    case toggleShuffle
    case cycleRepeat
    case toggleFavorite
}
