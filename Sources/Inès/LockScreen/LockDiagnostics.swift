//
//  LockDiagnostics.swift
//  Inès
//
//  Answers "what is the lock screen actually made of?": which process owns
//  each window on screen while locked, at which window level, in which
//  WindowServer space, and that space's absolute level. That decides whether
//  Inès's space can sit *between* the lock screen's wallpaper and
//  loginwindow's own UI (clock, Touch ID prompt, password field), so the
//  system could draw those over the artwork with no cut-outs.
//
//  Off unless enabled:
//      defaults write <bundle id> InesLockDiagnostics -bool YES
//  Each lock appends three snapshots (0.5 s, 2 s and 5 s in) to
//  ~/Library/Logs/Ines/lock-windows.log. Read-only: it only asks.
//

import AppKit

enum LockDiagnostics {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "InesLockDiagnostics") }

    static func lockDidBegin(ownWindows: [Int]) {
        guard isEnabled else { return }
        for delay in [0.5, 2.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                write(snapshot(label: String(format: "+%.1fs", delay), ownWindows: ownWindows))
            }
        }
    }

    // MARK: - Snapshot

    private static func snapshot(label: String, ownWindows: [Int]) -> String {
        let sky = SkyLightQueries.shared
        var lines = ["=== lock \(label) \(ISO8601DateFormatter().string(from: Date()))"]
        lines.append("own windows: \(ownWindows)")
        for screen in NSScreen.screens {
            lines.append("screen \(screen.localizedName) frame=\(screen.frame) scale=\(screen.backingScaleFactor)")
        }

        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        lines.append("on-screen windows, front to back: \(info.count)")
        lines.append("id\towner\tpid\tlayer\talpha\tbounds\tspaces(level,type)\tname")
        for window in info {
            let id = window[kCGWindowNumber as String] as? Int ?? 0
            let owner = window[kCGWindowOwnerName as String] as? String ?? "?"
            let pid = window[kCGWindowOwnerPID as String] as? Int ?? 0
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            let alpha = window[kCGWindowAlpha as String] as? Double ?? 0
            let name = window[kCGWindowName as String] as? String ?? ""
            var bounds = CGRect.zero
            if let dict = window[kCGWindowBounds as String] as? NSDictionary {
                bounds = CGRect(dictionaryRepresentation: dict) ?? .zero
            }
            let spaces = sky.spaces(forWindow: id).map { space in
                "\(space)(\(sky.absoluteLevel(of: space).map(String.init) ?? "?"),\(sky.type(of: space).map(String.init) ?? "?"))"
            }.joined(separator: " ")
            let mark = ownWindows.contains(id) ? " ←Inès" : ""
            lines.append("\(id)\t\(owner)\t\(pid)\t\(layer)\t\(String(format: "%.2f", alpha))\t\(Int(bounds.minX)),\(Int(bounds.minY)) \(Int(bounds.width))x\(Int(bounds.height))\t\(spaces)\t\(name)\(mark)")
        }
        return lines.joined(separator: "\n") + "\n\n"
    }

    private static func write(_ text: String) {
        do {
            let directory = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Ines")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appending(path: "lock-windows.log")
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        } catch {
            NSLog("Inès: lock diagnostics couldn't write: \(error)")
        }
    }
}

/// Read-only SkyLight queries, looked up at runtime.
private final class SkyLightQueries {
    static let shared = SkyLightQueries()

    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias SpaceGetInt = @convention(c) (Int32, UInt64) -> Int32

    private let connection: Int32
    private let copySpaces: CopySpacesForWindows?
    private let getLevel: SpaceGetInt?
    private let getType: SpaceGetInt?

    private init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW)
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        connection = symbol("SLSMainConnectionID", as: MainConnectionID.self)?() ?? 0
        copySpaces = symbol("SLSCopySpacesForWindows", as: CopySpacesForWindows.self)
        getLevel = symbol("SLSSpaceGetAbsoluteLevel", as: SpaceGetInt.self)
        getType = symbol("SLSSpaceGetType", as: SpaceGetInt.self)
    }

    /// Every space the window is in (mask 7: current, other and user spaces).
    func spaces(forWindow id: Int) -> [UInt64] {
        guard let copySpaces, connection != 0,
              let array = copySpaces(connection, 7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        else { return [] }
        return array.map(\.uint64Value)
    }

    func absoluteLevel(of space: UInt64) -> Int32? { getLevel.map { $0(connection, space) } }
    func type(of space: UInt64) -> Int32? { getType.map { $0(connection, space) } }
}
