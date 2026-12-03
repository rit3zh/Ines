//
//  LeftoverWallpaper.swift
//  Inès
//
//  Inès no longer touches the desktop picture: the lock screen artwork is
//  drawn entirely by the SkyLight overlay (see `LockScreenController`).
//
//  Earlier builds swapped the real desktop picture for a still while the Mac
//  was locked. If one of them quit or crashed mid-lock, the user's own
//  wallpaper is still parked here; this puts it back, once, at launch, and
//  then deletes the old stills.
//

import AppKit

enum LeftoverWallpaper {
    /// Where earlier builds remembered the user's wallpaper per screen.
    private static let originalsKey = "originalWallpapers"
    /// Where earlier builds kept a copy of the wallpaper store (moving wallpapers).
    private static let storeBackupKey = "wallpaperStoreBackup"

    private static var storeFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }

    /// The folder earlier builds wrote their stills to.
    private static var stillsDirectory: URL? {
        try? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appending(path: Bundle.main.bundleIdentifier ?? "Ines")
            .appending(path: "Wallpapers")
    }

    static func restoreIfNeeded() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: storeBackupKey) != nil || defaults.object(forKey: originalsKey) != nil {
            if !restoreStore() { restoreOriginals() }
            defaults.removeObject(forKey: originalsKey)
        }
        deleteStills()
    }

    /// Puts the user's wallpaper back through NSWorkspace.
    private static func restoreOriginals() {
        guard let saved = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: [String: Any]] else { return }
        for screen in NSScreen.screens {
            guard let entry = saved[id(of: screen)],
                  let string = entry["url"] as? String,
                  let url = URL(string: string)
            else { continue }
            var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let scaling = entry["scaling"] as? Int { options[.imageScaling] = scaling }
            if let clipping = entry["clipping"] as? Bool { options[.allowClipping] = clipping }
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
        }
    }

    /// Writes the copied wallpaper store back and restarts WallpaperAgent so
    /// it reloads it. False when there was no copy.
    private static func restoreStore() -> Bool {
        guard let path = UserDefaults.standard.string(forKey: storeBackupKey) else { return false }
        let backup = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: backup) else {
            UserDefaults.standard.removeObject(forKey: storeBackupKey)
            return false
        }
        do {
            try data.write(to: storeFile, options: .atomic)
        } catch {
            NSLog("Inès: couldn't restore the wallpaper store: \(error)")
            return false
        }
        let restart = Process()
        restart.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        restart.arguments = ["WallpaperAgent"]
        try? restart.run()
        try? FileManager.default.removeItem(at: backup)
        UserDefaults.standard.removeObject(forKey: storeBackupKey)
        return true
    }

    /// Deletes the old stills, unless a screen still shows one (the restore
    /// didn't take): deleting it would leave that desktop blank. Also the old
    /// copy of the wallpaper store, once nothing is waiting to put it back.
    private static func deleteStills() {
        guard let directory = stillsDirectory else { return }
        if UserDefaults.standard.object(forKey: storeBackupKey) == nil {
            try? FileManager.default.removeItem(at: directory.deletingLastPathComponent().appending(path: "WallpaperStore.plist"))
        }
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let ours = directory.standardizedFileURL.path
        let inUse = NSScreen.screens.contains { screen in
            NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL.path.hasPrefix(ours) == true
        }
        guard !inUse else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    private static func id(of screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number.map { "\($0.uint32Value)" } ?? screen.localizedName
    }
}
