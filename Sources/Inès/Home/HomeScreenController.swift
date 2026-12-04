//
//  HomeScreenController.swift
//  Inès
//
//  Artwork mode on the desktop. While it's on, every display's desktop shows
//  the album: a soft gradient in the cover's colours, the cover in the
//  middle (animated when the album has an animated cover), with the song's
//  title rising out of it for a few seconds at every song change (see
//  `HomeOverlayView`), and beside it the sticky player, a card with the
//  cover running down into a progressive blur over the song, a scrub bar
//  and the transport (see `StickyPlayerView`).
//
//  The same approach as the lock screen (`LockScreenController`): windows
//  per display, made once at launch and only ordered in and out after that,
//  drawing from the same `WallpaperController` and the same decoder. Three
//  of them:
//  • the gradient, just above the system's wallpaper and below the desktop
//    icons, never taking the mouse, so icons and clicks work as usual;
//  • the cover, a window exactly its size just above the desktop icons (as
//    Canapé does it), so the pointer can reach it: hovering it brings up
//    glass controls (like, play/pause, next) and the song's title (see
//    `HomeCoverView`);
//  • the sticky player, likewise exactly its size and just above the icons,
//    or floating over every window if asked to (see `HomePlayerView`).
//  The cover and the player drag about independently (`HomeCoverMover`).
//  The desktop picture is never touched: turning artwork mode off fades back
//  to it.
//
//  The animated cover only plays while some of it is actually on screen;
//  covered by windows, or with a full-screen app up, it rests.
//

import AppKit
import SwiftUI

final class HomeScreenController {
    /// One display's windows.
    private final class Surface {
        /// The gradient, below the desktop icons.
        let panel: NSPanel
        /// The cover, above the desktop icons, taking the pointer.
        let coverPanel: NSPanel
        /// The sticky player, above the desktop icons or floating.
        let playerPanel: NSPanel
        let model: HomeOverlayModel
        /// Drag the cover and the player about and settle them in their spots.
        let coverMover: HomeCoverMover
        let playerMover: HomeCoverMover
        var observers: [NSObjectProtocol] = []

        init(panel: NSPanel, coverPanel: NSPanel, playerPanel: NSPanel, model: HomeOverlayModel) {
            self.panel = panel
            self.coverPanel = coverPanel
            self.playerPanel = playerPanel
            self.model = model
            coverMover = HomeCoverMover(panel: coverPanel, model: model, widget: .cover)
            playerMover = HomeCoverMover(panel: playerPanel, model: model, widget: .player)
            coverMover.partner = playerMover
            playerMover.partner = coverMover
            model.mover = coverMover
            model.playerMover = playerMover
            (coverPanel as? HomeScreenPanel)?.mover = coverMover
            (playerPanel as? HomeScreenPanel)?.mover = playerMover

            // Each widget's shadow hangs under it in a child window, which
            // the window server moves with it (see `HomeShadow`).
            let coverShadow = HomeShadow(widget: .cover, model: model)
            coverShadow.attach(to: coverPanel)
            coverMover.shadow = coverShadow
            let playerShadow = HomeShadow(widget: .player, model: model)
            playerShadow.attach(to: playerPanel)
            playerMover.shadow = playerShadow
        }

        /// The cover rests just above the desktop icons; the player too, or
        /// floats over the windows.
        func applyLevels() {
            var coverLevel = HomeScreenController.iconLevel
            var playerLevel = model.playerFloats ? NSWindow.Level.floating.rawValue : HomeScreenController.iconLevel
            #if DEBUG
            if HomeScreenController.forcesFloat {
                coverLevel = NSWindow.Level.floating.rawValue
                playerLevel = NSWindow.Level.floating.rawValue
            }
            #endif
            coverPanel.level = NSWindow.Level(rawValue: coverLevel)
            playerPanel.level = NSWindow.Level(rawValue: playerLevel)
            playerPanel.hasShadow = model.playerFloats
            playerPanel.collectionBehavior = model.playerFloats
                ? [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
                : [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            if playerPanel.isVisible { playerPanel.orderFrontRegardless() }
        }

        func orderFront() {
            panel.orderFrontRegardless()
            coverPanel.orderFrontRegardless()
            if model.showsPlayer { playerPanel.orderFrontRegardless() }
        }

        func orderOut() {
            panel.orderOut(nil)
            coverPanel.orderOut(nil)
            playerPanel.orderOut(nil)
            model.isHovered = false
            model.playerHovered = false
        }

        /// Every window on this display: the gradient fills it, the cover and
        /// the player sit in their spots (see `HomeCoverMover`), clear of
        /// each other.
        func place(on screen: NSScreen) {
            if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
            coverMover.place(screen: screen.frame, visible: screen.visibleFrame)
            playerMover.place(screen: screen.frame, visible: screen.visibleFrame)
            playerMover.makeRoom(for: coverMover.frame(at: coverMover.spot), vacated: HomeWidget.player.defaultSpot)
        }
    }

    private let service: NowPlayingService
    private let wallpaper: WallpaperController
    private var surfaces: [CGDirectDisplayID: Surface] = [:]
    private var observers: [NSObjectProtocol] = []
    /// The windows are up (or fading in).
    private var isUp = false
    /// Bumped on every show/hide, so a late fade-out doesn't order out a
    /// window that has since come back.
    private var generation = 0
    /// The menu's player switches, as the windows show them.
    private var showsPlayer = HomeWidget.showsPlayer
    private var playerFloats = HomeWidget.playerFloats
    /// The cover's size from Settings, as the windows have it.
    private var coverScale = HomeWidget.coverScale

    /// Just above the desktop icons (as Canapé's cover is), so the pointer
    /// reaches it; still below every app window.
    fileprivate static var iconLevel: Int { Int(CGWindowLevelForKey(.desktopIconWindow)) + 1 }

    #if DEBUG
    /// Holding the hover state, or previewing, to look at it: float the
    /// widgets over the windows, where they can be seen and captured.
    fileprivate static var forcesFloat: Bool {
        UserDefaults.standard.bool(forKey: "InesHomeForceHover") || UserDefaults.standard.bool(forKey: "InesHomePreview")
    }
    #endif

    init(service: NowPlayingService, wallpaper: WallpaperController) {
        self.service = service
        self.wallpaper = wallpaper
    }

    func start() {
        guard observers.isEmpty else { return }

        #if DEBUG
        // The lock preview draws its window at this very level, to be captured.
        if UserDefaults.standard.bool(forKey: "InesLockPreview") { return }
        #endif

        syncSurfaces()

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncSurfaces()
                self?.update()
            }
        })
        // The menu's desktop switches.
        observers.append(center.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        })

        // Settings' "Reset positions".
        observers.append(center.addObserver(
            forName: .inesResetWidgetSpots, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for surface in self.surfaces.values {
                    surface.coverMover.returnHome()
                    surface.playerMover.returnHome()
                }
            }
        })

        trackWallpaper()
        update()

        #if DEBUG
        if UserDefaults.standard.bool(forKey: "InesHomePreview") { runPreview() }
        #endif
    }

    // MARK: - Showing

    private var isEnabled: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.showOnDesktop) as? Bool ?? true
    }

    private func trackWallpaper() {
        withObservationTracking {
            _ = wallpaper.showsArtwork
        } onChange: {
            // Fires before the change lands; read the new value a beat later.
            Task { @MainActor [weak self] in
                self?.trackWallpaper()
                self?.update()
            }
        }
    }

    private func update() {
        updatePlayerSettings()
        updateCoverScale()
        let up = isEnabled && wallpaper.showsArtwork
        guard up != isUp else { return }
        isUp = up
        generation += 1
        if up { show() } else { hide() }
    }

    /// The menu's player switches: it blur-fades in or out on its own, or
    /// moves between resting on the desktop and floating.
    private func updatePlayerSettings() {
        let shows = HomeWidget.showsPlayer, floats = HomeWidget.playerFloats
        guard shows != showsPlayer || floats != playerFloats else { return }
        let appearing = shows && !showsPlayer
        let leaving = !shows && showsPlayer
        showsPlayer = shows
        playerFloats = floats

        for surface in surfaces.values {
            surface.model.showsPlayer = shows
            surface.model.playerFloats = floats
            surface.applyLevels()
            if appearing, isUp { surface.playerPanel.orderFrontRegardless() }
            if leaving { surface.model.playerHovered = false }
        }
        if leaving {
            let generation = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + HomeOverlayView.hideDuration + 0.05) { [weak self] in
                guard let self, self.generation == generation, !self.showsPlayer else { return }
                for surface in self.surfaces.values { surface.playerPanel.orderOut(nil) }
                self.updateVisibility()
            }
        }
        updateVisibility()
    }

    /// Settings' cover size: every display's cover window resizes in its spot.
    private func updateCoverScale() {
        let scale = HomeWidget.coverScale
        guard scale != coverScale else { return }
        coverScale = scale
        for surface in surfaces.values { surface.model.coverScale = scale }
        syncSurfaces()
    }

    private func show() {
        for surface in surfaces.values {
            surface.orderFront()
            surface.model.isShown = true
        }
        updateVisibility()
    }

    /// Fades back to the system's wallpaper, then orders the windows out.
    private func hide() {
        let generation = generation
        for surface in surfaces.values {
            surface.model.isShown = false
            surface.model.isHovered = false
            surface.model.playerHovered = false
        }
        updateVisibility()
        DispatchQueue.main.asyncAfter(deadline: .now() + HomeOverlayView.hideDuration + 0.05) { [weak self] in
            guard let self, self.generation == generation else { return }
            for surface in self.surfaces.values { surface.orderOut() }
            self.updateVisibility()
        }
    }

    /// Tells the wallpaper whether anyone can see the desktop's copy, so the
    /// animated cover only plays to someone.
    private func updateVisibility() {
        var any = false
        for surface in surfaces.values {
            let model = surface.model
            let desktopShows = isUp && surface.panel.isVisible && surface.panel.occlusionState.contains(.visible)
            // Floating, the player is in sight whatever covers the desktop.
            let floatingShows = isUp && model.showsPlayer && model.playerFloats
                && surface.playerPanel.isVisible && surface.playerPanel.occlusionState.contains(.visible)
            let playerShows = model.showsPlayer && (desktopShows || floatingShows)
            if model.isOnScreen != desktopShows { model.isOnScreen = desktopShows }
            if model.playerOnScreen != playerShows { model.playerOnScreen = playerShows }
            any = any || desktopShows || playerShows
        }
        if wallpaper.homeIsVisible != any { wallpaper.homeIsVisible = any }
    }

    // MARK: - Displays

    /// One surface per display, sized to it. A resolution change only
    /// resizes the windows.
    private func syncSurfaces() {
        let screens = NSScreen.screens
        let main = screens.first.map(Self.displayID(of:))
        var seen = Set<CGDirectDisplayID>()
        for screen in screens {
            let id = Self.displayID(of: screen)
            seen.insert(id)
            let surface = surfaces[id] ?? makeSurface(screen: screen)
            surfaces[id] = surface
            surface.model.isPrimary = id == main
            surface.place(on: screen)
            if isUp, !surface.panel.isVisible {
                surface.orderFront()
                surface.model.isShown = true
            }
        }
        for (id, surface) in surfaces where !seen.contains(id) {
            surface.model.isShown = false
            surface.orderOut()
            surface.observers.forEach(NotificationCenter.default.removeObserver)
            surfaces[id] = nil
        }
        updateVisibility()
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    // MARK: - Windows

    private func makeSurface(screen: NSScreen) -> Surface {
        let frame = screen.frame
        let model = HomeOverlayModel()
        model.showsPlayer = showsPlayer
        model.playerFloats = playerFloats
        model.coverScale = coverScale

        // Just above the system's wallpaper, below the desktop icons.
        let panel = Self.makePanel(frame: frame, level: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: HomeOverlayView(service: service, wallpaper: wallpaper, model: model))
        host.sizingOptions = []
        panel.contentView = host

        let coverPanel = Self.makeWidgetPanel(
            frame: HomeWidget.cover.centeredRect(on: frame.size),
            root: HomeCoverView(service: service, wallpaper: wallpaper, model: model)
        ) { [weak model] hovering in
            guard let model, model.isHovered != hovering else { return }
            model.isHovered = hovering
        }
        let playerPanel = Self.makeWidgetPanel(
            frame: HomeWidget.player.centeredRect(on: frame.size),
            root: HomePlayerView(service: service, wallpaper: wallpaper, model: model)
        ) { [weak model] hovering in
            guard let model, model.playerHovered != hovering else { return }
            model.playerHovered = hovering
        }

        let surface = Surface(panel: panel, coverPanel: coverPanel, playerPanel: playerPanel, model: model)
        surface.applyLevels()
        surface.place(on: screen)
        for window in [panel, playerPanel] {
            surface.observers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateVisibility() }
            })
        }
        return surface
    }

    /// A widget's window: exactly its size, taking the pointer.
    private static func makeWidgetPanel<Root: View>(frame: CGRect, root: Root, onHover: @escaping (Bool) -> Void) -> NSPanel {
        let panel = makePanel(frame: frame, level: iconLevel)
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        let host = HomeWidgetHostingView(rootView: root)
        host.sizingOptions = []
        host.onHover = onHover
        panel.contentView = host
        return panel
    }

    private static func makePanel(frame: CGRect, level: Int) -> NSPanel {
        let panel = HomeScreenPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: level)
        // On every Space, and left where it is by Mission Control, like the
        // wallpaper itself.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        return panel
    }

    // MARK: - Debug preview

    #if DEBUG
    /// Artwork mode on the desktop with a stand-in song, the widgets floated
    /// over the other windows so they can be captured (`screencapture -l
    /// <id>`). Launch with `-InesHomePreview YES -InesPreviewCover <img>`,
    /// optionally `-InesPreviewCover2 <img>` (a song change 5 s in). Logs
    /// "Inès home preview: …".
    private func runPreview() {
        let defaults = UserDefaults.standard
        guard let cover = defaults.string(forKey: "InesPreviewCover").flatMap({ NSImage(contentsOfFile: $0) }) else { return }
        let second = defaults.string(forKey: "InesPreviewCover2").flatMap { NSImage(contentsOfFile: $0) }
        let title = defaults.string(forKey: "InesPreviewTitle") ?? "Brazil"
        let artist = defaults.string(forKey: "InesPreviewArtist") ?? "Declan McKenna"
        let service = service, wallpaper = wallpaper
        Task { @MainActor [weak self] in
            service.showPreviewTrack(title: title, artist: artist, artwork: cover)
            wallpaper.previewShowStill(cover: cover)
            try? await Task.sleep(for: .seconds(1))
            for surface in self.map({ Array($0.surfaces.values) }) ?? [] {
                NSLog("Inès home preview: cover %d player %d gradient %d",
                      surface.coverPanel.windowNumber, surface.playerPanel.windowNumber, surface.panel.windowNumber)
            }
            guard let second else { return }
            try? await Task.sleep(for: .seconds(4))
            NSLog("Inès home preview: song change")
            service.showPreviewTrack(title: "Kill Bill", artist: "SZA", artwork: second)
            wallpaper.previewShowStill(cover: second)
        }
    }
    #endif
}

/// What one display's desktop windows need beyond the service and the wallpaper.
@Observable
final class HomeOverlayModel {
    var isPrimary = false
    /// Artwork mode is up on the desktop (or fading in).
    var isShown = false
    /// Some of the desktop is on screen right now.
    var isOnScreen = false
    /// The pointer is over the cover.
    var isHovered = false
    /// The cover's size from Settings (`HomeWidget.coverScale`).
    var coverScale: CGFloat = 1

    /// The sticky player is on the desktop.
    var showsPlayer = true
    /// It floats above app windows (its window casts its own shadow).
    var playerFloats = false
    /// Some of the player is on screen right now.
    var playerOnScreen = false
    /// The pointer is over the player.
    var playerHovered = false

    @ObservationIgnored weak var mover: HomeCoverMover?
    @ObservationIgnored weak var playerMover: HomeCoverMover?
}

/// Never takes focus: the gradient's window doesn't take the mouse either,
/// so the desktop beneath (icons, clicks, drags) works as if it weren't
/// there; the widgets' windows take clicks on their controls without
/// activating Inès.
///
/// A widget's window hands a drag to the window server (`performDrag`),
/// which moves it under the pointer at the display's full rate, untouched
/// by whatever the main thread is doing; `HomeCoverMover` picks it up again
/// when it's let go. A press that doesn't travel stays a click.
private final class HomeScreenPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Set on the widgets' windows: they can be dragged.
    weak var mover: HomeCoverMover?
    private var press: NSEvent?
    private var isDragging = false

    /// How far the pointer travels before a press becomes a drag.
    private static let dragThreshold: CGFloat = 3

    override func sendEvent(_ event: NSEvent) {
        guard let mover else { return super.sendEvent(event) }
        switch event.type {
        case .leftMouseDown:
            press = event
            isDragging = false
        case .leftMouseDragged:
            if isDragging { return }
            if let press, mover.canDrag,
               hypot(event.locationInWindow.x - press.locationInWindow.x,
                     event.locationInWindow.y - press.locationInWindow.y) >= Self.dragThreshold {
                isDragging = true
                cancelPress(event)
                mover.dragBegan()
                performDrag(with: press)
                return
            }
        case .leftMouseUp:
            press = nil
            if isDragging {
                isDragging = false
                mover.dragEnded()
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    /// Ends SwiftUI's press far from every control, so the button under the
    /// pointer is cancelled rather than clicked when the drag lets go.
    private func cancelPress(_ event: NSEvent) {
        guard let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [],
            timestamp: event.timestamp, windowNumber: windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 0
        ) else { return }
        super.sendEvent(up)
    }
}

/// A widget's window content. Reports the pointer coming and going whether
/// or not Inès is active (it never is, here), and lets the first click on a
/// control act at once.
private final class HomeWidgetHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?

    required init(rootView: Content) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if hoverArea == nil {
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self
            )
            addTrackingArea(area)
            hoverArea = area
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if event.trackingArea === hoverArea { onHover?(true) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === hoverArea { onHover?(false) }
    }
}
