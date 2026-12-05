//
//  DiscordController.swift
//  Inès
//
//  Shows the song playing on the Discord profile, as Rich Presence through
//  the Discord app on this Mac (`DiscordIPC`): "Listening to Spotify", the
//  title and artist, a progress bar, the cover (animated when Apple has a
//  motion cover for the album, see `DiscordArtwork`), and a button to the
//  song. Paused or stopped, the presence goes away, as Spotify's own does.
//
//  Each player speaks as its own Discord application (`DiscordApplication`),
//  so switching between Spotify and Music reconnects as the other one.
//  Discord closed is fine: Inès waits, and picks up when it opens.
//

import AppKit
import Observation

@Observable
final class DiscordController {
    enum Status: Equatable {
        /// Not connected (never, or disconnected in Settings).
        case off
        case connecting
        case connected
        /// Wanted, but the Discord app isn't open; retried until it is.
        case discordClosed
        /// The application IDs in `DiscordApplication` aren't filled in.
        case notSetUp
        case failed(String)
    }

    /// Where the animated cover is for the song playing.
    enum ArtworkPhase: Equatable {
        /// Animated artwork is off, or nothing plays.
        case still
        /// Looking it up, making the GIF or putting it up.
        case preparing
        /// The GIF is made (shown in the preview), not yet on Discord.
        case ready
        /// Discord has the GIF.
        case animated
        /// Apple has no animated cover for this album.
        case noMotion
        /// The GIF couldn't be made or put up; the still cover shows instead.
        case failed
    }

    private(set) var status: Status = DiscordApplication.isConfigured ? .off : .notSetUp
    /// The account, from Discord's handshake; kept across launches so the
    /// pane can show it while Discord is closed.
    private(set) var user: DiscordUser? = DiscordController.savedUser
    private(set) var isEnabled = UserDefaults.standard.bool(forKey: SettingsKey.discordEnabled)
    private(set) var artworkPhase: ArtworkPhase = .still
    /// The animated cover's GIF on disk, for the settings preview.
    private(set) var previewGIF: URL?
    /// What Discord is showing now (nil: nothing).
    private(set) var shown: DiscordPresence?
    /// Signed in to Discord, the animated cover goes up on Discord's CDN.
    let auth = DiscordAuth()

    @ObservationIgnored private let service: NowPlayingService
    @ObservationIgnored private var ipc: DiscordIPC?
    @ObservationIgnored private var application: DiscordApplication?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var lastSend = Date.distantPast
    /// Refusals in a row, for backing off: Discord refuses for a while
    /// after it starts (it can't vet the app ID before it's online).
    @ObservationIgnored private var refusals = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isPreviewing = false

    // What's been looked up, by album / track / application.
    @ObservationIgnored private var stills: [String: URL] = [:]
    @ObservationIgnored private var gifFiles: [String: URL] = [:]
    /// Uploaded links (the GIFs, the badge logos), by "gif|album" or
    /// "logo|name", with when they went up: Discord's expire after a day.
    @ObservationIgnored private var hosted: [String: (url: URL, at: Date)] = [:]
    @ObservationIgnored private var noMotion: Set<String> = []
    @ObservationIgnored private var gifFailures: [String: Date] = [:]
    @ObservationIgnored private var links: [String: URL] = [:]
    @ObservationIgnored private var logoFailures: [String: Date] = [:]
    @ObservationIgnored private var positionTask: Task<Void, Never>?
    /// The song last pushed for, and when it started: a new song waits a
    /// moment for its cover rather than showing a blank one.
    @ObservationIgnored private var songSeen: (id: String, at: Date)?
    @ObservationIgnored private var visuals: [String: AlbumVisuals?] = [:]
    @ObservationIgnored private var lookups: [String: Task<Void, Never>] = [:]

    private static let discordBundleIDs: Set<String> = ["com.hnc.Discord", "com.hnc.DiscordCanary", "com.hnc.DiscordPTB"]

    init(service: NowPlayingService) {
        self.service = service
        auth.onChange = { [weak self] in self?.uploadRouteChanged() }
    }

    /// Signed in or out: links made the other way may not serve, and past
    /// failures say nothing about the new route. Try again at once.
    private func uploadRouteChanged() {
        hosted.removeAll()
        logoFailures.removeAll()
        gifFailures.removeAll()
        refresh()
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        followService()

        // Settings changes (the pane's toggles) and Discord opening or quitting.
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleUpdate() }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, let id, Self.discordBundleIDs.contains(id), self.isEnabled else { return }
                // Its socket opens a few seconds after launch.
                self.retry(after: .seconds(4))
            }
        })

        if isEnabled { update() }
        followPosition()
    }

    /// Seeking in Spotify or Music announces nothing, so while the profile
    /// shows a song its position is read again every few seconds; a jump
    /// moves Discord's progress bar (small drifts don't, see `isSame`).
    private func followPosition() {
        positionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.isEnabled, self.status == .connected, self.shown != nil else { continue }
                await self.service.resyncPosition()
            }
        }
    }

    // MARK: - Connect / Disconnect

    func connect() {
        guard !isEnabled || status != .connected else { return }
        isEnabled = true
        UserDefaults.standard.set(true, forKey: SettingsKey.discordEnabled)
        refusals = 0
        update(reconnect: true)
    }

    func disconnect() {
        if auth.isSignedIn { auth.signOut() }
        isEnabled = false
        UserDefaults.standard.set(false, forKey: SettingsKey.discordEnabled)
        tearDown()
        status = DiscordApplication.isConfigured ? .off : .notSetUp
        user = nil
        UserDefaults.standard.removeObject(forKey: SettingsKey.discordUser)
    }

    /// Opens the Discord app (from the pane, when it's closed).
    func openDiscord() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.hnc.Discord") {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else if let site = URL(string: "https://discord.com/download") {
            NSWorkspace.shared.open(site)
        }
    }

    private func tearDown() {
        connectTask?.cancel()
        retryTask?.cancel()
        pushTask?.cancel()
        connectTask = nil
        ipc?.onClose = nil
        ipc?.close()
        ipc = nil
        application = nil
        shown = nil
    }

    // MARK: - Following the music

    private func followService() {
        withObservationTracking {
            _ = service.track
            _ = service.albumVisualsKey
        } onChange: {
            Task { @MainActor in
                self.followService()
                self.scheduleUpdate()
            }
        }
    }

    /// Many changes come together (a song change touches several settings
    /// and the service at once): one update for all of them.
    private func scheduleUpdate() {
        guard isStarted, isEnabled || isPreviewing else { return }
        pushTask?.cancel()
        pushTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            refresh()
            if isEnabled, status != .connected { update() }
        }
    }

    /// Brings Discord in line with the song and the settings. A connection
    /// that was refused or found Discord closed is tried again only with
    /// `reconnect` (Connect, the retry timer, Discord opening).
    private func update(reconnect: Bool = false) {
        guard isEnabled else { return }
        guard DiscordApplication.isConfigured else {
            status = .notSetUp
            return
        }
        if ipc == nil, !reconnect {
            switch status {
            case .failed, .discordClosed: return
            default: break
            }
        }

        let track = service.track
        let playing = track?.isPlaying == true ? track : nil
        // The player's own application while one plays; otherwise stay as
        // whoever we are (or say hello as Inès, to show the account).
        let wanted = playing.map { DiscordApplication.forSource($0.source) } ?? application ?? .ines

        if wanted != application || ipc == nil {
            open(wanted)
            return  // pushes once connected
        }
        guard status == .connected else { return }

        if let playing {
            resolveAssets(for: playing)
        } else {
            artworkPhase = .still
        }
        let presence = playing.map(presence(for:))

        // A new song shows with its cover: wait (briefly) for the still
        // rather than send a picture-less presence and then another.
        if let playing, songSeen?.id != playing.id { songSeen = (playing.id, .now) }
        if let presence, presence.image == nil, let seen = songSeen, Date.now.timeIntervalSince(seen.at) < 2.5 {
            pushTask?.cancel()
            pushTask = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                update()
            }
            return
        }
        push(presence)
    }

    // MARK: - Connection

    private func open(_ app: DiscordApplication) {
        guard let id = app.id else { return }
        connectTask?.cancel()
        retryTask?.cancel()
        ipc?.onClose = nil
        ipc?.close()
        ipc = nil
        shown = nil
        application = app
        // (The pane keeps showing the account meanwhile.)
        status = .connecting

        let ipc = DiscordIPC(clientID: id)
        self.ipc = ipc
        connectTask = Task {
            do {
                let user = try await ipc.connect()
                guard !Task.isCancelled, self.ipc === ipc else { ipc.close(); return }
                watch(ipc)
                self.user = user
                if let data = try? JSONEncoder().encode(user) {
                    UserDefaults.standard.set(data, forKey: SettingsKey.discordUser)
                }
                status = .connected
                refusals = 0
                lastSend = .distantPast
                update()
            } catch {
                guard !Task.isCancelled, self.ipc === ipc else { return }
                self.ipc = nil
                application = nil
                switch error {
                case DiscordIPCError.closed(let code, let message):
                    NSLog("Inès: Discord refused \(app.rawValue) (\(code)): \(message)")
                    status = code == 4000
                        ? .failed("Discord doesn’t know the \(app.displayName) app ID.")
                        : .failed("Discord refused the connection.")
                    // Just after login Discord refuses until it's online, so
                    // this isn't final: try again, less and less often.
                    refusals += 1
                    retry(after: .seconds(min(15 * (1 << min(refusals - 1, 5)), 300)))
                default:
                    status = .discordClosed
                    retry(after: .seconds(15))
                }
            }
        }
    }

    private func watch(_ ipc: DiscordIPC) {
        ipc.onClose = { [weak self] in self?.connectionLost() }
    }

    private func connectionLost() {
        ipc = nil
        application = nil
        shown = nil
        guard isEnabled else { return }
        status = .discordClosed
        retry(after: .seconds(5))
    }

    private func retry(after delay: Duration) {
        retryTask?.cancel()
        retryTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, isEnabled, status != .connected else { return }
            application = nil
            update(reconnect: true)
        }
    }

    // MARK: - Presence

    private var listeningTo: DiscordListeningTo {
        UserDefaults.standard.string(forKey: SettingsKey.discordListeningTo).flatMap(DiscordListeningTo.init) ?? .service
    }
    private var badge: DiscordArtworkBadge {
        UserDefaults.standard.string(forKey: SettingsKey.discordArtworkBadge).flatMap(DiscordArtworkBadge.init) ?? .none
    }
    private var wantsAnimation: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.discordAnimatedArtwork) as? Bool ?? true
    }
    private var showsAlbum: Bool { UserDefaults.standard.bool(forKey: SettingsKey.discordShowsAlbum) }
    private var hidesButton: Bool { UserDefaults.standard.bool(forKey: SettingsKey.discordHidesButton) }
    private var cleanTitles: Bool { UserDefaults.standard.bool(forKey: SettingsKey.cleanTitles) }

    private func presence(for track: NowPlaying) -> DiscordPresence {
        let album = NowPlayingService.albumKey(for: track)
        let now = Date.now
        let start = now.addingTimeInterval(-track.elapsed(at: now))
        let gif = wantsAnimation ? link("gif|\(album)") : nil

        return DiscordPresence(
            title: track.displayTitle(clean: cleanTitles),
            artist: track.artist,
            album: showsAlbum && !track.album.isEmpty ? track.album : nil,
            listeningTo: listeningTo,
            start: track.duration > 0 ? start : nil,
            end: track.duration > 0 ? start.addingTimeInterval(track.duration) : nil,
            // The still meanwhile: Spotify's own cover link needs no lookup.
            image: gif ?? stills[album] ?? Self.spotifyCover(track),
            badge: logoName(for: track).flatMap { link("logo|\($0)") },
            badgeText: badge == .ines ? "Inès" : track.source.displayName,
            button: hidesButton ? nil : links[track.id].map {
                DiscordPresence.Button(label: track.source == .spotify ? "Open in Spotify" : "Open in Apple Music", url: $0)
            }
        )
    }

    private static func spotifyCover(_ track: NowPlaying) -> URL? {
        guard track.source == .spotify, let url = track.artworkURL, url.scheme == "https" else { return nil }
        return url
    }

    /// The badge's logo: the player's, Inès's, or none.
    private func logoName(for track: NowPlaying) -> String? {
        switch badge {
        case .none: nil
        case .service: track.source.rawValue
        case .ines: "ines"
        }
    }

    /// An uploaded link, while it's good: Discord's run out after a day, so
    /// after half that it's put up again (the upload ledger hands back the
    /// same link while it has hours left).
    private func link(_ key: String) -> URL? {
        guard let entry = hosted[key], Date.now.timeIntervalSince(entry.at) < 12 * 3600 else { return nil }
        return entry.url
    }

    /// Sends the presence if it changed, no faster than Discord allows
    /// (five updates in twenty seconds).
    private func push(_ presence: DiscordPresence?) {
        guard let ipc, status == .connected else { return }
        if let shown, let presence, shown.isSame(as: presence) { return }
        if shown == nil, presence == nil { return }

        let wait = 4 - Date.now.timeIntervalSince(lastSend)
        if wait > 0 {
            pushTask?.cancel()
            pushTask = Task {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                update()
            }
            return
        }
        lastSend = .now
        shown = presence
        Task {
            do {
                try await ipc.setActivity(presence?.activity)
            } catch {
                NSLog("Inès: couldn't set the Discord presence: \(error)")
            }
        }
    }

    // MARK: - Pictures and links

    /// The settings pane is up: make the animated cover for its preview
    /// even before connecting (made on this Mac; it's only put up for
    /// Discord once connected).
    func setPreviewing(_ on: Bool) {
        isPreviewing = on
        if on, let track = service.track { resolveLocal(track) }
    }

    /// Looks up what the presence points at for `track`, pushing again as
    /// each piece lands. Each is looked up once.
    private func resolveAssets(for track: NowPlaying) {
        let album = NowPlayingService.albumKey(for: track)
        let albumVisuals = resolveLocal(track)

        // The still, first and fast: Spotify's link is at hand; Music's
        // waits for the album's visuals (or the iTunes search).
        if stills[album] == nil, Self.spotifyCover(track) == nil, let albumVisuals {
            lookUp("still|\(album)") {
                if let url = await DiscordArtwork.stillURL(for: track, visuals: albumVisuals.visuals) {
                    self.stills[album] = url
                }
            }
        }
        if links[track.id] == nil {
            lookUp("link|\(track.id)") {
                if let url = await DiscordArtwork.trackLink(for: track) { self.links[track.id] = url }
            }
        }
        if let name = logoName(for: track), link("logo|\(name)") == nil,
           Date.now.timeIntervalSince(logoFailures[name] ?? .distantPast) > 600 {
            let source = track.source
            lookUp("logo|\(name)") {
                do {
                    let file = try DiscordArtwork.logo(name, image: name == "ines" ? NSApp.applicationIconImage : Self.appIcon(source))
                    self.hosted["logo|\(name)"] = (try await self.upload(file), .now)
                } catch {
                    NSLog("Inès: couldn't put up the Discord badge: \(error)")
                    self.logoFailures[name] = .now
                }
            }
        }

        // The GIF, put up for Discord to fetch.
        guard albumVisuals != nil, wantsAnimation, let file = gifFiles[album] else { return }
        if link("gif|\(album)") != nil {
            artworkPhase = .animated
        } else if let failed = gifFailures[album], Date.now.timeIntervalSince(failed) < 600 {
            // After a failure, try again only after a while.
            artworkPhase = .failed
        } else {
            artworkPhase = .preparing
            lookUp("upload|\(album)") {
                do {
                    self.hosted["gif|\(album)"] = (try await self.upload(file), .now)
                    self.gifFailures[album] = nil
                } catch {
                    NSLog("Inès: couldn't put up the Discord animated cover: \(error)")
                    self.gifFailures[album] = .now
                }
            }
        }
    }

    private static func appIcon(_ source: PlayerSource) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// Puts the GIF up: on Discord's own CDN when signed in (a refused token
    /// gets one refresh), else on the temporary host.
    private func upload(_ file: URL) async throws -> URL {
        guard let app = DiscordApplication.ines.id, let token = await auth.accessToken() else {
            return try await DiscordArtworkHost.publicURL(for: file)
        }
        do {
            return try await DiscordArtworkHost.discordURL(for: file, application: app, token: token)
        } catch DiscordArtworkHost.UploadError.unauthorized {
            guard let fresh = await auth.tokenRejected() else { return try await DiscordArtworkHost.publicURL(for: file) }
            return try await DiscordArtworkHost.discordURL(for: file, application: app, token: fresh)
        }
    }

    /// The album's Apple Music visuals and its animated cover's GIF: both
    /// found or made on this Mac. nil while the visuals are being looked up.
    @discardableResult
    private func resolveLocal(_ track: NowPlaying) -> LocalVisuals? {
        let album = NowPlayingService.albumKey(for: track)

        // Artwork mode may have looked the album up already.
        if visuals[album] == nil, service.albumVisualsKey == album {
            visuals[album] = .some(service.albumVisuals)
        }
        guard let found = visuals[album] else {
            artworkPhase = wantsAnimation ? .preparing : .still
            previewGIF = nil
            lookUp("visuals|\(album)") {
                let found = try? await AppleMusicCatalog.albumVisuals(title: track.title, artist: track.artist, album: track.album)
                self.visuals[album] = .some(found)
            }
            return nil
        }
        let local = LocalVisuals(visuals: found)

        previewGIF = gifFiles[album]
        guard wantsAnimation else {
            artworkPhase = .still
            return local
        }
        guard let video = found?.coverVideo?.master else {
            artworkPhase = .noMotion
            return local
        }
        if gifFiles[album] != nil {
            artworkPhase = link("gif|\(album)") != nil ? .animated : .ready
            return local
        }
        if let failed = gifFailures[album], Date.now.timeIntervalSince(failed) < 600 {
            artworkPhase = .failed
            return local
        }
        artworkPhase = .preparing
        lookUp("gif|\(album)") {
            do {
                self.gifFiles[album] = try await DiscordArtwork.gif(of: video)
            } catch {
                NSLog("Inès: couldn't make the Discord animated cover: \(error)")
                self.gifFailures[album] = .now
            }
        }
        return local
    }

    private struct LocalVisuals {
        /// nil: Apple Music has no match for the album.
        var visuals: AlbumVisuals?
    }

    /// Runs `work` once per `key` at a time, then catches up with what it found.
    private func lookUp(_ key: String, _ work: @escaping () async -> Void) {
        guard lookups[key] == nil else { return }
        lookups[key] = Task {
            await work()
            self.lookups[key] = nil
            self.refresh()
        }
    }

    /// The presence, and the pane's preview, brought up to date.
    private func refresh() {
        if isEnabled, status == .connected {
            update()
        } else if isPreviewing, let track = service.track {
            resolveLocal(track)
        }
    }

    private static var savedUser: DiscordUser? {
        UserDefaults.standard.data(forKey: SettingsKey.discordUser).flatMap { try? JSONDecoder().decode(DiscordUser.self, from: $0) }
    }
}

extension DiscordApplication {
    var displayName: String {
        switch self {
        case .ines: "Inès"
        case .spotify: "Spotify"
        case .music: "Apple Music"
        }
    }
}

private extension NowPlaying {
    static let placeholder = NowPlaying(
        source: .music, id: "", title: "", artist: "", album: "", duration: 0, position: 0,
        isPlaying: false, shuffle: false, repeatMode: .off, artworkURL: nil, fetchedAt: .distantPast
    )
}

// MARK: - Payload

/// One Rich Presence, as Inès builds it.
struct DiscordPresence: Equatable {
    struct Button: Equatable {
        var label: String
        var url: URL
    }

    var title: String
    var artist: String
    var album: String?
    var listeningTo: DiscordListeningTo
    var start: Date?
    var end: Date?
    var image: URL?
    var badge: URL?
    var badgeText: String
    var button: Button?

    /// The same but for the progress bar drifting by a second or two (every
    /// refresh measures the position afresh): not worth an update.
    func isSame(as other: DiscordPresence) -> Bool {
        var a = self, b = other
        let drift = abs((a.start?.timeIntervalSince1970 ?? 0) - (b.start?.timeIntervalSince1970 ?? 0))
        a.start = nil; a.end = nil; b.start = nil; b.end = nil
        return a == b && drift < 2.5
    }

    /// SET_ACTIVITY's `activity`: a Listening activity.
    var activity: [String: Any] {
        var activity: [String: Any] = [
            "type": 2,
            "status_display_type": listeningTo.statusDisplayType,
            "details": Self.fit(title),
            "state": Self.fit(artist.isEmpty ? "Unknown artist" : artist),
            "instance": false,
        ]
        if let start, let end {
            activity["timestamps"] = [
                "start": Int64(start.timeIntervalSince1970 * 1000),
                "end": Int64(end.timeIntervalSince1970 * 1000),
            ]
        }
        var assets: [String: Any] = [:]
        if let image { assets["large_image"] = image.absoluteString }
        if let album { assets["large_text"] = Self.fit(album) }
        if let badge {
            assets["small_image"] = badge.absoluteString
            assets["small_text"] = Self.fit(badgeText)
        }
        if !assets.isEmpty { activity["assets"] = assets }
        if let button {
            activity["buttons"] = [["label": String(button.label.prefix(32)), "url": button.url.absoluteString]]
        }
        return activity
    }

    /// Discord wants 2 to 128 characters in each line.
    private static func fit(_ text: String) -> String {
        let trimmed = String(text.prefix(128))
        return trimmed.count < 2 ? trimmed + "\u{200B}" : trimmed
    }
}
