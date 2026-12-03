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
    /// Favourite ("loved") state. nil when the player can't report or change it
    /// (Spotify's scripting interface has no way to like a track).
    var isFavorite: Bool? = nil
    var fetchedAt: Date

    /// Key used for artwork caching — tracks on the same album share art.
    var artworkKey: String { "\(source.rawValue)|\(artist)|\(album.isEmpty ? id : album)" }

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
