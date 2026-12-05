//
//  LockScreenController.swift
//  Inès
//
//  Everything Inès draws on the lock screen lives in one full-screen window
//  per display, in a WindowServer space above the lock screen (see
//  `SkyLightSpace`). On the main display:
//
//    1. the user's own still wallpaper, redrawn around the card only (see
//       `LockWallpaper`), invisible on its own;
//    2. artwork mode's wallpaper: the cover, its mirrors and the blur (see
//       `LockArtworkLayer`);
//    3. the lyrics, beside the cover, while they're up (see `LockLyricsView`);
//    4. the now-playing card.
//
//  Other displays get the artwork alone. One decoder feeds them all (see
//  `WallpaperPlayer`).
//
//  One window per display matters: glass refracts what's beneath it *in its
//  own window*, and nothing in other WindowServer spaces. With the card and
//  the wallpaper in one window, the glass bends the real pixels — the live
//  video, the drifting gradient, every crossfade — rather than a copy.
//
//  The windows are made once, at launch, already in the space, and only
//  ordered in and out after that: nothing is created while the lock
//  transition runs. They're mostly see-through, and the main one only takes
//  the mouse while the pointer is over the card, so clicks
//  everywhere else (the password field) go to the lock screen as usual.
//
//  Locking with artwork mode on: the artwork blur-fades in (the animated
//  cover, or the cover screen while it loads; see `LockArtworkLayer`), and
//  the card arrives on top once it's up. The artwork covers the system's
//  password prompt too, and Inès draws its own over it: as soon as the user
//  starts typing, a field filled with ink comes up where the system's is
//  (see `LockPasswordField`), following what loginwindow says its field is
//  doing (see `LoginWindowMonitor`). Clicking the artwork turns artwork mode
//  off.
//

import AppKit
import SwiftUI

final class LockScreenController {
    /// Lock screen geometry, as fractions of the screen height, measured off
    /// the reference.
    fileprivate enum Layout {
        /// Artwork mode off: the card's bottom edge sits just above the user
        /// picture (whose top is ≈18% up).
        static let cardBottom: CGFloat = 0.215
        /// Artwork mode on: the compact card's bottom edge, just above the
        /// password prompt (the picture and name are covered).
        static let compactCardBottom: CGFloat = 0.124
    }
    /// How far the redrawn wallpaper reaches past the card, so the glass's
    /// rim lens always has real pixels to bend.
    /// Must cover how far the glass's rim lens reaches outside the card
    /// (≈0.68 × the card's height for Liquid), or the rim pulls in empty,
    /// black backdrop.
    fileprivate static let haloMargin: CGFloat = 150
    /// With artwork mode on, the card waits for the cover to be mostly up.
    private static let cardDelay: TimeInterval = 0.5
    /// Unlocking: the overlay fades rather than cutting out.
    private static let unlockFade: TimeInterval = 0.22
    /// Input this soon after the lock (the shortcut that locked the screen)
    /// doesn't count as entering a password.
    private static let promptGrace: TimeInterval = 0.6
    /// loginwindow hiding its field this soon after a keystroke is the lock's
    /// own "hidden" arriving late, not the field going away.
    private static let hideRace: TimeInterval = 0.25
    /// While the lyrics are up, the players are asked where they are this
    /// often: a seek in the player doesn't always say so, and the lyrics
    /// must follow it.
    private static let lyricsResync: TimeInterval = 3

    /// One display's window.
    private final class Surface {
        let displayID: CGDirectDisplayID
        let panel: NSPanel
        let model: LockOverlayModel

        init(displayID: CGDirectDisplayID, panel: NSPanel, model: LockOverlayModel) {
            self.displayID = displayID
            self.panel = panel
            self.model = model
        }
    }

    private let service: NowPlayingService
    private let wallpaper: WallpaperController
    private let lyrics: LyricsController
    private var surfaces: [CGDirectDisplayID: Surface] = [:]
    private let loginWindow = LoginWindowMonitor()
    private var observers: [NSObjectProtocol] = []
    private var baseKey: LockWallpaper.Key?
    private var baseTask: Task<Void, Never>?
    private var pointerTimer: Timer?
    /// When the overlay last came up, and when the user last typed since
    /// (system uptime).
    private var shownAt: TimeInterval = 0
    private var lastInputAt: TimeInterval = 0
    /// For catching the press, not every poll while held.
    private var mouseWasDown = false
    /// When the players were last asked where they are, for the lyrics.
    private var lastResync: TimeInterval = 0
    /// Bumped on every show/hide, so a late callback from the last one is ignored.
    private var generation = 0
    #if DEBUG
    private var isPreviewing = false
    #endif

    init(service: NowPlayingService, wallpaper: WallpaperController, lyrics: LyricsController) {
        self.service = service
        self.wallpaper = wallpaper
        self.lyrics = lyrics
    }

    /// The main display's surface: the card, the clock, the password prompt.
    private var primary: Surface? {
        NSScreen.screens.first.flatMap { surfaces[Self.displayID(of: $0)] }
    }

    func start() {
        guard observers.isEmpty else { return }

        #if DEBUG
        if UserDefaults.standard.bool(forKey: "InesLockPreview") {
            runPreview()
            return
        }
        #endif

        // Create the SkyLight space and the panels up front: doing it while
        // the lock transition is already running is too late.
        syncSurfaces()

        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenDidLock() }
        })
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenDidUnlock() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncSurfaces()
                self?.refreshBase()
            }
        })

        loginWindow.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.loginWindowDid(event) }
        }

        trackBaseInputs()
    }

    // MARK: - Lock / unlock

    private func screenDidLock() {
        service.refreshAll()
        refreshBase()
        loginWindow.start()
        show()
        LockDiagnostics.lockDidBegin(ownWindows: surfaces.values.map(\.panel.windowNumber))
    }

    private func screenDidUnlock() {
        loginWindow.stop()
        hide()
        // Pick up a wallpaper change now, so it's ready for the next lock.
        refreshBase()
    }

    private func show() {
        generation += 1
        let generation = generation
        syncSurfaces()
        let showsCard = UserDefaults.standard.object(forKey: SettingsKey.showOnLockScreen) as? Bool ?? true
        let artworkFirst = wallpaper.showsArtwork

        for surface in surfaces.values {
            let panel = surface.panel
            panel.ignoresMouseEvents = true
            panel.alphaValue = 1
            surface.model.showsCard = showsCard && surface.model.isPrimary
            // Artwork mode: the cover goes first and the card follows.
            surface.model.cardIsRevealed = !artworkFirst
            #if DEBUG
            if isPreviewing {
                panel.orderBack(nil)
                surface.model.isShown = true
                continue
            }
            #endif
            SkyLightSpace.shared.adopt(panel)
            panel.orderFrontRegardless()
            // Ordering in can move the window back to the active space; re-adopt.
            SkyLightSpace.shared.adopt(panel)
            surface.model.isShown = true
        }

        if artworkFirst {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.cardDelay) { [weak self] in
                guard let self, self.generation == generation else { return }
                withAnimation(.siri) {
                    for surface in self.surfaces.values { surface.model.cardIsRevealed = true }
                }
            }
        }
        startTrackingPointer()
    }

    private func hide() {
        generation += 1
        let generation = generation
        stopTrackingPointer()
        let panels = surfaces.values.map(\.panel)
        // The lock screen fades out as it unlocks; go with it rather than
        // cutting to whatever it's halfway through showing.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.unlockFade
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for panel in panels { panel.animator().alphaValue = 0 }
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == generation else { return }
                for surface in self.surfaces.values {
                    surface.model.isShown = false
                    surface.panel.orderOut(nil)
                    surface.panel.alphaValue = 1
                }
            }
        }
    }

    // MARK: - Displays

    /// One surface per display, sized to it. Surfaces live as long as their
    /// display: a resolution change only resizes the window.
    private func syncSurfaces() {
        let screens = NSScreen.screens
        let main = screens.first.map(Self.displayID(of:))
        var seen = Set<CGDirectDisplayID>()
        for screen in screens {
            let id = Self.displayID(of: screen)
            seen.insert(id)
            let surface = surfaces[id] ?? makeSurface(displayID: id, frame: screen.frame)
            surfaces[id] = surface
            surface.model.isPrimary = id == main
            if surface.panel.frame != screen.frame {
                surface.panel.setFrame(screen.frame, display: true)
            }
        }
        for (id, surface) in surfaces where !seen.contains(id) {
            surface.model.isShown = false
            surface.panel.orderOut(nil)
            surfaces[id] = nil
        }
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    // MARK: - Pointer

    /// The main window ignores the mouse except over what can be clicked.
    /// Polled, because a window that ignores the mouse gets no events to say
    /// otherwise. The same poll watches for password entry.
    private func startTrackingPointer() {
        stopTrackingPointer()
        shownAt = ProcessInfo.processInfo.systemUptime
        lastInputAt = 0
        primary?.model.password = LockPasswordState()
        mouseWasDown = NSEvent.pressedMouseButtons != 0
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
        updatePointer()
    }

    private func stopTrackingPointer() {
        pointerTimer?.invalidate()
        pointerTimer = nil
    }

    private func updatePointer() {
        guard let surface = primary else { return }
        let panel = surface.panel
        let mouse = NSEvent.mouseLocation
        let over = surface.model.hitFrames.contains { screenRect($0, in: panel).insetBy(dx: -2, dy: -2).contains(mouse) }
        if panel.ignoresMouseEvents == over {
            panel.ignoresMouseEvents = !over
        }
        let pressed = NSEvent.pressedMouseButtons != 0
        defer { mouseWasDown = pressed }
        updateSystemPrompt()
        resyncForLyrics()
        if pressed, !mouseWasDown, !over { clickedLockScreen() }
    }

    /// A click on the artwork wallpaper (anywhere but the card) puts the
    /// cover back in the card, as tapping the card's cover would. Not while
    /// the password prompt shows through, where the click is meant for it.
    private func clickedLockScreen() {
        let now = ProcessInfo.processInfo.systemUptime
        guard wallpaper.showsArtwork, service.showsMotionArtwork,
              primary?.model.password.isShown == false,
              now > shownAt + Self.promptGrace else { return }
        service.setShowsMotionArtwork(false)
    }

    private func resyncForLyrics() {
        guard lyrics.isShowing, service.track?.isPlaying == true else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastResync > Self.lyricsResync else { return }
        lastResync = now
        service.refreshAll()
    }

    /// Brings Inès's password field up at the first keystroke, and inks it
    /// (only *when* the last keystroke was, never which key — keystrokes
    /// still go to the system's field). The system's field then stays up
    /// until the unlock unless loginwindow says otherwise.
    private func updateSystemPrompt() {
        guard let model = primary?.model else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let sinceKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        let keyAt = now - sinceKey
        guard keyAt > shownAt + Self.promptGrace, keyAt > lastInputAt else { return }
        lastInputAt = keyAt
        if !model.password.isShown || !model.password.hasInk {
            model.password.isShown = true
            model.password.hasInk = true
        }
    }

    private func loginWindowDid(_ event: LoginWindowMonitor.Event) {
        guard let model = primary?.model, model.isShown else { return }
        let now = ProcessInfo.processInfo.systemUptime
        switch event {
        case .fieldShown:
            // Only for typing: a Touch ID unlock shows the field for an instant too.
            if lastInputAt > 0 { model.password.isShown = true }
        case .fieldHidden:
            guard now - lastInputAt > Self.hideRace else { return }
            model.password.isShown = false
            model.password.hasInk = false
        case .wrongPassword:
            // The system empties its field; the next keystroke inks it again.
            model.password.rejections += 1
            model.password.hasInk = false
        case .unknownFinger:
            model.password.rejections += 1
        }
    }

    /// A window rect (top-left origin) in AppKit screen coordinates.
    private func screenRect(_ rect: CGRect, in panel: NSPanel) -> CGRect {
        let frame = panel.frame
        return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: - The wallpaper copy under the card

    /// Re-reads the wallpaper whenever the card's resting place moves (not
    /// when artwork mode moves the card: the copy is hidden then).
    private func trackBaseInputs() {
        withObservationTracking {
            _ = primary?.model.restingCardFrame
        } onChange: {
            Task { @MainActor [weak self] in
                self?.trackBaseInputs()
                self?.refreshBase(cardMoved: true)
            }
        }
    }

    /// `cardMoved`: only the card has moved, the wallpaper is as it was (it's
    /// re-read on every lock and display change), so a slice that still fits
    /// is kept without reading the wallpaper store again.
    private func refreshBase(cardMoved: Bool = false) {
        guard let screen = NSScreen.screens.first, let model = primary?.model,
              let card = model.restingCardFrame, !card.isEmpty else { return }
        let region = card.insetBy(dx: -Self.haloMargin * 1.5, dy: -Self.haloMargin * 1.5)
        let halo = card.insetBy(dx: -Self.haloMargin, dy: -Self.haloMargin)
        if cardMoved, let baseKey, baseKey.haloIsClose(to: halo) { return }
        let key = LockWallpaper.key(
            for: screen, region: region, halo: halo,
            haloRadius: NowPlayingCard.cornerRadius + Self.haloMargin
        )
        // The same picture with the card a point or two off: keep the slice.
        if let key, key.isServed(by: baseKey) { return }
        guard key != baseKey else { return }
        baseKey = key
        baseTask?.cancel()
        guard let key else {
            model.base = nil
            return
        }
        baseTask = Task {
            let slice = await LockWallpaper.slice(for: key)
            guard !Task.isCancelled, baseKey == key else { return }
            model.base = slice
        }
    }

    // MARK: - Window

    private func makeSurface(displayID: CGDirectDisplayID, frame: CGRect) -> Surface {
        let model = LockOverlayModel()
        let panel = LockScreenPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.canBecomeVisibleWithoutLogin = true
        panel.level = NSWindow.Level(rawValue: Int(Int32.max - 2))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true

        let host = ClickThroughHostingView(rootView: LockOverlayView(
            service: service, wallpaper: wallpaper, lyrics: lyrics, model: model
        ))
        host.sizingOptions = []
        panel.contentView = host

        #if DEBUG
        if !isPreviewing {
            // defer: false means the window already has a WindowServer id, so
            // it can be moved into the above-lock-screen space before it's
            // ever shown.
            SkyLightSpace.shared.adopt(panel)
        }
        #else
        SkyLightSpace.shared.adopt(panel)
        #endif
        return Surface(displayID: displayID, panel: panel, model: model)
    }

    // MARK: - Debug preview

    #if DEBUG
    /// Renders the overlay into an ordinary window at desktop level, behind
    /// every app, so it can be captured (`screencapture -l <id>`) without
    /// locking the Mac or covering the screen. Launch with
    /// `-InesLockPreview YES -InesPreviewCover <img> -InesPreviewStill <img>
    /// -InesPreviewVideo <mp4>` (`-InesPreviewPassword YES` adds the password
    /// field and a shake). Logs each phase as "Inès preview: …".
    private func runPreview() {
        isPreviewing = true
        let defaults = UserDefaults.standard
        let cover = defaults.string(forKey: "InesPreviewCover").flatMap { NSImage(contentsOfFile: $0) }
        let still = defaults.string(forKey: "InesPreviewStill").map { URL(fileURLWithPath: $0) }
        let video = defaults.string(forKey: "InesPreviewVideo").map { URL(fileURLWithPath: $0) }

        guard let screen = NSScreen.screens.first else { return }
        let surface = makeSurface(displayID: Self.displayID(of: screen), frame: screen.frame)
        surface.model.isPrimary = true
        surface.panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        surfaces[surface.displayID] = surface
        trackBaseInputs()

        let wallpaper = wallpaper
        let previewTitle = defaults.string(forKey: "InesPreviewTitle") ?? "Levitating"
        let previewArtist = defaults.string(forKey: "InesPreviewArtist") ?? "Dua Lipa"
        service.showPreviewTrack(title: previewTitle, artist: previewArtist, artwork: cover)
        Task { @MainActor in
            wallpaper.previewSetLocked(true)
            show()
            NSLog("Inès preview: window %d", surface.panel.windowNumber)
            try? await Task.sleep(for: .seconds(1.5))
            NSLog("Inès preview: off")
            try? await Task.sleep(for: .seconds(2.5))
            if let cover {
                NSLog("Inès preview: still-in")
                wallpaper.previewShowStill(cover: cover)
                try? await Task.sleep(for: .seconds(4))
            }
            if let video {
                NSLog("Inès preview: motion-in")
                service.showPreviewTrack(
                    title: defaults.string(forKey: "InesPreviewMotionTitle") ?? "Memories",
                    artist: defaults.string(forKey: "InesPreviewMotionArtist") ?? "Conan Gray",
                    artwork: still.flatMap { NSImage(contentsOf: $0) }
                )
                await wallpaper.previewShowMotion(still: still, video: video)
                try? await Task.sleep(for: .seconds(4))
            }
            if defaults.bool(forKey: "InesPreviewPassword") {
                NSLog("Inès preview: password-in")
                surface.model.password = LockPasswordState(isShown: true, hasInk: true)
                try? await Task.sleep(for: .seconds(3))
                NSLog("Inès preview: password-shake")
                surface.model.password.rejections += 1
                surface.model.password.hasInk = false
                try? await Task.sleep(for: .seconds(2))
            }
            if defaults.bool(forKey: "InesPreviewLyrics") {
                NSLog("Inès preview: lyrics-in")
                await lyrics.previewShow()
                NSLog("Inès preview: lyrics-up")
                try? await Task.sleep(for: .seconds(defaults.double(forKey: "InesPreviewLyricsHold").nonZero ?? 10))
                NSLog("Inès preview: lyrics-out")
                lyrics.previewHide()
                try? await Task.sleep(for: .seconds(3))
            }
            NSLog("Inès preview: off-again")
            wallpaper.previewHide()
            try? await Task.sleep(for: .seconds(2.5))
            NSLog("Inès preview: done")
            NSApp.terminate(nil)
        }
    }
    #endif
}

/// What one display's overlay needs beyond the service and the wallpaper.
@Observable
private final class LockOverlayModel {
    /// The main display: the card, the clock and the system's strips.
    var isPrimary = false
    /// The panel stays alive (hidden) while unlocked; video only plays while shown.
    var isShown = false
    var showsCard = true
    /// The card has had its entrance (artwork mode holds it for the cover).
    var cardIsRevealed = true
    /// The user's still wallpaper around the card (nil for moving wallpapers).
    var base: LockWallpaper.Slice?
    /// Where the card is, in window points from the top-left corner.
    var cardFrame: CGRect?
    /// Where the card is with artwork mode off, the only time the wallpaper
    /// copy around it shows: worked out from `cardFrame` while artwork mode
    /// moves it, so the copy is ready (and doesn't change) as it comes back.
    var restingCardFrame: CGRect?
    /// Where the lyrics are while they're up, in window points.
    var lyricsFrame: CGRect?
    /// The system's password field, which Inès draws over the artwork.
    var password = LockPasswordState()

    /// What takes clicks: the card, and the lyrics (a line seeks there).
    var hitFrames: [CGRect] {
        guard cardIsRevealed else { return [] }
        var frames: [CGRect] = []
        if showsCard, let cardFrame, !cardFrame.isEmpty { frames.append(cardFrame) }
        if let lyricsFrame, !lyricsFrame.isEmpty { frames.append(lyricsFrame) }
        return frames
    }
}

/// Root view of a lock overlay.
private struct LockOverlayView: View {
    typealias Layout = LockScreenController.Layout

    let service: NowPlayingService
    let wallpaper: WallpaperController
    let lyrics: LyricsController
    let model: LockOverlayModel
    @AppStorage(SettingsKey.cardStyle) private var style: CardStyle = .default
    /// The card has settled since artwork mode last changed (see `card`).
    @State private var coverVideoIsSettled = true

    private var artworkIsWallpaper: Bool { wallpaper.showsArtwork }

    var body: some View {
        if model.isPrimary {
            primary
        } else {
            LockArtworkLayer(controller: wallpaper, isLive: model.isShown, isPrimary: false)
                .ignoresSafeArea()
        }
    }

    private var primary: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                base
                    .frame(width: geo.size.width, height: h, alignment: .topLeading)
                    .opacity(artworkIsWallpaper ? 0 : 1)

                LockArtworkLayer(
                    controller: wallpaper,
                    isLive: model.isShown,
                    password: model.password
                )
                .frame(width: geo.size.width, height: h)

                if showsLyrics, let track = service.track {
                    lyricsColumn(track: track, in: geo.size)
                }

                if model.showsCard, service.track != nil, model.cardIsRevealed {
                    card(screenHeight: h)
                        .padding(.bottom, (h * (artworkIsWallpaper ? Layout.compactCardBottom : Layout.cardBottom)).rounded())
                        .frame(width: geo.size.width, height: h, alignment: .bottom)
                }
            }
            .animation(.siri, value: service.track == nil)
            .animation(NowPlayingCard.modeAnimation, value: artworkIsWallpaper)
            .animation(LockCoverScreen.lyricsAnimation, value: showsLyrics)
        }
        .ignoresSafeArea()
        .task(id: artworkIsWallpaper) {
            coverVideoIsSettled = false
            try? await Task.sleep(for: .seconds(NowPlayingCard.modeSettleTime))
            guard !Task.isCancelled else { return }
            coverVideoIsSettled = true
        }
    }

    /// The lyrics come with the card, once the artwork is up.
    private var showsLyrics: Bool {
        lyrics.isShowing && artworkIsWallpaper && model.cardIsRevealed
    }

    private func lyricsColumn(track: NowPlaying, in size: CGSize) -> some View {
        let frame = LockCoverScreen.lyricsFrame(in: size)
        return LockLyricsView(
            track: track,
            lyrics: lyrics.lyrics,
            fontSize: LockCoverScreen.lyricsFontSize(in: size),
            onSeek: { service.send(.seek($0)) }
        )
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .onAppear { model.lyricsFrame = frame }
        .onChange(of: frame) { _, frame in model.lyricsFrame = frame }
        .onDisappear { model.lyricsFrame = nil }
        .transition(.lyricsReveal)
    }

    /// The still wallpaper's twin around the card, feathered out so its edge
    /// never shows even if the system draws it a hair differently. The
    /// feather is baked into the slice (see `LockWallpaper`): it's drawn as
    /// is, with no live mask or blur to redo while the card animates.
    @ViewBuilder
    private var base: some View {
        if let slice = model.base {
            Image(nsImage: slice.image)
                .resizable()
                .interpolation(.high)
                .frame(width: slice.frame.width, height: slice.frame.height)
                .offset(x: slice.frame.minX, y: slice.frame.minY)
                .id(slice.image)
                .transition(.opacity)
                .animation(WallpaperController.fadeAnimation, value: model.base?.image)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func card(screenHeight h: CGFloat) -> some View {
        if let track = service.track {
            NowPlayingCard(
                track: track,
                artwork: service.cardArtwork,
                accent: service.accent,
                isExplicit: service.isExplicit,
                style: style,
                // The cover is hidden while it's the wallpaper; don't play it
                // to no one. Coming back, it waits for the card to settle:
                // starting a player mid-spring costs frames.
                motion: service.motion(isLive: model.isShown && !artworkIsWallpaper && coverVideoIsSettled),
                artworkIsWallpaper: artworkIsWallpaper,
                onArtworkTap: { service.toggleMotionArtwork() },
                wavesLive: model.isShown,
                // Dark type over a light artwork; white over everything else.
                inkDarkness: artworkIsWallpaper && wallpaper.cardIsOnLight ? 1 : 0,
                lyrics: .init(isOn: lyrics.isEnabled) { lyrics.toggle() }
            ) { service.send($0) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [artworkIsWallpaper] frame in
                model.cardFrame = frame
                let resting = Self.restingFrame(of: frame, compact: artworkIsWallpaper, screenHeight: h)
                if model.restingCardFrame != resting { model.restingCardFrame = resting }
            }
            .transition(.siriBlur)
        }
    }

    /// The card's frame with artwork mode off, from its frame `card`: in
    /// artwork mode it's lower and its header shorter.
    private static func restingFrame(of card: CGRect, compact: Bool, screenHeight h: CGFloat) -> CGRect {
        guard compact else { return card }
        let height = card.height + NowPlayingCard.compactHeaderShrink
        let bottom = h - (h * Layout.cardBottom).rounded()
        return CGRect(x: card.minX, y: bottom - height, width: card.width, height: height)
    }
}

/// Never takes keyboard focus, so typing on the lock screen keeps going to the
/// password field. Mouse events still arrive over the card (see
/// `ClickThroughHostingView`).
private final class LockScreenPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Liquid glass renders an "inactive" version in windows without an active
    /// appearance: the rim light is hidden and the lens flattens, so on the
    /// lock screen it looked like flat plastic. This panel can never be key,
    /// so claim the active *appearance* only — AppKit's "IgnoringKeyFocus"
    /// variant, which doesn't touch key status or where keystrokes go.
    /// (Private AppKit selector, like the glass materials.)
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}

/// A window that can't become key would otherwise eat the first click just to
/// "activate". Accepting first mouse sends every click straight to SwiftUI.
private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
}

#if DEBUG
private extension Double {
    var nonZero: Double? { self == 0 ? nil : self }
}
#endif
