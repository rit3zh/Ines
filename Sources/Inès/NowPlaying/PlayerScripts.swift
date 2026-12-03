//
//  PlayerScripts.swift
//  Inès
//
//  Every script checks `is running` first, so querying never relaunches a player
//  that just quit.
//

import Foundation

nonisolated enum PlayerScripts {

    // MARK: State

    private static let spotifyState = """
    if application id "com.spotify.client" is running then
        tell application id "com.spotify.client"
            set ps to player state as string
            if ps is "stopped" then return {ps}
            set t to current track
            return {ps, id of t, name of t, artist of t, album of t, duration of t, player position, artwork url of t, (shuffling as string), (repeating as string)}
        end tell
    end if
    return {"stopped"}
    """

    private static let musicState = """
    if application id "com.apple.Music" is running then
        tell application id "com.apple.Music"
            set ps to player state as string
            if ps is "stopped" then return {ps}
            try
                set t to current track
            on error
                return {"stopped"}
            end try
            set tid to ""
            try
                set tid to persistent ID of t
            end try
            set pos to 0
            try
                set pos to player position
            end try
            set fav to "unknown"
            try
                set fav to (favorited of t) as string
            end try
            return {ps, tid, name of t, artist of t, album of t, duration of t, pos, "", (shuffle enabled as string), (song repeat as string), fav}
        end tell
    end if
    return {"stopped"}
    """

    static func fetch(_ source: PlayerSource) async throws -> NowPlaying? {
        let script = source == .spotify ? spotifyState : musicState
        let now = Date()
        return try await AppleScriptRunner.shared.run(script) { d -> NowPlaying? in
            let state = d.string(at: 1)
            guard state != "stopped", d.numberOfItems >= 7 else { return nil }

            let title = d.string(at: 3)
            let artist = d.string(at: 4)
            var id = d.string(at: 2)
            if id.isEmpty { id = "\(artist)—\(title)" }

            // Spotify reports duration in milliseconds, Music in seconds.
            let rawDuration = d.double(at: 6)
            let duration = source == .spotify ? rawDuration / 1000 : rawDuration

            var artworkURL: URL?
            if source == .spotify, case let s = d.string(at: 8), !s.isEmpty {
                artworkURL = URL(string: s)
            }

            let repeatValue = d.string(at: 10)
            let repeatMode: RepeatMode = switch repeatValue {
            case "true", "all": .all
            case "one": .one
            default: .off
            }

            let favorite: Bool? = switch d.numberOfItems >= 11 ? d.string(at: 11) : "" {
            case "true": true
            case "false": false
            default: nil
            }

            return NowPlaying(
                source: source,
                id: id,
                title: title,
                artist: artist,
                album: d.string(at: 5),
                duration: duration,
                position: d.double(at: 7),
                isPlaying: state == "playing",
                shuffle: d.string(at: 9) == "true",
                repeatMode: repeatMode,
                artworkURL: artworkURL,
                isFavorite: favorite,
                fetchedAt: now
            )
        }
    }

    // MARK: Artwork

    private static let musicArtwork = """
    if application id "com.apple.Music" is running then
        tell application id "com.apple.Music"
            try
                if (count of artworks of current track) > 0 then
                    return raw data of artwork 1 of current track
                end if
            end try
        end tell
    end if
    return ""
    """

    /// Raw image bytes for Apple Music's current track, if it has embedded/cached artwork.
    static func musicArtworkData() async -> Data? {
        let data = try? await AppleScriptRunner.shared.run(musicArtwork) { d -> Data? in
            d.descriptorType == typeUnicodeText || d.descriptorType == typeChar ? nil : d.data
        }
        return data ?? nil
    }

    // MARK: Controls

    static func send(_ control: PlayerControl, to source: PlayerSource) async {
        let body: String
        switch (control, source) {
        case (.toggleFavorite, .spotify): return
        case (.toggleFavorite, .music):
            body = "set favorited of current track to not (favorited of current track)"
        case (.playPause, _): body = "playpause"
        case (.next, _): body = "next track"
        case (.previous, _): body = "previous track"
        case let (.seek(seconds), _):
            // String(format:) is locale-independent, so the decimal separator is always ".".
            body = "set player position to \(String(format: "%.2f", max(0, seconds)))"
        case (.toggleShuffle, .spotify): body = "set shuffling to not shuffling"
        case (.toggleShuffle, .music): body = "set shuffle enabled to not shuffle enabled"
        case (.cycleRepeat, .spotify): body = "set repeating to not repeating"
        case (.cycleRepeat, .music):
            body = """
            set r to song repeat as string
            if r is "off" then
                set song repeat to all
            else if r is "all" then
                set song repeat to one
            else
                set song repeat to off
            end if
            """
        }
        let script = """
        if application id "\(source.bundleIdentifier)" is running then
            tell application id "\(source.bundleIdentifier)"
                \(body)
            end tell
        end if
        """
        try? await AppleScriptRunner.shared.run(script)
    }
}
