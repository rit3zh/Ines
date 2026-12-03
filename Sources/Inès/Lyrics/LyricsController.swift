//
//  LyricsController.swift
//  Inès
//
//  The lock screen's lyrics: whether they're on (the card's lyrics button),
//  and the synced lyrics of the song playing, looked up as the song changes
//  (see `LyricsFetcher`).
//
//  Lyrics are part of artwork mode: turning them on turns artwork mode on,
//  and turning artwork mode off takes them with it. While they're up the
//  lock screen shows the cover screen with the cover moved aside and the
//  lyrics beside it (see `LockLyricsView`). In artwork mode the lyrics are
//  looked up even while hidden, so the button brings them up at once.
//

import Foundation
import Observation

@Observable
final class LyricsController {
    /// The user has turned lyrics on. Sticks across launches, as artwork mode does.
    private(set) var isEnabled = UserDefaults.standard.bool(forKey: SettingsKey.lockLyrics)
    /// The song playing's lyrics; nil while they're looked up, or if there are none.
    private(set) var lyrics: SyncedLyrics?
    /// The song playing's lyrics are being looked up.
    private(set) var isLoading = false
    /// The lyrics are up: on, in artwork mode, with a song playing that has
    /// lyrics (or might: they're still being looked up).
    private(set) var isShowing = false {
        didSet { if isShowing != oldValue { onShowingChange?(isShowing) } }
    }

    /// Told in the same turn as `isShowing` changes, so the wallpaper can
    /// rearrange itself in the same frame (see `WallpaperController.setShowsLyrics`).
    @ObservationIgnored var onShowingChange: ((Bool) -> Void)?

    @ObservationIgnored private let service: NowPlayingService
    /// The song `lyrics` are (being) looked up for.
    @ObservationIgnored private var songKey: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false
    #if DEBUG
    /// The lock preview drives it itself (see `LockScreenController.runPreview`).
    @ObservationIgnored private var isPreviewing = false
    #endif

    init(service: NowPlayingService) {
        self.service = service
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        trackService()
        update()
    }

    /// The card's lyrics button.
    func toggle() {
        setEnabled(!isEnabled)
    }

    func setEnabled(_ on: Bool) {
        guard on != isEnabled else { return }
        isEnabled = on
        UserDefaults.standard.set(on, forKey: SettingsKey.lockLyrics)
        // Lyrics live in artwork mode.
        if on, !service.showsMotionArtwork { service.setShowsMotionArtwork(true) }
        update()
    }

    // MARK: - Following the music

    private func trackService() {
        withObservationTracking {
            _ = service.track
            _ = service.showsMotionArtwork
        } onChange: {
            // Fires before the change lands; read the new values a beat later.
            Task { @MainActor in
                self.trackService()
                self.update()
            }
        }
    }

    private func update() {
        #if DEBUG
        if isPreviewing { return }
        #endif
        // Artwork mode went off: so do the lyrics.
        if isEnabled, !service.showsMotionArtwork {
            isEnabled = false
            UserDefaults.standard.set(false, forKey: SettingsKey.lockLyrics)
        }

        let wanted = isEnabled || service.showsMotionArtwork
        if !wanted {
            settle(key: nil)
        } else if let track = service.track {
            // Synced lyrics need a position to follow: not for streams.
            settle(key: track.duration > 0 ? LyricsQuery(track).cacheKey : nil, query: LyricsQuery(track))
        }
        // (Nothing playing for a moment: keep the last song's.)

        isShowing = isEnabled && service.showsMotionArtwork && service.track != nil
            && songKey != nil && (lyrics != nil || isLoading)
    }

    /// Looks up the lyrics for `key`'s song if they aren't the ones held.
    private func settle(key: String?, query: LyricsQuery? = nil) {
        guard key != songKey else { return }
        songKey = key
        task?.cancel()
        lyrics = nil
        guard let key, let query else {
            isLoading = false
            return
        }
        isLoading = true
        task = Task {
            let found = await LyricsFetcher.shared.lyrics(for: query)
            guard !Task.isCancelled, songKey == key else { return }
            lyrics = found
            isLoading = false
            update()
        }
    }

    // MARK: - Debug preview

    #if DEBUG
    /// Brings the lyrics up for the preview track, without touching the
    /// saved settings.
    func previewShow() async {
        guard let track = service.track else { return }
        isPreviewing = true
        isEnabled = true
        lyrics = nil
        isLoading = true
        isShowing = true
        let found = await LyricsFetcher.shared.lyrics(for: LyricsQuery(track))
        lyrics = found
        isLoading = false
        isShowing = found != nil
    }

    func previewHide() {
        isEnabled = false
        isShowing = false
    }
    #endif
}
