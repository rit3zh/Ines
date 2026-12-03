//
//  AppleScriptRunner.swift
//  Inès
//

import Foundation

nonisolated struct AppleScriptError: Error, Sendable {
    let code: Int
    let message: String

    init(_ info: NSDictionary) {
        code = info[NSAppleScript.errorNumber] as? Int ?? 0
        message = info[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error"
    }

    /// The user denied Inès permission to control the app (System Settings › Privacy › Automation).
    var isPermissionDenied: Bool { code == -1743 || code == -1744 }
}

/// Runs AppleScript off the main thread. NSAppleScript isn't thread-safe, so every
/// script runs on one serial queue and compiled scripts are cached there.
nonisolated final class AppleScriptRunner: @unchecked Sendable {
    static let shared = AppleScriptRunner()

    private let queue = DispatchQueue(label: "ines.applescript", qos: .userInitiated)
    private var compiled: [String: NSAppleScript] = [:]

    func run<T: Sendable>(
        _ source: String,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let script: NSAppleScript
                if let cached = self.compiled[source] {
                    script = cached
                } else if let fresh = NSAppleScript(source: source) {
                    self.compiled[source] = fresh
                    script = fresh
                } else {
                    continuation.resume(throwing: AppleScriptError(["NSAppleScriptErrorMessage": "Could not create script"]))
                    return
                }

                var error: NSDictionary?
                let result = script.executeAndReturnError(&error)
                if let error {
                    continuation.resume(throwing: AppleScriptError(error))
                } else {
                    continuation.resume(returning: parse(result))
                }
            }
        }
    }

    func run(_ source: String) async throws {
        try await run(source) { _ in () }
    }
}

nonisolated extension NSAppleEventDescriptor {
    /// 1-based list access that tolerates short lists and `missing value`.
    func string(at index: Int) -> String {
        guard index <= numberOfItems else { return "" }
        return atIndex(index)?.stringValue ?? ""
    }

    func double(at index: Int) -> Double {
        guard index <= numberOfItems, let item = atIndex(index) else { return 0 }
        if let s = item.stringValue, let d = Double(s) { return d }
        return item.doubleValue
    }
}
