//
//  ArtworkLoader.swift
//  Inès
//

import Foundation
import AppKit

nonisolated enum ArtworkLoader {

    /// Best-effort, highest-resolution artwork bytes for a track.
    static func load(for track: NowPlaying) async -> Data? {
        switch track.source {
        case .spotify:
            if let url = track.artworkURL, let data = await download(url) {
                return data
            }
        case .music:
            if let data = await PlayerScripts.musicArtworkData(), isImage(data) {
                return data
            }
        }
        // Streaming tracks that aren't in the library often have no local artwork.
        return await searchITunes(artist: track.artist, album: track.album.isEmpty ? track.title : track.album)
    }

    private static func download(_ url: URL) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              isImage(data) else { return nil }
        return data
    }

    private static func searchITunes(artist: String, album: String) async -> Data? {
        guard let large = await iTunesArtworkURL(artist: artist, album: album, size: 1200) else { return nil }
        return await download(large)
    }

    /// The album's cover on Apple's CDN, at `size` pixels square, from the
    /// iTunes search (a public URL, for Discord to show).
    static func iTunesArtworkURL(artist: String, album: String, size: Int) async -> URL? {
        guard !artist.isEmpty || !album.isEmpty else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(album)"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["results"] as? [[String: Any]])?.first,
              let small = first["artworkUrl100"] as? String
        else { return nil }
        return URL(string: small.replacingOccurrences(of: "100x100bb", with: "\(size)x\(size)bb"))
    }

    private static func isImage(_ data: Data) -> Bool {
        NSBitmapImageRep(data: data) != nil
    }
}
