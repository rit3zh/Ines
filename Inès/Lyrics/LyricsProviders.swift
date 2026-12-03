//
//  LyricsProviders.swift
//  Inès
//
//  Where synced lyrics come from, ported from Lyrisland (GPL-3.0):
//
//  • LRCLIB — free and open, no key; the best coverage for most music.
//  • Musixmatch — the Android player client's API, with a user token
//    minted once and kept across launches (token.get is rate limited).
//  • Netease Cloud Music — the public web API; strong on Asian music.
//
//  Every provider scores its hits against the song with `TrackMatcher`;
//  `LyricsFetcher` asks them all at once and keeps the best.
//

import Foundation

nonisolated protocol LyricsProvider: Sendable {
    var name: String { get }
    /// The provider's best synced lyrics for the song, scored; empty when it has none.
    func search(_ query: LyricsQuery) async throws -> [LyricsSearchResult]
}

nonisolated enum LyricsHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        return URLSession(configuration: configuration)
    }()

    /// The body of a 200 response, nil for anything else.
    static func data(for request: URLRequest) async throws -> Data? {
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    static func json(for request: URLRequest) async throws -> Any? {
        guard let data = try await data(for: request) else { return nil }
        return try JSONSerialization.jsonObject(with: data)
    }
}

// MARK: - LRCLIB

/// https://lrclib.net — no auth.
nonisolated struct LRCLibProvider: LyricsProvider {
    let name = "lrclib"
    private let baseURL = "https://lrclib.net/api"

    func search(_ query: LyricsQuery) async throws -> [LyricsSearchResult] {
        // The exact lookup first: the right recording, by duration.
        if let exact = try await exact(query) { return [exact] }

        var components = URLComponents(string: "\(baseURL)/search")!
        components.queryItems = [URLQueryItem(name: "q", value: "\(query.title) \(query.artist)")]
        guard let url = components.url,
              let results = try await LyricsHTTP.json(for: request(url)) as? [[String: Any]]
        else { return [] }
        // LRCLIB's own order isn't by match quality.
        return results
            .compactMap { result(from: $0, for: query) }
            .filter { $0.confidence >= .low }
            .sorted { $0.score > $1.score }
            .prefix(1)
            .map { $0 }
    }

    private func exact(_ query: LyricsQuery) async throws -> LyricsSearchResult? {
        guard query.durationMs > 0 else { return nil }
        var components = URLComponents(string: "\(baseURL)/get")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: query.title),
            URLQueryItem(name: "artist_name", value: query.artist),
            URLQueryItem(name: "album_name", value: query.album),
            URLQueryItem(name: "duration", value: String(Int(query.durationSeconds.rounded()))),
        ]
        guard let url = components.url,
              let item = try await LyricsHTTP.json(for: request(url)) as? [String: Any]
        else { return nil }
        return result(from: item, for: query)
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        // LRCLIB asks clients to identify themselves.
        request.setValue("Ines (macOS lyrics view)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func result(from item: [String: Any], for query: LyricsQuery) -> LyricsSearchResult? {
        guard let synced = item["syncedLyrics"] as? String else { return nil }
        let lines = LRCParser.parse(synced)
        guard !lines.isEmpty else { return nil }
        // Durations can be fractional seconds.
        let duration = (item["duration"] as? NSNumber)?.doubleValue
        let candidate = TrackMatcher.Candidate(
            title: item["trackName"] as? String ?? "",
            artist: item["artistName"] as? String ?? "",
            album: item["albumName"] as? String,
            durationMs: duration.map { Int($0 * 1000) }
        )
        let (score, confidence) = TrackMatcher.score(target: query, candidate: candidate)
        return LyricsSearchResult(provider: name, lyrics: SyncedLyrics(lines: lines, source: name),
                                  score: score, confidence: confidence)
    }
}

// MARK: - Netease

/// Netease Cloud Music's public web API — no auth.
nonisolated struct NeteaseProvider: LyricsProvider {
    let name = "netease"
    private let searchURL = URL(string: "https://music.163.com/api/search/get/web")!
    private let lyricURL = "https://music.163.com/api/song/lyric"

    func search(_ query: LyricsQuery) async throws -> [LyricsSearchResult] {
        var request = URLRequest(url: searchURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "s", value: "\(query.title) \(query.artist)"),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "limit", value: "10"),
        ]
        // A literal "+" in a form body reads as a space.
        let body = (form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        request.httpBody = Data(body.utf8)

        guard let json = try await LyricsHTTP.json(for: request) as? [String: Any],
              let songs = (json["result"] as? [String: Any])?["songs"] as? [[String: Any]]
        else { return [] }

        let best = songs.compactMap { song -> (id: Int, score: Double, confidence: TrackMatcher.Confidence)? in
            guard let id = song["id"] as? Int, let title = song["name"] as? String else { return nil }
            let artists = (song["artists"] as? [[String: Any]])?
                .compactMap { $0["name"] as? String }
                .joined(separator: ", ") ?? ""
            let candidate = TrackMatcher.Candidate(
                title: title, artist: artists,
                album: (song["album"] as? [String: Any])?["name"] as? String,
                durationMs: song["duration"] as? Int
            )
            let (score, confidence) = TrackMatcher.score(target: query, candidate: candidate)
            guard confidence >= .low else { return nil }
            return (id, score, confidence)
        }
        .max { $0.score < $1.score }

        guard let best, let lyrics = try await lyrics(songID: best.id) else { return [] }
        return [LyricsSearchResult(provider: name, lyrics: lyrics, score: best.score, confidence: best.confidence)]
    }

    private func lyrics(songID: Int) async throws -> SyncedLyrics? {
        var components = URLComponents(string: lyricURL)!
        components.queryItems = [
            URLQueryItem(name: "id", value: String(songID)),
            URLQueryItem(name: "lv", value: "-1"),
            URLQueryItem(name: "tv", value: "-1"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let json = try await LyricsHTTP.json(for: request) as? [String: Any],
              let lrc = (json["lrc"] as? [String: Any])?["lyric"] as? String
        else { return nil }

        var translations: [TimeInterval: String]?
        if let translated = (json["tlyric"] as? [String: Any])?["lyric"] as? String, !translated.isEmpty {
            translations = Dictionary(LRCParser.parse(translated).map { ($0.time, $0.text) },
                                      uniquingKeysWith: { first, _ in first })
        }
        let lines = LRCParser.parse(lrc, translations: translations)
        // Netease lists credits ("作词 : …") as lines; an instrumental's
        // "纯音乐，请欣赏" is the only line. Neither is worth showing.
        guard lines.count > 1 else { return nil }
        return SyncedLyrics(lines: lines, source: name)
    }
}

// MARK: - Musixmatch

/// Musixmatch through the Android player client's identity. Line-synced
/// lyrics (the LRC subtitle), or word-synced (richsync) when that's what it has.
///
/// token.get answers "captcha" to all but the occasional request from an IP,
/// while a minted token keeps working for days: it's kept across launches,
/// and after a refusal it isn't asked again for half an hour.
actor MusixmatchProvider: LyricsProvider {
    nonisolated let name = "musixmatch"

    private let appID = "android-player-v1.0"
    private let baseURL = "https://apic.musixmatch.com/ws/1.1"
    private let maxAttempts = 4
    private let tokenRetryInterval: TimeInterval = 30 * 60
    private static let tokenKey = "musixmatch.userToken"
    private static let refusedAtKey = "musixmatch.tokenRefusedAt"

    private var userToken: String? = {
        let stored = UserDefaults.standard.string(forKey: MusixmatchProvider.tokenKey)
        return stored.flatMap { MusixmatchProvider.isUsableToken($0) ? $0 : nil }
    }()

    enum Failure: Error { case token, captcha, http(Int) }

    func search(_ query: LyricsQuery) async throws -> [LyricsSearchResult] {
        let seconds = String(Int(query.durationSeconds.rounded()))
        let items = [
            URLQueryItem(name: "namespace", value: "lyrics_richsynched"),
            URLQueryItem(name: "optional_calls", value: "track.richsync"),
            URLQueryItem(name: "subtitle_format", value: "lrc"),
            URLQueryItem(name: "q_track", value: query.title),
            URLQueryItem(name: "q_artist", value: query.artist),
            URLQueryItem(name: "f_subtitle_length", value: seconds),
            URLQueryItem(name: "q_duration", value: seconds),
            URLQueryItem(name: "f_subtitle_length_max_deviation", value: "40"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "app_id", value: appID),
        ]
        let data = try await request("macro.subtitles.get", items: items)
        return parse(data, for: query).map { [$0] } ?? []
    }

    // MARK: Token

    private func token() async throws -> String {
        if let userToken { return userToken }
        let defaults = UserDefaults.standard
        if let refused = defaults.object(forKey: Self.refusedAtKey) as? Date {
            let elapsed = Date().timeIntervalSince(refused)
            // A refusal "in the future" means the clock moved back; ask anyway.
            if elapsed >= 0, elapsed < tokenRetryInterval { throw Failure.token }
        }

        var components = URLComponents(string: "\(baseURL)/token.get")!
        components.queryItems = [
            URLQueryItem(name: "app_id", value: appID),
            URLQueryItem(name: "t", value: String(Int.random(in: 1000 ... 9999))),
        ]
        let (data, _) = try await LyricsHTTP.session.data(from: components.url!)
        let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? [String: Any]
        guard let token = (message?["body"] as? [String: Any])?["user_token"] as? String,
              Self.isUsableToken(token)
        else {
            defaults.set(Date(), forKey: Self.refusedAtKey)
            throw Failure.token
        }
        userToken = token
        defaults.set(token, forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.refusedAtKey)
        return token
    }

    private func discardToken() {
        userToken = nil
        UserDefaults.standard.removeObject(forKey: Self.tokenKey)
    }

    /// Retired client identities get a placeholder token of one repeated character.
    private static func isUsableToken(_ token: String) -> Bool {
        guard let first = token.first else { return false }
        return token.contains { $0 != first }
    }

    // MARK: Requests

    private func request(_ path: String, items: [URLQueryItem]) async throws -> Data {
        for _ in 0 ..< maxAttempts {
            let token = try await token()
            var components = URLComponents(string: "\(baseURL)/\(path)")!
            components.queryItems = items + [
                URLQueryItem(name: "usertoken", value: token),
                URLQueryItem(name: "t", value: String(Int.random(in: 1000 ... 9999))),
            ]
            let (data, response) = try await LyricsHTTP.session.data(from: components.url!)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                discardToken()
                continue
            }
            guard status == 200 else { throw Failure.http(status) }

            let header = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"]
                as? [String: Any])?["header"] as? [String: Any]
            if header?["status_code"] as? Int == 401 {
                switch header?["hint"] as? String {
                case "renew":
                    discardToken()
                    continue
                case "captcha":
                    try await Task.sleep(for: .seconds(1))
                    continue
                default:
                    break
                }
            }
            return data
        }
        throw Failure.captcha
    }

    // MARK: Parsing

    /// Scored against the track Musixmatch actually matched: it can answer
    /// any query with the same decoy track, so the query is never trusted.
    private func parse(_ data: Data, for query: LyricsQuery) -> LyricsSearchResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let calls = Self.body(json)?["macro_calls"] as? [String: Any],
              let matched = Self.body(calls["matcher.track.get"])?["track"] as? [String: Any],
              let title = matched["track_name"] as? String,
              let artist = matched["artist_name"] as? String
        else { return nil }

        let subtitle = (Self.body(calls["track.subtitles.get"])?["subtitle_list"] as? [[String: Any]])?
            .first?["subtitle"] as? [String: Any]
        // The matcher can report a length of 0: use the subtitle's instead.
        let length = (matched["track_length"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            ?? (subtitle?["subtitle_length"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        let candidate = TrackMatcher.Candidate(
            title: title, artist: artist,
            album: matched["album_name"] as? String,
            durationMs: length.map { $0 * 1000 }
        )
        let (score, confidence) = TrackMatcher.score(target: query, candidate: candidate)
        guard confidence >= .low else { return nil }

        let lyrics = richsync(calls) ?? (subtitle?["subtitle_body"] as? String).flatMap { body -> SyncedLyrics? in
            let lines = LRCParser.parse(body)
            return lines.isEmpty ? nil : SyncedLyrics(lines: lines, source: name)
        }
        guard let lyrics else { return nil }
        return LyricsSearchResult(provider: name, lyrics: lyrics, score: score, confidence: confidence)
    }

    /// Richsync: a JSON array of lines, each with its start (`ts`) and text (`x`).
    private func richsync(_ calls: [String: Any]) -> SyncedLyrics? {
        guard let richsync = Self.body(calls["track.richsync.get"])?["richsync"] as? [String: Any],
              let body = (richsync["richsync_body"] as? String)?.data(using: .utf8),
              let entries = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]]
        else { return nil }
        let lines = entries
            .compactMap { entry -> (TimeInterval, String)? in
                guard let start = (entry["ts"] as? NSNumber)?.doubleValue,
                      let text = (entry["x"] as? String)?.trimmingCharacters(in: .whitespaces),
                      !text.isEmpty else { return nil }
                return (start, text)
            }
            .sorted { $0.0 < $1.0 }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1, translation: nil) }
        return lines.isEmpty ? nil : SyncedLyrics(lines: lines, source: "\(name)-richsync")
    }

    /// `message.body` of a Musixmatch response object.
    private static func body(_ object: Any?) -> [String: Any]? {
        ((object as? [String: Any])?["message"] as? [String: Any])?["body"] as? [String: Any]
    }
}
