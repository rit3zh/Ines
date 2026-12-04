//
//  NowPlayingService.swift
//  Inès
//
//  Spotify and Apple Music both broadcast a distributed notification on every
//  playback change. We use those as triggers and then ask the player over
//  AppleScript for the full picture (position, artwork), which also covers the
//  initial state at launch when no notification has fired yet.
//

import Foundation
import AppKit
import Observation
import SwiftUI

@Observable
final class NowPlayingService {
    /// What to show. Prefers whichever player is actually playing.
    private(set) var track: NowPlaying?
    /// The current track's cover; nil while it loads (so it's never the
    /// last album's — `WallpaperController` relies on that).
    private(set) var artwork: NSImage? {
        didSet { if let artwork { cardArtwork = artwork } }
    }
    /// What the card shows: like `artwork`, but the last cover stays up while
    /// the next one loads, so a song change dissolves cover to cover instead
    /// of flashing the empty placeholder in between.
    private(set) var cardArtwork: NSImage?
    /// Bright, legible accent pulled from the artwork.
    private(set) var accent: Color = .white
    /// Whether the current track is explicit (looked up; false when unknown).
    private(set) var isExplicit = false
    /// Players the user has blocked under System Settings › Privacy & Security › Automation.
    private(set) var deniedSources: Set<PlayerSource> = []

    /// Artwork mode, toggled by clicking the cover: the cover animates and the
    /// artwork becomes the wallpaper (see `WallpaperController`), following
    /// every song change. Sticks across launches until clicked off.
    private(set) var showsMotionArtwork = UserDefaults.standard.bool(forKey: SettingsKey.motionArtwork)
    /// Apple Music's animated cover (a small stream) for the current album,
    /// while `showsMotionArtwork` is on and Apple has one — Spotify tracks too.
    private(set) var motionArtwork: URL?
    private(set) var isLoadingMotionArtwork = false
    /// Bumped when a click found no animated cover, so the card can say so.
    private(set) var motionArtworkMisses = 0
    /// What Apple Music has for the album `albumVisualsKey` names (nil: no
    /// match). Only set while `showsMotionArtwork` is on.
    private(set) var albumVisuals: AlbumVisuals?
    /// The album (`albumKey(for:)`) `albumVisuals` was looked up for. Lags
    /// behind the track while a new lookup runs.
    private(set) var albumVisualsKey: String?

    @ObservationIgnored private var states: [PlayerSource: NowPlaying] = [:]
    @ObservationIgnored private var lastActive: [PlayerSource: Date] = [:]
    @ObservationIgnored private var artworkCache: [String: (image: NSImage, accent: Color)] = [:]
    @ObservationIgnored private var artworkKey: String?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var explicitCache: [String: Bool] = [:]
    @ObservationIgnored private var explicitKey: String?
    @ObservationIgnored private var explicitTask: Task<Void, Never>?
    /// Definitive answers only (a match, or none); errors aren't cached.
    @ObservationIgnored private var visualsCache: [String: LookedUpVisuals] = [:]
    @ObservationIgnored private var motionKey: String?
    @ObservationIgnored private var motionTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Spotify's Liked Songs, as last read or set (see `SpotifyLibrary`),
    /// by track URI: a refresh shows the heart right away from here while
    /// the tool is asked again.
    @ObservationIgnored private var spotifyLiked: [String: Bool] = [:]
    /// Bumped by every like or unlike, so an answer to a question asked
    /// before it doesn't undo it.
    @ObservationIgnored private var spotifyLikeRevision = 0
    #if DEBUG
    @ObservationIgnored private var previewTrack: NowPlaying?

    /// A stand-in track for the lock overlay preview (see
    /// `LockScreenController.runPreview`), so it can be looked at with nothing
    /// playing. The players are ignored while it's set.
    func showPreviewTrack(title: String, artist: String, artwork image: NSImage?) {
        let track = NowPlaying(
            source: .music, id: "preview", title: title, artist: artist, album: title,
            duration: 263, position: 22, isPlaying: true, shuffle: false, repeatMode: .off,
            artworkURL: nil, isFavorite: false, fetchedAt: .now
        )
        previewTrack = track
        self.track = track
        artwork = image
    }
    #endif

    func start() {
        guard observers.isEmpty else { return }

        let distributed = DistributedNotificationCenter.default()
        for source in PlayerSource.allCases {
            observers.append(distributed.addObserver(
                forName: source.playbackNotification, object: nil, queue: .main
            ) { [weak self] note in
                let state = note.userInfo?["Player State"] as? String
                MainActor.assumeIsolated { self?.playerDidChange(source, reportedState: state) }
            })
        }

        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let source = PlayerSource.allCases.first(where: { $0.bundleIdentifier == bundleID }) else { return }
                self?.states[source] = nil
                self?.recompute()
            }
        })

        refreshAll()
    }

    func refreshAll() {
        for source in PlayerSource.allCases {
            Task { await refresh(source) }
        }
    }

    func send(_ control: PlayerControl) {
        guard var current = track else { return }
        let source = current.source

        // Reflect the change immediately; the player confirms it a moment later.
        let now = Date.now
        switch control {
        case let .seek(seconds):
            current.position = min(max(0, seconds), current.duration)
            current.fetchedAt = now
        case .playPause:
            current.position = current.elapsed(at: now)
            current.fetchedAt = now
            current.isPlaying.toggle()
        case .toggleShuffle:
            current.shuffle.toggle()
        case .cycleRepeat:
            current.repeatMode = current.repeatMode.next(for: source)
        case .toggleFavorite:
            let liked = !(current.isFavorite ?? false)
            current.isFavorite = liked
            if source == .spotify {
                spotifyLiked[current.id] = liked
                spotifyLikeRevision += 1
            }
        case .next, .previous:
            break
        }
        states[source] = current
        lastActive[source] = now
        recompute()

        let trackID = current.id
        let liked = current.isFavorite ?? false
        Task {
            if case .toggleFavorite = control, source == .spotify {
                // Not scriptable: through Spotify's own tool.
                await SpotifyLibrary.setSaved(liked, uri: trackID)
            } else {
                await PlayerScripts.send(control, to: source)
            }
            // The player's own notification usually beats this, but not for every action.
            try? await Task.sleep(for: .milliseconds(300))
            await refresh(source)
        }
    }

    /// Clicking the cover: artwork mode on or off.
    func toggleMotionArtwork() {
        setShowsMotionArtwork(!showsMotionArtwork)
    }

    func setShowsMotionArtwork(_ on: Bool) {
        guard on != showsMotionArtwork else { return }
        showsMotionArtwork = on
        UserDefaults.standard.set(on, forKey: SettingsKey.motionArtwork)
        motionKey = nil
        updateMotionArtwork(for: track, userInitiated: on)
    }

    /// One key per album, whichever player it's in: Spotify and Music share covers.
    static func albumKey(for track: NowPlaying) -> String {
        "\(track.artist)|\(track.album.isEmpty ? track.title : track.album)".lowercased()
    }

    /// What the card needs to show the animated cover. `isLive` is false while
    /// the card's window is off screen, so the video doesn't play to no one.
    func motion(isLive: Bool) -> MotionArtworkState {
        MotionArtworkState(
            url: motionArtwork,
            isLoading: isLoadingMotionArtwork,
            misses: motionArtworkMisses,
            isLive: isLive
        )
    }

    /// Seeking in the player itself announces nothing: reads the playing
    /// player again and takes its position if it jumped (or it paused).
    /// Quiet otherwise, so the song isn't republished every few seconds.
    func resyncPosition() async {
        guard let current = track, current.isPlaying, current.source.isRunning,
              let fresh = try? await PlayerScripts.fetch(current.source),
              fresh.id == current.id, track?.id == current.id
        else { return }
        let now = Date.now
        guard abs(fresh.elapsed(at: now) - current.elapsed(at: now)) > 1.5 || fresh.isPlaying != current.isPlaying else { return }
        var updated = fresh
        updated.isFavorite = states[current.source]?.isFavorite ?? current.isFavorite
        states[current.source] = updated
        recompute()
    }

    // MARK: - Private

    private func playerDidChange(_ source: PlayerSource, reportedState: String?) {
        lastActive[source] = .now
        if reportedState == "Stopped" {
            states[source] = nil
            recompute()
        } else {
            Task { await refresh(source) }
        }
    }

    private func refresh(_ source: PlayerSource) async {
        guard source.isRunning else {
            states[source] = nil
            recompute()
            return
        }
        do {
            var snapshot = try await PlayerScripts.fetch(source)
            if source == .spotify, let id = snapshot?.id {
                snapshot?.isFavorite = spotifyLiked[id]
                checkSpotifyLiked(id)
            }
            states[source] = snapshot
            deniedSources.remove(source)
            if snapshot?.isPlaying == true, lastActive[source] == nil {
                lastActive[source] = .now
            }
        } catch let error as AppleScriptError where error.isPermissionDenied {
            deniedSources.insert(source)
        } catch {
            // A one-off failure (the player busy mid-skip, a timeout) keeps the
            // last state rather than blinking the card away; quitting the
            // player clears it (see the termination observer above).
            NSLog("Inès: couldn't read \(source.displayName): \(error)")
        }
        recompute()
    }

    /// Asks Spotify whether its track is liked, and shows the answer.
    private func checkSpotifyLiked(_ id: String) {
        guard SpotifyLibrary.handles(id) else { return }
        let revision = spotifyLikeRevision
        Task {
            guard let liked = await SpotifyLibrary.isSaved(id), revision == spotifyLikeRevision else { return }
            spotifyLiked[id] = liked
            guard states[.spotify]?.id == id, states[.spotify]?.isFavorite != liked else { return }
            states[.spotify]?.isFavorite = liked
            recompute()
        }
    }

    private func recompute() {
        #if DEBUG
        if previewTrack != nil { return }
        #endif
        let all = Array(states.values)
        let playing = all.filter(\.isPlaying)
        let pool = playing.isEmpty ? all : playing
        let pick = pool.max {
            (lastActive[$0.source] ?? .distantPast) < (lastActive[$1.source] ?? .distantPast)
        }
        if track != pick { track = pick }
        updateArtwork(for: pick)
        updateExplicit(for: pick)
        updateMotionArtwork(for: pick)
    }

    private func updateMotionArtwork(for track: NowPlaying?, userInitiated: Bool = false) {
        guard showsMotionArtwork else {
            motionTask?.cancel()
            motionKey = nil
            motionArtwork = nil
            isLoadingMotionArtwork = false
            albumVisuals = nil
            albumVisualsKey = nil
            return
        }
        // Nothing playing: keep the last album's visuals (and wallpaper).
        guard let track else { return }

        let key = Self.albumKey(for: track)
        guard key != motionKey else { return }
        motionKey = key
        motionTask?.cancel()

        if let cached = visualsCache[key] {
            isLoadingMotionArtwork = false
            settleVisuals(cached, for: key, userInitiated: userInitiated)
            return
        }

        motionArtwork = nil
        isLoadingMotionArtwork = true
        motionTask = Task {
            var found: LookedUpVisuals?
            do {
                let visuals = try await AppleMusicCatalog.albumVisuals(
                    title: track.title, artist: track.artist, album: track.album
                )
                var cover: URL?
                if let video = visuals?.coverVideo {
                    // The cover is 58pt (116px on Retina); Apple's smallest rung
                    // is already about that, so this takes the lightest stream.
                    cover = await AppleMusicCatalog.variant(of: video.master, minWidth: 240)
                }
                found = LookedUpVisuals(visuals: visuals, coverVideo: cover)
            } catch {
                found = nil
            }
            guard !Task.isCancelled, motionKey == key else { return }
            isLoadingMotionArtwork = false
            if let found {
                if visualsCache.count > 128 { visualsCache.removeAll() }
                visualsCache[key] = found
                settleVisuals(found, for: key, userInitiated: userInitiated)
            } else {
                // Network / API trouble: the wallpaper falls back to the
                // player's cover; try again on the next refresh or click.
                motionKey = nil
                settleVisuals(LookedUpVisuals(visuals: nil, coverVideo: nil), for: key, userInitiated: userInitiated)
            }
        }
    }

    private func settleVisuals(_ found: LookedUpVisuals, for key: String, userInitiated: Bool) {
        albumVisuals = found.visuals
        albumVisualsKey = key
        motionArtwork = found.coverVideo
        if found.coverVideo == nil, userInitiated {
            motionArtworkMisses += 1
        }
    }

    private func updateExplicit(for track: NowPlaying?) {
        let key = track.map { "\($0.artist)|\($0.title)" }
        guard key != explicitKey else { return }
        explicitKey = key
        explicitTask?.cancel()

        guard let track, let key else {
            isExplicit = false
            return
        }
        if let cached = explicitCache[key] {
            isExplicit = cached
            return
        }
        isExplicit = false
        explicitTask = Task {
            let found = await ExplicitLookup.isExplicit(title: track.title, artist: track.artist)
            guard !Task.isCancelled, explicitKey == key else { return }
            if let found {
                if explicitCache.count > 256 { explicitCache.removeAll() }
                explicitCache[key] = found
            }
            isExplicit = found ?? false
        }
    }

    private func updateArtwork(for track: NowPlaying?) {
        guard let track else {
            artworkTask?.cancel()
            artworkKey = nil
            artwork = nil
            cardArtwork = nil
            accent = .white
            return
        }

        let key = track.artworkKey
        guard key != artworkKey else { return }
        artworkKey = key
        artworkTask?.cancel()

        if let cached = artworkCache[key] {
            artwork = cached.image
            accent = cached.accent
            return
        }

        artwork = nil
        accent = .white
        artworkTask = Task {
            let data = await ArtworkLoader.load(for: track)
            guard !Task.isCancelled, artworkKey == key else { return }
            let image = data.flatMap(NSImage.init(data:))
            let tint = image.flatMap(ArtworkPalette.accent(from:)) ?? .white
            if let image {
                if artworkCache.count > 64 { artworkCache.removeAll() }
                artworkCache[key] = (image, tint)
            }
            artwork = image
            if image == nil { cardArtwork = nil }
            accent = tint
        }
    }
}

/// One album lookup: Apple Music's visuals (nil: no match) and the small
/// stream picked for the card's animated cover.
private struct LookedUpVisuals {
    var visuals: AlbumVisuals?
    var coverVideo: URL?
}
