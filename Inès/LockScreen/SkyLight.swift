//
//  SkyLight.swift
//  Inès
//
//  The macOS lock screen sits above every normal window level, so a regular
//  NSWindow can't be drawn on it. The private SkyLight (WindowServer) framework
//  lets us create our own space with an absolute level above the lock screen
//  and move windows into it.
//
//  Private API: not App Store safe, and could break in a future macOS release.
//

import AppKit

final class SkyLightSpace {
    /// The lock overlay (artwork wallpaper and card, one window): where the
    /// system puts its own lock-screen notifications.
    static let shared = SkyLightSpace(level: 400)

    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias SpaceAddWindowsAndRemoveFromSpaces = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    /// WindowServer space levels (from CGSSpace.h):
    ///   100 setup assistant · 200 security agent · 300 screen lock ·
    ///   400 notification center at screen lock · 500 boot progress · 600 VoiceOver
    /// Must be above 300 to draw on top of the lock screen.
    private let absoluteLevel: Int32

    private let connection: Int32
    private let space: UInt64
    private let addWindows: SpaceAddWindowsAndRemoveFromSpaces

    var isAvailable: Bool { space != 0 }

    private init(level: Int32) {
        absoluteLevel = level
        guard
            let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
            let mainConnection = dlsym(handle, "SLSMainConnectionID"),
            let spaceCreate = dlsym(handle, "SLSSpaceCreate"),
            let setLevel = dlsym(handle, "SLSSpaceSetAbsoluteLevel"),
            let showSpaces = dlsym(handle, "SLSShowSpaces"),
            let add = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces")
        else {
            connection = 0
            space = 0
            addWindows = { _, _, _, _ in 0 }
            NSLog("Inès: SkyLight unavailable, lock screen overlay disabled")
            return
        }

        connection = unsafeBitCast(mainConnection, to: MainConnectionID.self)()
        space = unsafeBitCast(spaceCreate, to: SpaceCreate.self)(connection, 1, nil)
        addWindows = unsafeBitCast(add, to: SpaceAddWindowsAndRemoveFromSpaces.self)

        _ = unsafeBitCast(setLevel, to: SpaceSetAbsoluteLevel.self)(connection, space, absoluteLevel)
        _ = unsafeBitCast(showSpaces, to: ShowSpaces.self)(connection, [NSNumber(value: space)] as CFArray)
    }

    /// Moves the window into the above-lock-screen space. The window must already be
    /// ordered in so it has a valid window number.
    func adopt(_ window: NSWindow) {
        guard isAvailable, window.windowNumber > 0 else { return }
        _ = addWindows(connection, space, [NSNumber(value: window.windowNumber)] as CFArray, 7)
    }
}

/// Locks the screen immediately — same as ⌃⌘Q. Handy for testing the overlay.
enum ScreenLock {
    static func lockNow() {
        typealias LockFn = @convention(c) () -> Int32
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return }
        _ = unsafeBitCast(symbol, to: LockFn.self)()
    }
}
