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
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isPreviewing = false

    // What's been looked up, by album / track / application.
    @ObservationIgnored private var stills: [String: URL] = [:]
    @ObservationIgnored private var gifFiles: [String: URL] = [:]
    @ObservationIgnored private var gifLinks: [String: URL] = [:]
    @ObservationIgnored private var noMotion: Set<String> = []
    @ObservationIgnored private var gifFailures: [String: Date] = [:]
    @ObservationIgnored private var links: [String: URL] = [:]
    @ObservationIgnored private var icons: [String: URL] = [:]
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
        gifLinks.removeAll()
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
    }

    // MARK: - Connect / Disconnect

    func connect() {
        guard !isEnabled || status != .connected else { return }
        isEnabled = true
        UserDefaults.standard.set(true, forKey: SettingsKey.discordEnabled)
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
        push(playing.map(presence(for:)))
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
        let gif = wantsAnimation ? gifLinks[album] : nil
        let app = DiscordApplication.forSource(track.source)

        return DiscordPresence(
            title: track.displayTitle(clean: cleanTitles),
            artist: track.artist,
            album: showsAlbum && !track.album.isEmpty ? track.album : nil,
            listeningTo: listeningTo,
            start: track.duration > 0 ? start : nil,
            end: track.duration > 0 ? start.addingTimeInterval(track.duration) : nil,
            image: gif ?? stills[album],
            badge: badge == .service ? app.id.flatMap { icons[$0] } : nil,
            badgeText: track.source.displayName,
            button: hidesButton ? nil : links[track.id].map {
                DiscordPresence.Button(label: track.source == .spotify ? "Open in Spotify" : "Open in Apple Music", url: $0)
            }
        )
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
        guard let albumVisuals = resolveLocal(track) else { return }
        let album = NowPlayingService.albumKey(for: track)

        if stills[album] == nil {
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
        if badge == .service, let id = DiscordApplication.forSource(track.source).id, icons[id] == nil {
            lookUp("icon|\(id)") {
                if let url = await DiscordArtwork.applicationIcon(id: id) { self.icons[id] = url }
            }
        }

        // The GIF, put up for Discord to fetch.
        guard wantsAnimation, let file = gifFiles[album] else { return }
        if gifLinks[album] != nil {
            artworkPhase = .animated
        } else if let failed = gifFailures[album], Date.now.timeIntervalSince(failed) < 600 {
            // After a failure, try again only after a while.
            artworkPhase = .failed
        } else {
            artworkPhase = .preparing
            lookUp("upload|\(album)") {
                do {
                    self.gifLinks[album] = try await self.upload(file)
                    self.gifFailures[album] = nil
                } catch {
                    NSLog("Inès: couldn't put up the Discord animated cover: \(error)")
                    self.gifFailures[album] = .now
                }
            }
        }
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
            artworkPhase = gifLinks[album] != nil ? .animated : .ready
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
