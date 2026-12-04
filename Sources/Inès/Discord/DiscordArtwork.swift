//
//  DiscordArtwork.swift
//  Inès
//
//  The pictures and links a Discord presence points at. Discord shows any
//  public image URL as the presence's picture, and plays it if it's a GIF,
//  so for the animated cover Inès turns Apple's motion artwork (a looping
//  video) into a GIF and puts it on a temporary host (`DiscordArtworkHost`).
//  The still cover is Spotify's or Apple's own CDN link; links to the song
//  come from Spotify's track ID or the iTunes search.
//

import AppKit
import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum DiscordArtwork {

    // MARK: - Still cover

    /// A public URL of the track's cover, for Discord to fetch.
    static func stillURL(for track: NowPlaying, visuals: AlbumVisuals?) async -> URL? {
        if track.source == .spotify, let url = track.artworkURL, url.scheme == "https" {
            return url
        }
        if let url = visuals?.artwork?.url(width: 600) {
            return url
        }
        return await ArtworkLoader.iTunesArtworkURL(
            artist: track.artist, album: track.album.isEmpty ? track.title : track.album, size: 600
        )
    }

    // MARK: - Animated cover

    /// The GIF of `video` (an album's square motion cover), made once and kept.
    @concurrent
    static func gif(of video: URL) async throws -> URL {
        let directory = try MotionVideoDownloader.cacheDirectory(folder)
        // (The suffix names the encoding, so older, choppier GIFs aren't reused.)
        let file = directory.appending(path: "\(MotionVideoDownloader.stableName(for: video.absoluteString))-\(format).gif")
        if FileManager.default.fileExists(atPath: file.path) { return file }

        // The lightest rung that's still sharper than the GIF.
        let movie = try await MotionVideoDownloader.download(master: video, minWidth: side + 20, folder: folder)
        let partial = directory.appending(path: "\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: partial) }
        try await encode(movie, to: partial)
        try Task.checkCancellation()
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.moveItem(at: partial, to: file)
        }
        prune(directory, keeping: file)
        return file
    }

    /// Where Discord's pictures are cached.
    private static let folder = "DiscordArtwork"
    private static let format = "v2"
    /// Pixels square: sharp in the profile card's ~120pt picture at 2x. A
    /// 16 s loop at 30 fps comes to 4–9 MB (Discord takes it, and its proxy
    /// keeps every frame and delay, resized or not).
    private static let side = 240
    /// As smooth as the cover itself (they're made at 30 fps), no more.
    private static let maxFramesPerSecond = 30.0
    /// The longest stretch kept: most motion covers loop well within it.
    private static let longest = 16.0

    /// Every frame of the video, in order (read straight through, not
    /// sought one by one: a second or so for 480 frames), cut to a centred
    /// square and scaled down, each held for as long as the video holds it.
    @concurrent
    private static func encode(_ movie: URL, to output: URL) async throws {
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0,
              let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw CocoaError(.fileReadCorruptFile) }
        let nominal = Double(try await track.load(.nominalFrameRate))
        let length = min(duration, longest)
        let fps = min(nominal > 0 ? nominal : maxFramesPerSecond, maxFramesPerSecond)
        let step = 1 / fps

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: length, preferredTimescale: 600))
        let frames = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        frames.alwaysCopiesSampleData = false
        reader.add(frames)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        defer { reader.cancelReading() }

        let capacity = Int((length * fps).rounded(.up)) + 1
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, capacity, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)

        // GIF delays are whole hundredths of a second: each frame's is
        // rounded on the video's own timeline (3, 4, 3, 3, 4… at 30 fps), so
        // the loop keeps the video's rhythm rather than drifting.
        var added = 0
        func add(_ image: CGImage, from start: Double, to end: Double) {
            let hundredths = max(2, Int((end * 100).rounded()) - Int((start * 100).rounded()))
            let delay = Double(hundredths) / 100
            CGImageDestinationAddImage(destination, image, [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay,
                ],
            ] as CFDictionary)
            added += 1
        }

        let context = CIContext(options: [.cacheIntermediates: false])
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        var held: (image: CGImage, time: Double)?
        var next = 0.0
        while added < capacity - 1, let sample = frames.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            // Faster than 30 fps: skip frames to keep to it.
            guard time + 0.002 >= next, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            while next <= time + 0.002 { next += step }

            var image = CIImage(cvPixelBuffer: pixels)
            let s = min(image.extent.width, image.extent.height)
            let square = CGRect(x: image.extent.midX - s / 2, y: image.extent.midY - s / 2, width: s, height: s)
            image = image.cropped(to: square)
                .transformed(by: CGAffineTransform(translationX: -square.minX, y: -square.minY))
                .applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: CGFloat(side) / s, kCIInputAspectRatioKey: 1,
                ])
            guard let frame = context.createCGImage(image, from: CGRect(x: 0, y: 0, width: side, height: side), format: .RGBA8, colorSpace: sRGB) else { continue }

            if let held { add(held.image, from: held.time, to: time) }
            held = (frame, time)
        }
        if let held { add(held.image, from: held.time, to: max(length, held.time + step)) }
        guard added > 0, CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Keeps the most recent GIFs (up to ~9 MB each) and videos.
    private static func prune(_ directory: URL, keeping current: URL) {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for ext in ["gif", "mp4"] {
            let old = files
                .filter { $0.pathExtension == ext && $0 != current }
                .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
                .sorted { $0.1 > $1.1 }
                .dropFirst(ext == "gif" ? 10 : 24)
            for (file, _) in old { try? fileManager.removeItem(at: file) }
        }
    }

    // MARK: - Links

    /// The song on its service, for the presence's button.
    static func trackLink(for track: NowPlaying) async -> URL? {
        switch track.source {
        case .spotify:
            // "spotify:track:<id>"; local files have no link.
            let parts = track.id.split(separator: ":")
            guard parts.count == 3, parts[1] == "track" else { return nil }
            return URL(string: "https://open.spotify.com/track/\(parts[2])")
        case .music:
            return await appleMusicLink(title: track.title, artist: track.artist)
        }
    }

    private static func appleMusicLink(title: String, artist: String) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]]
        else { return nil }
        let wanted = title.lowercased()
        let pick = results.first { ($0["trackName"] as? String)?.lowercased() == wanted } ?? results.first
        return (pick?["trackViewUrl"] as? String).flatMap(URL.init(string:))
    }

    // MARK: - Badge

    /// A logo for the badge (Discord draws it in a small circle) as a PNG
    /// on disk, made once: the app icon without the margin macOS icons keep
    /// around their shape, so it fills the circle.
    static func logo(_ name: String, image: NSImage?) throws -> URL {
        let directory = try MotionVideoDownloader.cacheDirectory(folder)
        let file = directory.appending(path: "logo-\(name)-v1.png")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let image else { throw CocoaError(.fileNoSuchFile) }

        let pixels = 256
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        // macOS icons sit in the middle 824 of 1024 points.
        let full = CGFloat(pixels) * 1024 / 824
        let inset = (full - CGFloat(pixels)) / 2
        image.draw(in: NSRect(x: -inset, y: -inset, width: full, height: full))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: file, options: .atomic)
        return file
    }
}

// MARK: - Hosting

/// Where the GIF goes for Discord to fetch. Signed in to Discord
/// (`DiscordAuth`), it goes to Discord itself: an ephemeral attachment of
/// the Inès application on Discord's CDN, so the profile shows it the
/// moment it's set. Otherwise Litterbox, catbox.moe's temporary host:
/// anonymous (only the GIF is sent) and gone after a day. Each GIF is put
/// up once per host and its link reused until near expiry.
nonisolated enum DiscordArtworkHost {
    nonisolated enum UploadError: Error {
        case status(Int)
        case unexpectedReply(String)
        /// Discord turned the token down.
        case unauthorized
    }

    /// What the host is told the file is: a GIF ("artwork.gif") or a PNG ("logo.png").
    private static func uploadName(_ file: URL) -> String { file.pathExtension == "png" ? "logo.png" : "artwork.gif" }
    private static func mimeType(_ file: URL) -> String { file.pathExtension == "png" ? "image/png" : "image/gif" }

    // MARK: Discord

    private static let discordAPI = "https://discord.com/api/v10/applications"

    /// A link Discord can show for `file`, uploading it as an attachment of
    /// `application` with the signed-in user's `token`.
    @concurrent
    static func discordURL(for file: URL, application: String, token: String) async throws -> URL {
        let key = "discord-external|\(file.lastPathComponent)"
        if let known = loadUploads()[key], known.isFresh { return known.url }

        let boundary = "ines-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(uploadName(file))\"\r\nContent-Type: \(mimeType(file))\r\n\r\n".utf8))
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: URL(string: "\(discordAPI)/\(application)/attachment")!, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 401 else { throw UploadError.unauthorized }
        guard status == 200 || status == 201 else {
            NSLog("Inès: Discord attachment upload \(status): \(String(decoding: data.prefix(300), as: UTF8.self))")
            throw UploadError.status(status)
        }
        struct Reply: Decodable {
            struct Attachment: Decodable { var url: URL }
            var attachment: Attachment
        }
        guard let attachment = try? JSONDecoder().decode(Reply.self, from: data).attachment else {
            throw UploadError.unexpectedReply(String(decoding: data.prefix(120), as: UTF8.self))
        }
        let uploaded = attachment.url

        // Signed CDN links say when they run out (`ex`, hex seconds).
        let expires = URLComponents(url: uploaded, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "ex" }?.value
            .flatMap { UInt64($0, radix: 16) }
            .map { Date(timeIntervalSince1970: TimeInterval($0)) }
            ?? .now.addingTimeInterval(3 * 3600)

        // Given its own CDN's link, Discord rewrites it to a media-proxy path
        // without the signature (`ex`, `is`, `hm`), which the proxy refuses,
        // so the profile shows a "?"; an `mp:` path of our own it drops. With
        // the port spelled out the link reads as an outside one: Discord
        // proxies it as `mp:external/…`, signature and all, and it plays.
        var components = URLComponents(url: uploaded, resolvingAgainstBaseURL: false)
        components?.port = 443
        let url = components?.url ?? uploaded

        var uploads = loadUploads().filter { $0.value.isFresh }
        uploads[key] = Upload(url: url, date: .now, expires: expires)
        saveUploads(uploads)
        return url
    }

    // MARK: Litterbox

    private static let endpoint = URL(string: "https://litterbox.catbox.moe/resources/internals/api.php")!
    /// How long the host keeps it…
    private static let retention = "24h"
    /// …and how long a link is reused: well short of that, as Discord
    /// fetches it again now and then.
    private static let reuseFor: TimeInterval = 20 * 3600

    private nonisolated struct Upload: Codable {
        var url: URL
        var date: Date
        /// When the host drops it (Discord's links say); else `reuseFor` after `date`.
        var expires: Date?

        var isFresh: Bool {
            if let expires { return expires.timeIntervalSinceNow > 1800 }
            return Date.now.timeIntervalSince(date) < reuseFor
        }
    }

    /// A public link to `file`, putting it up if there's no fresh one.
    @concurrent
    static func publicURL(for file: URL) async throws -> URL {
        let key = file.lastPathComponent
        var uploads = loadUploads()
        if let known = uploads[key], known.isFresh {
            return known.url
        }

        let boundary = "ines-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("reqtype", "fileupload")
        field("time", retention)
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"fileToUpload\"; filename=\"\(uploadName(file))\"\r\nContent-Type: \(mimeType(file))\r\n\r\n".utf8))
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("Ines/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw UploadError.status(status) }
        let reply = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard reply.hasPrefix("https://"), let url = URL(string: reply) else {
            throw UploadError.unexpectedReply(String(reply.prefix(120)))
        }

        uploads = loadUploads().filter { $0.value.isFresh }
        uploads[key] = Upload(url: url, date: .now)
        saveUploads(uploads)
        return url
    }

    private static var ledger: URL? {
        try? MotionVideoDownloader.cacheDirectory("DiscordArtwork").appending(path: "uploads.json")
    }

    private static func loadUploads() -> [String: Upload] {
        guard let ledger, let data = try? Data(contentsOf: ledger) else { return [:] }
        return (try? JSONDecoder().decode([String: Upload].self, from: data)) ?? [:]
    }

    private static func saveUploads(_ uploads: [String: Upload]) {
        guard let ledger, let data = try? JSONEncoder().encode(uploads) else { return }
        try? data.write(to: ledger, options: .atomic)
    }
}
