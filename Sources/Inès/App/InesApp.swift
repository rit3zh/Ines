//
//  InesApp.swift
//  Inès
//
//  Created by Ritesh on 01/12/26.
//

import SwiftUI

@main
struct Ine_sApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Inès lives in its own status item (`SettingsWindowController`), which
    /// opens the settings window. SwiftUI still wants a scene: one never shown.
    var body: some Scene {
        MenuBarExtra("Inès", isInserted: .constant(false)) {
            EmptyView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let service = NowPlayingService()
    private lazy var lyrics = LyricsController(service: service)
    private lazy var wallpaper = WallpaperController(service: service)
    private lazy var lockScreen = LockScreenController(service: service, wallpaper: wallpaper, lyrics: lyrics)
    private lazy var homeScreen = HomeScreenController(service: service, wallpaper: wallpaper)
    private lazy var menuBar = MenuBarController(service: service)
    private lazy var discord = DiscordController(service: service)
    private lazy var settings = SettingsWindowController(service: service, lyrics: lyrics, discord: discord)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `ines://` links: Discord's sign-in coming back from the browser.
        // (An Apple Event handler, as SwiftUI's scenes here take no URLs.)
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURLEvent(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL)
        )
        service.start()
        wallpaper.start()
        // Told in the same turn, so the cover screen and the lyrics change together.
        lyrics.onShowingChange = { [wallpaper] in wallpaper.setShowsLyrics($0) }
        lyrics.start()
        lockScreen.start()
        homeScreen.start()
        discord.start()
        // The bloom first, so the song's item lands to its left.
        settings.start()
        menuBar.start()
    }

    @objc private func handleURLEvent(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text)
        else { return }
        if discord.auth.handle(url) { settings.show() }
    }

    /// Opening Inès again (Finder, Spotlight) while it runs shows its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }
}
