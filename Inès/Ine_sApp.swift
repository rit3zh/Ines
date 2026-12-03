//
//  Ine_sApp.swift
//  Inès
//
//  Created by Ritesh on 01/12/26.
//

import SwiftUI

@main
struct Ine_sApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            ContentView(service: appDelegate.service)
        } label: {
            Image(systemName: "music.note")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let service = NowPlayingService()
    private lazy var wallpaper = WallpaperController(service: service)
    private lazy var lockScreen = LockScreenController(service: service, wallpaper: wallpaper)
    private lazy var homeScreen = HomeScreenController(service: service, wallpaper: wallpaper)

    func applicationDidFinishLaunching(_ notification: Notification) {
        service.start()
        wallpaper.start()
        lockScreen.start()
        homeScreen.start()
    }
}
