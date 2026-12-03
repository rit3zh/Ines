//
//  AppleMusicCatalog.swift
//  Inès
//
//  Animated album covers ("motion artwork") from Apple Music's catalog API
//  (amp-api.music.apple.com), reached anonymously the way the music.apple.com
//  web player does it: its JS bundle embeds a developer token. Same approach as
//  Sonetto's apple-music provider — no Apple account or MusicKit involved.
//
//  Unofficial: the token's location or the API can change without notice, so
//  everything here fails soft and the card just keeps the still cover.
//

import Foundation

/// What Apple Music has for an album: its still cover and animated covers.
nonisolated struct AlbumVisuals: Equatable, Sendable {
    /// An mzstatic image template ("…/{w}x{h}{c}.{f}") and its native size.
    nonisolated struct Artwork: Equatable, Sendable {
        var template: String
        var width: Int
        var height: Int

        /// The image `width` pixels across (never more than native), same aspect.
        func url(width wanted: Int) -> URL? {
            let w = max(1, min(wanted, width))
            let h = max(1, Int((Double(w) * Double(height) / Double(width)).rounded()))
            let string = template
                .replacingOccurrences(of: "{w}", with: String(w))
                .replacingOccurrences(of: "{h}", with: String(h))
                .replacingOccurrences(of: "{c}", with: "bb")
                .replacingOccurrences(of: "{f}", with: "jpg")
            return URL(string: string)
        }
    }

    nonisolated struct Video: Equatable, Sendable {
        /// HLS master playlist.
        var master: URL
        /// A still of the video, same framing.
        var preview: Artwork?
    }

    var artwork: Artwork?
    /// Best fit for the small square cover: square, then tall.
    var coverVideo: Video?
    /// Best fit for a landscape screen: wide, then square, then tall.
    var wallpaperVideo: Video?
    /// The tall (3:4) cut, for the desktop's sticky player, as Canapé's
    /// player shows it. Only the tall one: without it the player keeps the
    /// cover's.
    var playerVideo: Video? = nil
}

nonisolated enum AppleMusicCatalog {

    /// Cover and animated covers of the album the track is on (Spotify tracks
    /// too: matched by name). nil when there's no confident match.
    /// Throws on network / API trouble, so callers can tell "none" from "try
    /// again later".
    static func albumVisuals(title: String, artist: String, album: String) async throws -> AlbumVisuals? {
        let local = localStorefront
        do {
            return try await albumVisuals(title: title, artist: artist, album: album, storefront: local)
        } catch CatalogError.status(let code) where (code == 400 || code == 404) && local != fallbackStorefront {
            // Not every region code is an Apple Music storefront.
            return try await albumVisuals(title: title, artist: artist, album: album, storefront: fallbackStorefront)
        }
    }

    private static func albumVisuals(title: String, artist: String, album: String, storefront: String) async throws -> AlbumVisuals? {
        guard let albumID = try await matchAlbum(title: title, artist: artist, album: album, storefront: storefront) else {
            return nil
        }
        let found: DataResponse<Album> = try await catalog(
            "albums/\(albumID)", ["extend": "editorialVideo"], storefront: storefront
        )
        guard let attributes = found.data.first?.attributes else { return nil }

        let videos = attributes.editorialVideo ?? [:]
        func pick(_ keys: [String]) -> AlbumVisuals.Video? {
            for key in keys {
                guard let raw = videos[key], let string = raw.video, let master = URL(string: string) else { continue }
                return AlbumVisuals.Video(master: master, preview: artwork(from: raw.previewFrame))
            }
            return nil
        }
        return AlbumVisuals(
            artwork: artwork(from: attributes.artwork),
            coverVideo: pick(squareKeys + tallKeys),
            wallpaperVideo: pick(wideKeys + squareKeys + tallKeys),
            playerVideo: pick(tallKeys)
        )
    }

    private static func artwork(from raw: RawArtwork?) -> AlbumVisuals.Artwork? {
        guard let raw, let template = raw.url, let width = raw.width, let height = raw.height, width > 0, height > 0 else {
            return nil
        }
        return AlbumVisuals.Artwork(template: template, width: width, height: height)
    }

    // MARK: - Matching
    //
    // Strict on purpose: no animated cover beats a stranger's animated cover.

    private static func matchAlbum(title: String, artist: String, album: String, storefront: String) async throws -> String? {
        if !album.isEmpty {
            let found: SearchResponse = try await catalog(
                "search", ["term": "\(album) \(artist)", "types": "albums", "limit": "15"], storefront: storefront
            )
            if let id = bestAlbum(found.results.albums?.data ?? [], album: album, artist: artist) {
                return id
            }
        }
        // Singles, or album names the two services decorate differently
        // ("… - Single", "(Deluxe)"), usually turn up through the song.
        let found: SearchResponse = try await catalog(
            "search", ["term": "\(title) \(artist)", "types": "songs", "limit": "10"], storefront: storefront
        )
        return bestSongAlbum(found.results.songs?.data ?? [], title: title, artist: artist, album: album)
    }

    private static func bestAlbum(_ candidates: [Album], album: String, artist: String) -> String? {
        let wantedExact = normalize(stripReleaseType(album))
        let wantedBase = baseTitle(album)

        func score(_ candidate: Album) -> Double {
            guard let a = candidate.attributes, artistMatches(a.artistName, artist) else { return 0 }
            let exact = normalize(stripReleaseType(a.name)) == wantedExact
            guard exact || baseTitle(a.name) == wantedBase else { return 0 }
            var score = exact ? 1 : 0.8
            // Prefer the plain release over karaoke / tribute compilations.
            if a.isCompilation == true { score -= 0.2 }
            return score
        }

        return candidates
            .map { ($0.id, score($0)) }
            .filter { $0.1 >= 0.75 }
            .max { $0.1 < $1.1 }?
            .0
    }

    /// The album id of the matching song, preferring the copy on the album the
    /// player says it's from.
    private static func bestSongAlbum(_ candidates: [Song], title: String, artist: String, album: String) -> String? {
        let wantedTitle = baseTitle(title)
        let wantedAlbum = baseTitle(album)
        guard !wantedTitle.isEmpty else { return nil }

        let matches = candidates.filter { song in
            guard let a = song.attributes else { return false }
            return baseTitle(a.name) == wantedTitle && artistMatches(a.artistName, artist)
        }
        let preferred = matches.first { !wantedAlbum.isEmpty && baseTitle($0.attributes?.albumName ?? "") == wantedAlbum }
        return (preferred ?? matches.first)?.attributes?.url.flatMap(albumID(fromSongURL:))
    }

    /// Song URLs look like `https://music.apple.com/us/album/<slug>/<album id>?i=<song id>`.
    private static func albumID(fromSongURL string: String) -> String? {
        guard let url = URL(string: string) else { return nil }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "album") else { return nil }
        return parts[(index + 1)...].last { $0.allSatisfy(\.isNumber) }
    }

    private static func artistMatches(_ apple: String, _ wanted: String) -> Bool {
        let a = normalize(apple)
        let w = normalize(wanted)
        guard !a.isEmpty, !w.isEmpty else { return false }
        if a == w { return true }
        // Collaborations: "A, B and C" on one side, "A" on the other.
        func parts(_ s: String) -> [String] {
            s.split(separator: #/ and |, | x | feat | featuring | with /#).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return parts(a).contains(w) || parts(w).contains(a)
    }

    /// Lowercased, without accents or punctuation, "&" spelled "and".
    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacing(#/[’‘`´']/#, with: "")
            .replacing(#/\s*&\s*|\s+\+\s+/#, with: " and ")
            .replacing(#/[^\p{L}\p{N} ]+/#, with: " ")
            .replacing(#/\s+/#, with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func stripReleaseType(_ title: String) -> String {
        title.replacing(#/\s+-\s+(single|ep)$/#.ignoresCase(), with: "")
    }

    /// Title without catalog decoration: " - Single"/" - EP", "(feat. …)",
    /// "(Deluxe Edition)", "[2011 Remaster]", " - Remastered 2009".
    private static func baseTitle(_ title: String) -> String {
        let editionWords = #/\b(deluxe|expanded|edition|version|remaster(ed)?|mix|anniversary|bonus|explicit|clean|extended|special|complete|collector'?s|super|platinum|international|sped up|slowed|live|acoustic|instrumentals?)\b/#.ignoresCase()
        let stripped = stripReleaseType(title)
            .replacing(#/\s*[(\[](feat\.?|ft\.?|with)\s[^)\]]*[)\]]/#.ignoresCase(), with: "")
            .replacing(#/\s*[(\[][^)\]]*[)\]]/#) { match in
                match.output.contains(editionWords) ? "" : String(match.output)
            }
            .replacing(#/\s+-\s+[^-]*\b(remaster(ed)?|edition|version)\b.*$/#.ignoresCase(), with: "")
        return normalize(stripped)
    }

    // MARK: - Motion video

    /// Editorial video keys per crop, best first (albums rarely have wide ones).
    private static let squareKeys = ["motionDetailSquare", "motionSquareVideo1x1"]
    private static let tallKeys = ["motionDetailTall", "motionTallVideo3x4"]
    private static let wideKeys = ["motionMediumVideo16x9", "motionWideVideo21x9"]

    /// The master playlist offers many renditions (a few hundred pixels up to
    /// 2048, HEVC and AVC). Take the smallest that's still sharp at `minWidth`
    /// — the largest when none is — instead of letting AVPlayer start on
    /// whatever rung is listed first. Falls back to the master URL.
    static func variant(of master: URL, minWidth: Int) async -> URL {
        guard let playlist = try? await text(at: master) else { return master }
        let lines = playlist.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }

        var variants: [(url: URL, width: Int, bandwidth: Int)] = []
        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            guard index + 1 < lines.count, !lines[index + 1].hasPrefix("#"),
                  let url = URL(string: lines[index + 1], relativeTo: master)?.absoluteURL
            else { continue }
            let width = line.firstMatch(of: #/RESOLUTION=(\d+)x\d+/#).flatMap { Int($0.1) } ?? 0
            let bandwidth = line.firstMatch(of: #/[,:]BANDWIDTH=(\d+)/#).flatMap { Int($0.1) } ?? 0
            variants.append((url, width, bandwidth))
        }

        let sharp = variants.filter { $0.width >= minWidth }
        let pick = sharp.isEmpty
            ? variants.max { ($0.width, $0.bandwidth) < ($1.width, $1.bandwidth) }
            : sharp.min { ($0.width, -$0.bandwidth) < ($1.width, -$1.bandwidth) }
        return pick?.url ?? master
    }

    // MARK: - API

    private static let webURL = "https://music.apple.com"
    private static let apiURL = "https://amp-api.music.apple.com/v1/catalog"
    private static let fallbackStorefront = "us"
    private static let token = WebToken()

    /// Catalog and animated-cover availability vary by country: ask the user's own store.
    private static var localStorefront: String {
        let region = Locale.current.region?.identifier.lowercased() ?? ""
        return region.count == 2 && region.allSatisfy(\.isLetter) ? region : fallbackStorefront
    }

    nonisolated enum CatalogError: Error {
        case status(Int)
        case tokenNotFound
    }

    /// GET `/v1/catalog/{storefront}/{path}`, retrying once with a fresh token after a 401.
    private static func catalog<Response: Decodable>(
        _ path: String,
        _ query: [String: String],
        storefront: String,
        retried: Bool = false
    ) async throws -> Response {
        var components = URLComponents(string: "\(apiURL)/\(storefront)/\(path)")!
        let items = ["l": "en-US", "platform": "web"].merging(query) { $1 }
        components.percentEncodedQuery = items
            .map { "\(encode($0.key))=\(encode($0.value))" }
            .joined(separator: "&")

        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(try await token.value())", forHTTPHeaderField: "Authorization")
        request.setValue(webURL, forHTTPHeaderField: "Origin")

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, !retried {
            await token.invalidate()
            return try await catalog(path, query, storefront: storefront, retried: true)
        }
        guard (200..<300).contains(status) else { throw CatalogError.status(status) }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    /// Strict percent-encoding: "&", "+" and "=" in a search term must not leak
    /// into the query syntax.
    private static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func text(at url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw CatalogError.status(status) }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Token

    /// The web player's developer token: scraped once, kept in UserDefaults
    /// until an hour before its JWT `exp`, and re-scraped after a 401.
    private actor WebToken {
        private let defaultsKey = "appleMusicWebToken"
        private var pending: Task<String, Error>?

        func value() async throws -> String {
            if let saved = UserDefaults.standard.dictionary(forKey: defaultsKey),
               let token = saved["token"] as? String,
               let expiry = saved["expiry"] as? Date,
               expiry > .now {
                return token
            }
            if let pending { return try await pending.value }

            let task = Task { try await AppleMusicCatalog.scrapeToken() }
            pending = task
            defer { pending = nil }
            let token = try await task.value
            UserDefaults.standard.set(["token": token, "expiry": AppleMusicCatalog.expiry(of: token)], forKey: defaultsKey)
            return token
        }

        func invalidate() {
            pending = nil
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    private static func scrapeToken() async throws -> String {
        let html = try await text(at: URL(string: "\(webURL)/us/browse")!)
        // The token lives in one of the page's index bundles.
        let bundles = html.matches(of: #/\/assets\/index[~-][^"]+\.js/#).map { String($0.output) }
        for path in Set(bundles).sorted().prefix(4) {
            guard let url = URL(string: webURL + path), let js = try? await text(at: url) else { continue }
            if let token = js.firstMatch(of: #/eyJ[\w-]{20,}\.[\w-]+\.[\w-]+/#) {
                return String(token.output)
            }
        }
        throw CatalogError.tokenNotFound
    }

    /// An hour before the JWT's `exp`, or a day from now when it can't be read.
    private static func expiry(of token: String) -> Date {
        let parts = token.split(separator: ".")
        if parts.count > 1 {
            var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
            if let data = Data(base64Encoded: payload),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let exp = json["exp"] as? Double {
                return Date(timeIntervalSince1970: exp - 3600)
            }
        }
        return .now.addingTimeInterval(24 * 3600)
    }

    // MARK: - Wire types

    nonisolated private struct SearchResponse: Decodable {
        nonisolated struct Results: Decodable {
            var albums: Page<Album>?
            var songs: Page<Song>?
        }
        var results: Results
    }

    nonisolated private struct Page<Item: Decodable>: Decodable {
        var data: [Item]
    }

    nonisolated private struct DataResponse<Item: Decodable>: Decodable {
        var data: [Item]
    }

    nonisolated private struct Album: Decodable {
        nonisolated struct Attributes: Decodable {
            var name: String
            var artistName: String
            var isCompilation: Bool?
            var artwork: RawArtwork?
            var editorialVideo: [String: Video]?
        }
        var id: String
        var attributes: Attributes?
    }

    nonisolated private struct RawArtwork: Decodable {
        var url: String?
        var width: Int?
        var height: Int?
    }

    nonisolated private struct Video: Decodable {
        var video: String?
        var previewFrame: RawArtwork?
    }

    nonisolated private struct Song: Decodable {
        nonisolated struct Attributes: Decodable {
            var name: String
            var artistName: String
            var albumName: String?
            var url: String?
        }
        var id: String
        var attributes: Attributes?
    }
}
