//
//  MotionVideoDownloader.swift
//  Inès
//
//  The wallpaper loops one animated cover for minutes on end. Streaming it
//  would re-fetch the HLS segments every loop (the sharp rungs run ~20 Mbps),
//  so the chosen rendition is saved once as a plain local MP4 and looped from
//  disk. Apple's motion renditions are fragmented MP4: either one file
//  addressed by byte ranges (that file *is* the MP4), or an init segment plus
//  media segments, which concatenate into one.
//

import CryptoKit
import Foundation

nonisolated enum MotionVideoDownloader {

    nonisolated enum DownloadError: Error {
        case status(Int)
        case unsupportedPlaylist
    }

    /// A local MP4 of the rendition `AppleMusicCatalog.variant` picks for
    /// `minWidth`, reusing an earlier download of the same rendition. Kept in
    /// `folder` of the caches, which holds the most recent few.
    static func download(master: URL, minWidth: Int, folder: String = "MotionWallpapers") async throws -> URL {
        let variant = await AppleMusicCatalog.variant(of: master, minWidth: minWidth)
        let directory = try cacheDirectory(folder)
        let file = directory.appending(path: "\(stableName(for: variant.absoluteString)).mp4")

        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: file.path) {
            // Mark as recently used, for pruning.
            try? fileManager.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
            return file
        }

        let playlist = try await text(at: variant)
        let parts = try segments(in: playlist, base: variant)

        let partial = directory.appending(path: "\(UUID().uuidString).part")
        defer { try? fileManager.removeItem(at: partial) }

        if Set(parts.map(\.url)).count == 1 {
            // One byte-ranged file: download it whole.
            let (downloaded, response) = try await URLSession.shared.download(from: parts[0].url)
            try check(response)
            try fileManager.moveItem(at: downloaded, to: partial)
        } else {
            fileManager.createFile(atPath: partial.path, contents: nil)
            let handle = try FileHandle(forWritingTo: partial)
            defer { try? handle.close() }
            for part in parts {
                try Task.checkCancellation()
                var request = URLRequest(url: part.url)
                if let range = part.range {
                    request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
                }
                let (data, response) = try await URLSession.shared.data(for: request)
                try check(response)
                try handle.write(contentsOf: data)
            }
        }

        try Task.checkCancellation()
        if fileManager.fileExists(atPath: file.path) { return file }  // a parallel download won
        try fileManager.moveItem(at: partial, to: file)
        prune(directory, keeping: file)
        return file
    }

    // MARK: - Playlist

    nonisolated private struct Segment {
        var url: URL
        var range: Range<Int>?
    }

    /// The init segment (EXT-X-MAP) and media segments, in play order.
    private static func segments(in playlist: String, base: URL) throws -> [Segment] {
        // A master playlist means variant selection failed; encrypted or
        // MPEG-TS media can't be concatenated into a playable MP4.
        guard !playlist.contains("#EXT-X-STREAM-INF"),
              !playlist.contains("#EXT-X-KEY:METHOD=AES"),
              !playlist.contains("#EXT-X-KEY:METHOD=SAMPLE")
        else { throw DownloadError.unsupportedPlaylist }

        var segments: [Segment] = []
        /// Where a range without an explicit offset starts, per file.
        var nextOffset: [URL: Int] = [:]
        var pending: (length: Int, offset: Int?)?

        func range(length: Int, offset: Int?, in url: URL) -> Range<Int> {
            let start = offset ?? nextOffset[url] ?? 0
            nextOffset[url] = start + length
            return start..<(start + length)
        }

        for raw in playlist.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-MAP:") {
                guard let uri = line.firstMatch(of: #/URI="([^"]+)"/#)?.1,
                      let url = URL(string: String(uri), relativeTo: base)?.absoluteURL
                else { continue }
                var segment = Segment(url: url)
                if let byteRange = line.firstMatch(of: #/BYTERANGE="(\d+)(?:@(\d+))?"/#) {
                    segment.range = range(length: Int(byteRange.1) ?? 0, offset: byteRange.2.flatMap { Int($0) }, in: url)
                }
                segments.append(segment)
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                if let byteRange = line.firstMatch(of: #/BYTERANGE:(\d+)(?:@(\d+))?/#) {
                    pending = (Int(byteRange.1) ?? 0, byteRange.2.flatMap { Int($0) })
                }
            } else if !line.isEmpty, !line.hasPrefix("#") {
                guard let url = URL(string: line, relativeTo: base)?.absoluteURL else { continue }
                var segment = Segment(url: url)
                if let pending {
                    segment.range = range(length: pending.length, offset: pending.offset, in: url)
                }
                pending = nil
                segments.append(segment)
            }
        }

        guard !segments.isEmpty,
              !segments.contains(where: { $0.url.pathExtension.lowercased() == "ts" })
        else { throw DownloadError.unsupportedPlaylist }
        return segments
    }

    // MARK: - Storage

    /// Most recent videos kept on disk (a few tens of MB each).
    private static let keepCount = 12

    static func cacheDirectory(_ folder: String) throws -> URL {
        let base = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = base
            .appending(path: Bundle.main.bundleIdentifier ?? "Ines")
            .appending(path: folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func prune(_ directory: URL, keeping current: URL) {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let videos = files
            .filter { $0.pathExtension == "mp4" && $0 != current }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        for (file, _) in videos.dropFirst(keepCount - 1) {
            try? fileManager.removeItem(at: file)
        }
    }

    static func stableName(for string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Network

    private static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw DownloadError.status(status) }
    }

    private static func text(at url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: url)
        try check(response)
        return String(decoding: data, as: UTF8.self)
    }
}
