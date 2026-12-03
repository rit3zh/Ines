//
//  SpotifyLibrary.swift
//  Inès
//
//  Liked Songs for Spotify. Its AppleScript dictionary can't read or change
//  them, but the app ships its own command-line tool (`spotify_cli`, inside
//  Spotify.app, as Canapé uses) that talks to the running client: no sign-in
//  of our own, no Web API. `library contains` answers in ~150 ms.
//

import AppKit

nonisolated enum SpotifyLibrary {
    /// Tracks and episodes can be liked; local files and ads can't.
    static func handles(_ uri: String) -> Bool {
        uri.hasPrefix("spotify:track:") || uri.hasPrefix("spotify:episode:")
    }

    /// Whether it's in Liked Songs; nil if that can't be told.
    static func isSaved(_ uri: String) async -> Bool? {
        guard handles(uri),
              let data = await run(["library", "contains", uri, "--format", "json"]),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contains = json["contains"] as? [String: Any]
        else { return nil }
        return contains[uri] as? Bool
    }

    /// Adds it to (or removes it from) Liked Songs; whether that worked.
    @discardableResult
    static func setSaved(_ saved: Bool, uri: String) async -> Bool {
        guard handles(uri) else { return false }
        return await run(["library", saved ? "add" : "remove", uri]) != nil
    }

    private static var executable: URL? {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: PlayerSource.spotify.bundleIdentifier)
        else { return nil }
        let url = app.appending(path: "Contents/MacOS/spotify_cli")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// Runs the tool off the main thread; its output, or nil if it failed or
    /// took too long.
    private static func run(_ arguments: [String], timeout: TimeInterval = 5) async -> Data? {
        guard let executable else { return nil }
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { process in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: process.terminationStatus == 0 ? data : nil)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }
}
