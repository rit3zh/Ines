//
//  WallpaperController.swift
//  Inès
//
//  Artwork mode, on the lock screen only. Clicking the cover turns the lock
//  screen into the album's own: the cover at full height in the middle, live
//  mirrored copies of it either side, and one progressive blur over the lot
//  (see `ArtworkCanvas`, `EdgeBlur`). Albums with an animated cover play it;
//  everything else shows the still cover, at full resolution from Apple
//  Music's catalog when it's there.
//
//  Until an animated cover is ready (it's downloading, or the album has
//  none) the lock screen shows the cover screen instead: the cover in the
//  middle over a soft gradient made from it (see `LockCoverScreen`). The
//  video blur-fades in over it once its first frame is up. An animated cover
//  that's already on disk goes straight up, with no cover screen first.
//
//  It's drawn entirely by the lock overlay, a window in a SkyLight space above
//  the lock screen (see `LockScreenController`), in the same window as the
//  card, so the card's glass refracts it live. Every change — on, off, song
//  to song, animated cover to still — is a crossfade.
//
//  The desktop gets its own take on the same artwork (see
//  `HomeScreenController`), from the same decoder.
//
//  No system state changes: the desktop picture is never touched.
//

import AppKit
import ImageIO
import SwiftUI

@Observable
final class WallpaperController {
    /// Artwork mode is on and its artwork is ready to show.
    private(set) var isActive = false
    /// The cover, as the cover screen shows it.
    private(set) var still: NSImage?
    /// A tiny version of `still`; drawn blown up and blurred, it's the cover
    /// screen's gradient.
    private(set) var backdrop: NSImage?
    /// The cover screen is up (no video yet, or none at all). Stays up under
    /// the video until the video fully covers it.
    private(set) var showsCover = false
    /// The cover screen was on screen when its picture last changed, so the
    /// change dissolves; otherwise (nobody could see it) it swaps in place.
    private(set) var coverChangeAnimates = false
    /// The cover screen is appearing beneath a video that still covers the
    /// whole screen: it's put up at once, fully formed, and the video then
    /// fades away off it. (Fading both at once let the lock screen, and the
    /// cover screen's black base, show through halfway: the black flash.)
    private(set) var coverAppearsUnderVideo = false
    /// Local MP4 of the animated cover, if the album has one.
    private(set) var video: URL? {
        didSet { if video != oldValue { videoDidChange() } }
    }
    /// The sticky player's own animated cover: Apple's tall (3:4) cut, on its
    /// own decoder (`playerDecoder`). nil: the player shows `video`.
    private(set) var playerVideo: URL?
    /// The tall cut's still (its preview frame), while the video loads.
    private(set) var playerStill: NSImage?
    private(set) var isLocked = false
    private(set) var isAsleep = false
    /// Some of the desktop's copy of the artwork is on screen (not covered
    /// by windows; see `HomeScreenController`).
    var homeIsVisible = false

    /// The lyrics are up on the lock screen (see `LyricsController`): the
    /// main display shows the cover screen, its cover moved aside for them,
    /// instead of the video.
    private(set) var showsLyrics = false
    /// The lyrics have gone and the video is coming back: the cover screen
    /// stays up beneath it until it covers the screen again, so the two
    /// never fade at once (see `coverAppearsUnderVideo`).
    private(set) var holdsCoverUnderVideo = false
    /// The main display's cover screen is up for the lyrics.
    var lyricsNeedCoverScreen: Bool { showsLyrics || holdsCoverUnderVideo }

    /// The artwork behind the clock is light: it's drawn in dark ink.
    private(set) var clockIsOnLight = false
    /// The artwork behind the card and the password label is light.
    private(set) var cardIsOnLight = false

    /// Something is (or is fading in as) the lock screen's wallpaper.
    var showsArtwork: Bool {
        isActive && (still != nil || video != nil)
    }

    /// The wallpaper rests with the music, like the cover does.
    var isPlaying: Bool { service.track?.isPlaying == true && !isAsleep }

    @ObservationIgnored let service: NowPlayingService
    /// The one decoder the lock overlay draws (see `WallpaperPlayer`).
    @ObservationIgnored let player = WallpaperPlayer()
    /// Decodes `playerVideo`, for the sticky player alone.
    @ObservationIgnored let playerDecoder = WallpaperPlayer()
    /// The album whose tall cut is up (or on its way).
    @ObservationIgnored private var playerAlbum: String?
    @ObservationIgnored private var playerTask: Task<Void, Never>?
    /// Downloaded animated covers by album, so turning artwork mode on for an
    /// album seen before plays it straight away. Persisted across launches.
    @ObservationIgnored private var knownVideos: [String: String] =
        UserDefaults.standard.dictionary(forKey: knownVideosKey) as? [String: String] ?? [:]
    private static let knownVideosKey = "WallpaperKnownVideos"
    /// The album (or cover) currently applied or being prepared.
    @ObservationIgnored private var appliedKey: String?
    /// The album whose artwork is up (or on its way up), so a new album
    /// gets the card's cover straight away.
    @ObservationIgnored private var shownAlbum: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var clearTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Measures the animated cover's frames (see `ToneProbe`).
    @ObservationIgnored private var toneProbe: ToneProbe?
    /// The latest lightness of each region, from the video and from the
    /// cover screen's gradient.
    @ObservationIgnored private var videoLuma: [ToneRegion: Double]?
    @ObservationIgnored private var stillLuma: [ToneRegion: Double]?
    @ObservationIgnored private var latches: [ToneRegion: ToneLatch] = [:]
    #if DEBUG
    /// The lock preview drives the look itself, without the music lookup.
    @ObservationIgnored private(set) var isPreviewing = false
    #endif

    static let fade: TimeInterval = 0.5
    static let fadeAnimation = Animation.easeInOut(duration: fade)

    init(service: NowPlayingService) {
        self.service = service
    }

    func start() {
        guard observers.isEmpty else { return }
        SoftBackdrop.warmUp()

        // An earlier build may have left the desktop picture swapped.
        LeftoverWallpaper.restoreIfNeeded()

        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLocked = true }
        })
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLocked = false }
        })

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isAsleep = true }
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isAsleep = false }
        })

        trackService()
        trackPlayback()
        apply()
    }

    // MARK: - Playback

    /// Plays while the music does and someone can see it: the lock overlay
    /// (unless the lyrics have it hidden, with no other display showing it),
    /// or the desktop.
    private func updatePlayback() {
        let lockShowsVideo = isLocked && !(showsLyrics && NSScreen.screens.count <= 1)
        player.isPlaying = isPlaying && (lockShowsVideo || homeIsVisible) && isActive && video != nil
        playerDecoder.isPlaying = isPlaying && homeIsVisible && isActive && playerVideo != nil
    }

    private func trackPlayback() {
        withObservationTracking {
            _ = isPlaying
            _ = isLocked
            _ = homeIsVisible
            _ = isActive
            _ = video
            _ = playerVideo
            _ = showsLyrics
        } onChange: {
            Task { @MainActor in
                self.trackPlayback()
                self.updatePlayback()
            }
        }
    }

    // MARK: - Following the music

    /// Re-applies whenever the mode, the album lookup or the player's cover changes.
    private func trackService() {
        withObservationTracking {
            _ = service.showsMotionArtwork
            _ = service.albumVisualsKey
            _ = service.albumVisuals
            _ = service.artwork
        } onChange: {
            // Fires before the change lands; read the new values a beat later.
            // (Strong capture: the controller lives as long as the app.)
            Task { @MainActor in
                self.trackService()
                self.apply()
            }
        }
    }

    private func apply() {
        #if DEBUG
        if isPreviewing { return }
        #endif
        guard service.showsMotionArtwork else {
            deactivate()
            return
        }
        guard let track = service.track else { return }
        let album = NowPlayingService.albumKey(for: track)

        // Instantly: the animated cover if it's on disk already, otherwise
        // the cover screen with the card's own cover (already in memory)
        // while the album is looked up and its sharp cover or video
        // downloads. They fade in over it when they arrive.
        if shownAlbum != album, let cover = service.artwork {
            shownAlbum = album
            clearTask?.cancel()
            let known = knownVideo(for: album)
            // Loaded before it's published, so the surface that appears for
            // it finds the player already on this file.
            if let known { player.load(known) }
            // The cover screen settles first, beneath what's showing; then the
            // video changes (crossfading to the new one, or fading off the
            // cover screen).
            updateCoverScreen(still: cover, shows: known == nil)
            video = known
            isActive = true
            if playerAlbum != album {
                // The last album's tall cut goes; this one's if it's on disk.
                playerAlbum = nil
                playerTask?.cancel()
                setPlayerArt(video: knownVideo(for: Self.tallKey(album)), still: nil)
            }
        }

        // The new album is still being looked up: keep what's up until
        // there's something to replace it with.
        guard let key = service.albumVisualsKey, key == album else { return }

        let visuals = service.albumVisuals
        preparePlayerArt(album: album, tall: visuals?.playerVideo)
        if let motion = visuals?.wallpaperVideo {
            let applyKey = "\(key)|motion"
            guard applyKey != appliedKey else { return }
            appliedKey = applyKey
            task?.cancel()
            task = Task { await prepareMotion(applyKey, album: album, motion: motion, artwork: visuals?.artwork) }
        } else if let artwork = visuals?.artwork {
            // The catalog's cover, sharp at full screen; the player's cover
            // if it doesn't download.
            let applyKey = "\(key)|still|catalog"
            guard applyKey != appliedKey else { return }
            appliedKey = applyKey
            task?.cancel()
            task = Task { await prepareStill(applyKey, artwork: artwork) }
        } else {
            // The player's cover, once it's here (it's cleared on every
            // album change, so this is never the last song's).
            guard let cover = service.artwork else { return }
            let applyKey = "\(key)|still|\(ObjectIdentifier(cover).hashValue)"
            guard applyKey != appliedKey else { return }
            appliedKey = applyKey
            task?.cancel()
            task = Task { show(applyKey, still: cover) }
        }
    }

    /// How sharp the cover screen's cover is fetched: it's about a third of
    /// the screen tall.
    private static var coverPixelWidth: Int {
        let height = NSScreen.screens.map { $0.frame.height * $0.backingScaleFactor }.max() ?? 1800
        return min(1400, Int(height * 0.5))
    }

    /// The screen's width in pixels (the widest display): the video fills it.
    private static var screenPixelWidth: Int {
        Int(NSScreen.screens.map { $0.frame.width * $0.backingScaleFactor }.max() ?? 2880)
    }

    private func prepareMotion(_ key: String, album: String, motion: AlbumVisuals.Video,
                               artwork: AlbumVisuals.Artwork?) async {
        // Filling the screen's width, so ask for the sharpest rendition up to
        // that (Apple tops out around 2048 px).
        async let downloaded = Self.download(motion, minWidth: Self.screenPixelWidth)

        // The sharp cover for the cover screen meanwhile, and for beside the
        // lyrics (where the video gives way to it).
        if let url = artwork?.url(width: Self.coverPixelWidth),
           let image = try? await Self.downloadImage(url) {
            guard !Task.isCancelled, appliedKey == key else { return }
            updateCoverScreen(still: image, shows: showsCover)
        }

        guard let video = await downloaded, !Task.isCancelled, appliedKey == key else { return }
        rememberVideo(video, for: album)
        guard video != self.video else { return }
        player.load(video)
        self.video = video
    }

    // MARK: - The sticky player's tall cut

    private static func tallKey(_ album: String) -> String { "\(album)|tall" }

    /// The card is at most ~400pt wide: about 800 px on Retina.
    private static let playerPixelWidth = 800

    private func preparePlayerArt(album: String, tall: AlbumVisuals.Video?) {
        guard playerAlbum != album else { return }
        playerAlbum = album
        playerTask?.cancel()
        guard let tall else {
            setPlayerArt(video: nil, still: nil)
            return
        }
        playerTask = Task {
            async let downloaded = Self.download(tall, minWidth: Self.playerPixelWidth)
            if playerVideo == nil, let url = tall.preview?.url(width: Self.playerPixelWidth),
               let image = try? await Self.downloadImage(url) {
                guard !Task.isCancelled, playerAlbum == album else { return }
                setPlayerArt(video: nil, still: image)
            }
            guard let video = await downloaded, !Task.isCancelled, playerAlbum == album else { return }
            rememberVideo(video, for: Self.tallKey(album))
            setPlayerArt(video: video, still: playerStill)
        }
    }

    private func setPlayerArt(video: URL?, still: NSImage?) {
        // Loaded before it's published, as the main video is.
        playerDecoder.load(video)
        if playerStill !== still { playerStill = still }
        if playerVideo != video { playerVideo = video }
    }

    private func prepareStill(_ key: String, artwork: AlbumVisuals.Artwork) async {
        if let url = artwork.url(width: Self.coverPixelWidth),
           let image = try? await Self.downloadImage(url) {
            show(key, still: image)
            return
        }
        guard !Task.isCancelled, appliedKey == key else { return }
        if let cover = service.artwork {
            show(key, still: cover)
        } else {
            // Nothing to show yet: try again once the player's cover is here.
            appliedKey = nil
        }
    }

    /// Puts up a cover without an animated version: the cover screen.
    private func show(_ key: String, still image: NSImage) {
        guard !Task.isCancelled, appliedKey == key else { return }
        clearTask?.cancel()
        updateCoverScreen(still: image, shows: true)
        video = nil
        player.load(nil)
        isActive = true
    }

    /// Changes the cover screen's picture and whether it's up, noting
    /// whether anyone can see it happen (see `coverChangeAnimates`,
    /// `coverAppearsUnderVideo`). Called before `video` changes.
    private func updateCoverScreen(still image: NSImage?, shows: Bool) {
        let wasVisible = isActive && (showsCover || lyricsNeedCoverScreen)
        let videoCovers = isActive && video != nil && !wasVisible
        coverChangeAnimates = wasVisible
        coverAppearsUnderVideo = videoCovers && shows
        if let image { setStill(image) }
        showsCover = shows
    }

    private func setStill(_ image: NSImage) {
        guard image !== still else { return }
        still = image
        backdrop = Self.backdrop(from: image)
        stillLuma = backdrop.flatMap { BackdropLuminance.coverScreen($0, screen: Self.mainScreenSize) }
        if video == nil { resetTone() }
    }

    /// The video now covers the whole screen (see `ArtworkCanvas`): the
    /// cover screen beneath it can go.
    func videoDidCoverScreen() {
        holdsCoverUnderVideo = false
        guard video != nil, showsCover else { return }
        coverAppearsUnderVideo = false
        showsCover = false
    }

    // MARK: - Lyrics

    /// The lyrics coming up or going (`LyricsController.onShowingChange`),
    /// in the same turn, so the cover screen is in place in the same frame.
    func setShowsLyrics(_ on: Bool) {
        guard on != showsLyrics else { return }
        let videoCovers = isActive && video != nil && !showsCover
        if on {
            // Put up at once, fully formed, beneath the video, which then
            // blurs away off it.
            if videoCovers, !holdsCoverUnderVideo { coverAppearsUnderVideo = true }
            holdsCoverUnderVideo = false
        } else if videoCovers {
            holdsCoverUnderVideo = true
        }
        showsLyrics = on
        updateTone()
    }

    // MARK: - Known videos

    private func knownVideo(for album: String) -> URL? {
        guard let path = knownVideos[album] else { return nil }
        guard FileManager.default.fileExists(atPath: path) else {
            knownVideos[album] = nil
            UserDefaults.standard.set(knownVideos, forKey: Self.knownVideosKey)
            return nil
        }
        return URL(filePath: path)
    }

    private func rememberVideo(_ url: URL, for album: String) {
        guard knownVideos[album] != url.path else { return }
        knownVideos[album] = url.path
        // Old entries' files get pruned from the cache anyway; keep the list short.
        if knownVideos.count > 200 {
            knownVideos = knownVideos.filter { FileManager.default.fileExists(atPath: $0.value) }
        }
        UserDefaults.standard.set(knownVideos, forKey: Self.knownVideosKey)
    }

    // MARK: - Tone

    private static var mainScreenSize: CGSize {
        NSScreen.screens.first?.frame.size ?? CGSize(width: 1512, height: 982)
    }

    /// A new video: measure its frames, and decide afresh.
    private func videoDidChange() {
        toneProbe?.stop()
        toneProbe = nil
        videoLuma = nil
        if let video {
            toneProbe = ToneProbe(player: player, url: video) { [weak self] luma in
                guard let self, self.video == video else { return }
                self.videoLuma = luma
                self.updateTone()
            }
        }
        resetTone()
    }

    private func resetTone() {
        for region in ToneRegion.allCases { latches[region, default: ToneLatch()].reset() }
        updateTone()
    }

    /// What's behind the type: the video once it has a measured frame,
    /// otherwise the cover screen (which is up while the video loads).
    private func updateTone() {
        // Beside the lyrics, it's the cover screen behind the type.
        guard let luma = (showsLyrics ? nil : videoLuma) ?? stillLuma else { return }
        for region in ToneRegion.allCases {
            guard let value = luma[region] else { continue }
            latches[region, default: ToneLatch()].update(value)
        }
        let clock = latches[.top]?.isLight ?? false
        let card = latches[.bottom]?.isLight ?? false
        if clock != clockIsOnLight { clockIsOnLight = clock }
        if card != cardIsOnLight { cardIsOnLight = card }
    }

    // MARK: - Gradient

    /// The cover shrunk to a few pixels: blown up with smooth interpolation
    /// and blurred, it becomes a soft gradient in the cover's own colours.
    private static func backdrop(from image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 8
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let small = context.makeImage() else { return nil }
        return NSImage(cgImage: small, size: CGSize(width: side, height: side))
    }

    /// Downloads and decodes an image, off the main thread.
    private static func downloadImage(_ url: URL) async throws -> NSImage {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }.value
        guard let decoded else { throw URLError(.cannotDecodeContentData) }
        return NSImage(cgImage: decoded, size: CGSize(width: decoded.width, height: decoded.height))
    }

    private static func download(_ motion: AlbumVisuals.Video, minWidth: Int) async -> URL? {
        do {
            return try await MotionVideoDownloader.download(master: motion.master, minWidth: minWidth)
        } catch {
            if !(error is CancellationError) {
                NSLog("Inès: animated wallpaper download failed: \(error)")
            }
            return nil
        }
    }

    private func deactivate() {
        task?.cancel()
        task = nil
        appliedKey = nil
        shownAlbum = nil
        guard isActive || still != nil || video != nil else { return }
        // Going away is always a visible fade.
        coverAppearsUnderVideo = false
        holdsCoverUnderVideo = false
        isActive = false
        scheduleClear()
    }

    /// Lets go of the artwork once it has faded out.
    private func scheduleClear() {
        clearTask?.cancel()
        clearTask = Task {
            try? await Task.sleep(for: .seconds(Self.fade + 0.1))
            guard !Task.isCancelled, !isActive else { return }
            still = nil
            backdrop = nil
            stillLuma = nil
            video = nil
            showsCover = false
            player.load(nil)
            playerAlbum = nil
            playerTask?.cancel()
            setPlayerArt(video: nil, still: nil)
        }
    }

    // MARK: - Debug preview

    #if DEBUG
    /// Drives the overlay for `LockScreenController.runPreview`, without the
    /// music lookup.
    func previewSetLocked(_ locked: Bool) {
        isPreviewing = true
        isLocked = locked
    }

    func previewShowMotion(still stillFile: URL?, video videoFile: URL) async {
        isPreviewing = true
        clearTask?.cancel()
        updateCoverScreen(still: stillFile.flatMap { NSImage(contentsOf: $0) }, shows: true)
        video = nil
        isActive = true
        try? await Task.sleep(for: .seconds(0.4))
        player.load(videoFile)
        video = videoFile
    }

    func previewShowStill(cover: NSImage) {
        isPreviewing = true
        clearTask?.cancel()
        updateCoverScreen(still: cover, shows: true)
        video = nil
        player.load(nil)
        isActive = true
    }

    func previewHide() {
        coverAppearsUnderVideo = false
        isActive = false
        scheduleClear()
    }
    #endif
}
