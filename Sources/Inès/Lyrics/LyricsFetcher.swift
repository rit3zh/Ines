//
//  LyricsFetcher.swift
//  Inès
//
//  Asks every provider at once and keeps the best-scoring answer (score ties
//  go to the earlier provider), as Lyrisland's `LyricsManager` does; ported
//  from it (GPL-3.0). Answers are cached in memory and on disk, misses for a
//  day, so a song is only ever looked up once in a while.
//

import CryptoKit
import Foundation

actor LyricsFetcher {
    static let shared = LyricsFetcher()

    /// In order: earlier wins a tie.
    private let providers: [any LyricsProvider] = [
        LRCLibProvider(),
        MusixmatchProvider(),
        NeteaseProvider(),
    ]
    /// The answer stops waiting on stragglers after this long.
    private let deadline: Duration = .seconds(8)
    /// How long "no lyrics" is believed.
    private let missLifetime: TimeInterval = 24 * 60 * 60

    private var memory: [String: Entry] = [:]
    private var inFlight: [String: Task<SyncedLyrics?, Never>] = [:]

    private struct Entry: Codable {
        var lyrics: SyncedLyrics?
        var fetchedAt: Date
    }

    /// The song's synced lyrics, or nil if nobody has them (or nobody could
    /// be reached).
    func lyrics(for query: LyricsQuery) async -> SyncedLyrics? {
        let key = query.cacheKey
        if let entry = memory[key] ?? readDisk(key), isFresh(entry) {
            memory[key] = entry
            return entry.lyrics
        }
        if let running = inFlight[key] { return await running.value }

        let task = Task { () -> SyncedLyrics? in
            let (lyrics, isAnswer) = await self.best(for: query)
            // Only real answers are kept: not "every provider failed".
            if isAnswer { self.remember(lyrics, key: key) }
            return lyrics
        }
        inFlight[key] = task
        let lyrics = await task.value
        inFlight[key] = nil
        return lyrics
    }

    private func remember(_ lyrics: SyncedLyrics?, key: String) {
        let entry = Entry(lyrics: lyrics, fetchedAt: .now)
        if memory.count > 300 { memory.removeAll() }
        memory[key] = entry
        writeDisk(entry, key: key)
    }

    private func isFresh(_ entry: Entry) -> Bool {
        entry.lyrics != nil || Date().timeIntervalSince(entry.fetchedAt) < missLifetime
    }

    // MARK: - Best of all providers

    private enum Outcome: Sendable {
        case answered(LyricsSearchResult?)
        case failed
        case timedOut
    }

    /// The best lyrics, and whether that's an answer worth keeping (lyrics,
    /// or at least one provider said it has none).
    private func best(for query: LyricsQuery) async -> (SyncedLyrics?, Bool) {
        let order = Dictionary(uniqueKeysWithValues: providers.enumerated().map { ($0.element.name, $0.offset) })
        let providers = providers
        let deadline = deadline
        return await withTaskGroup(of: Outcome.self) { group in
            for provider in providers {
                group.addTask {
                    do {
                        return .answered(try await provider.search(query).first)
                    } catch {
                        if !(error is CancellationError) {
                            NSLog("Inès lyrics: %@ failed: %@", provider.name, error.localizedDescription)
                        }
                        return .failed
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(for: deadline)
                return .timedOut
            }

            var best: LyricsSearchResult?
            var finished = 0, answered = 0
            loop: for await outcome in group {
                switch outcome {
                case .timedOut:
                    break loop
                case .failed:
                    finished += 1
                case let .answered(result):
                    finished += 1
                    answered += 1
                    if let result, Self.beats(result, best, order: order) { best = result }
                }
                if finished == providers.count { break }
            }
            group.cancelAll()
            if let best {
                NSLog("Inès lyrics: %@ (score %.1f)", best.provider, best.score)
            }
            // A miss only counts once everyone has had their say.
            return (best?.lyrics, best != nil || (answered > 0 && finished == providers.count))
        }
    }

    private static func beats(_ candidate: LyricsSearchResult, _ current: LyricsSearchResult?,
                              order: [String: Int]) -> Bool {
        guard let current else { return true }
        if candidate.score != current.score { return candidate.score > current.score }
        return (order[candidate.provider] ?? .max) < (order[current.provider] ?? .max)
    }

    // MARK: - Disk

    private lazy var directory: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = caches
            .appending(path: Bundle.main.bundleIdentifier ?? "Ines", directoryHint: .isDirectory)
            .appending(path: "Lyrics", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private func file(for key: String) -> URL? {
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return directory?.appending(path: "\(digest).json")
    }

    private func readDisk(_ key: String) -> Entry? {
        guard let url = file(for: key), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    private func writeDisk(_ entry: Entry, key: String) {
        guard let url = file(for: key), let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
