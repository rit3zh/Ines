//
//  SyncedLyrics.swift
//  Inès
//
//  Time-synced lyrics and the track they're looked up for. The lyrics
//  pipeline (these models, `LRCParser`, `TrackMatcher`, the providers and the
//  best-score pick in `LyricsFetcher`) is ported from Lyrisland
//  (github.com/EurFelux/Lyrisland, GPL-3.0); `TrackMatcher` in turn comes from
//  Lyricify-Lyrics-Helper (Apache-2.0).
//

import Foundation

/// One time-stamped line.
nonisolated struct LyricLine: Identifiable, Codable, Equatable, Sendable {
    /// Its index in the lyrics.
    let id: Int
    /// When it starts, in seconds into the track.
    let time: TimeInterval
    let text: String
    let translation: String?
}

/// A song's synced lyrics, and where they came from.
nonisolated struct SyncedLyrics: Codable, Equatable, Sendable {
    let lines: [LyricLine]
    /// e.g. "lrclib".
    let source: String

    /// The line being sung at `position` seconds: the last one that has
    /// started (nil before the first).
    func lineIndex(at position: TimeInterval) -> Int? {
        var lo = 0
        var hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo > 0 ? lo - 1 : nil
    }
}

/// What the providers are asked about.
nonisolated struct LyricsQuery: Sendable {
    let title: String
    let artist: String
    let album: String
    let durationMs: Int

    var durationSeconds: Double { Double(durationMs) / 1000 }

    /// One key per song, whichever player it's in.
    var cacheKey: String {
        "\(artist)|\(title)|\(album)|\(durationMs / 2000)".lowercased()
    }

    init(title: String, artist: String, album: String, durationMs: Int) {
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
    }

    init(_ track: NowPlaying) {
        self.init(title: track.title, artist: track.artist, album: track.album,
                  durationMs: Int((track.duration * 1000).rounded()))
    }
}

/// One provider's answer, scored against the query.
nonisolated struct LyricsSearchResult: Sendable {
    let provider: String
    let lyrics: SyncedLyrics
    /// 0–30, from `TrackMatcher`.
    let score: Double
    let confidence: TrackMatcher.Confidence
}

/// Standard LRC: `[mm:ss.xx]` or `[mm:ss.xxx]` timestamps, one or more per line.
nonisolated enum LRCParser {
    private static let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)

    static func parse(_ raw: String, translations: [TimeInterval: String]? = nil) -> [LyricLine] {
        var timed: [(time: TimeInterval, text: String)] = []
        for line in raw.components(separatedBy: .newlines) {
            let range = NSRange(line.startIndex..., in: line)
            let matches = stamp.matches(in: line, range: range)
            guard let last = matches.last else { continue }
            // Everything after the last stamp is the text; a line can carry
            // several stamps (a repeated chorus).
            guard let textStart = Range(last.range, in: line)?.upperBound else { continue }
            let text = line[textStart...].trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            for match in matches {
                guard let minutes = number(match, 1, in: line), let seconds = number(match, 2, in: line) else { continue }
                var time = minutes * 60 + seconds
                if let r = Range(match.range(at: 3), in: line) {
                    let digits = line[r]
                    time += (Double(digits) ?? 0) / pow(10, Double(digits.count))
                }
                timed.append((time, text))
            }
        }
        return timed
            .sorted { $0.time < $1.time }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text,
                             translation: translations?[$0.element.time]) }
    }

    private static func number(_ match: NSTextCheckingResult, _ group: Int, in line: String) -> Double? {
        Range(match.range(at: group), in: line).flatMap { Double(line[$0]) }
    }
}
