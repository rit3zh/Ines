//
//  ExplicitLookup.swift
//  Inès
//
//  Neither Spotify's nor Music's scripting interface says whether a track is
//  explicit. The public iTunes Search API (already used for artwork) does:
//  `trackExplicitness` on song results. Best effort: no confident match, no badge.
//

import Foundation

nonisolated enum ExplicitLookup {

    /// true / false when a result clearly matches the track, nil otherwise.
    static func isExplicit(title: String, artist: String) async -> Bool? {
        let wantedTitle = normalize(title)
        let wantedArtist = normalize(artist)
        guard !wantedTitle.isEmpty else { return nil }

        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]]
        else { return nil }

        let matches = results.filter { result in
            let name = normalize(result["trackName"] as? String ?? "")
            let by = normalize(result["artistName"] as? String ?? "")
            let artistMatches = wantedArtist.isEmpty || by.contains(wantedArtist) || wantedArtist.contains(by)
            return name == wantedTitle && artistMatches
        }
        guard !matches.isEmpty else { return nil }
        // Search tends to return only the clean edit of an explicit song, marked
        // "cleaned" — which means an explicit original exists. Players default
        // to the original, so "cleaned" counts as explicit too.
        return matches.contains {
            let rating = $0["trackExplicitness"] as? String
            return rating == "explicit" || rating == "cleaned"
        }
    }

    /// Lowercased, without "(feat. …)", "[Remastered]", " - Live" style suffixes.
    private static func normalize(_ text: String) -> String {
        var s = text.lowercased()
        for (open, close) in [("(", ")"), ("[", "]")] {
            while let start = s.range(of: open), let end = s.range(of: close, range: start.upperBound..<s.endIndex) {
                s.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        if let dash = s.range(of: " - ") { s = String(s[..<dash.lowerBound]) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
}
