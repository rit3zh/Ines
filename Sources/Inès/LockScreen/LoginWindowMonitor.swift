//
//  LoginWindowMonitor.swift
//  Inès
//
//  What the system's password prompt is doing, read off loginwindow's own
//  log while the screen is locked. The artwork covers the prompt, and Inès
//  draws its own in its place (see `LockPasswordField`), so it needs to know
//  when the real field comes and goes, and when a password is turned down.
//
//  loginwindow logs these on every lock (subsystem
//  com.apple.loginwindow.logging):
//
//      -[LWDefaultScreenLockUI _setPasswordTextFieldHidden:] | Enter, hidden: 0|1
//      -[LWDefaultScreenLockUI authFailWithMessage:numFailedAttempts:] | enter. INCORRECT password
//      -[LWAuthServiceManager event:eventHints:reply:] | ======== SCREENLOCK ==== APEventTouchIDNoMatch =========
//
//  The field is hidden as the screen locks, shown by the first keystroke, and
//  stays up until the unlock (a Touch ID unlock shows it for an instant, too).
//  Only these lines are asked for: nothing about what's typed, its length
//  included.
//
//  Read with `/usr/bin/log stream`, which an admin user may run without
//  root. Lines arrive within a few milliseconds. Where it can't run, it
//  simply never reports: the field still comes up on the first keystroke
//  (see `LockScreenController.updateSystemPrompt`), it just doesn't shake.
//

import Foundation

final class LoginWindowMonitor {
    enum Event: Equatable {
        case fieldShown
        case fieldHidden
        /// The field shakes and empties.
        case wrongPassword
        /// The field shakes; what's typed stays.
        case unknownFinger
    }

    /// Called on the main queue.
    var onEvent: ((Event) -> Void)?

    private var process: Process?
    private var buffer = Data()

    private static let predicate = """
        process == "loginwindow" AND subsystem == "com.apple.loginwindow.logging" AND (\
        eventMessage CONTAINS "_setPasswordTextFieldHidden:] | Enter, hidden:" OR \
        eventMessage CONTAINS "INCORRECT password" OR \
        eventMessage CONTAINS "APEventTouchIDNoMatch")
        """

    func start() {
        guard process == nil else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["stream", "--style", "ndjson", "--level", "default", "--predicate", Self.predicate]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            // In order, on the main queue.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.receive(data) }
            }
        }
        process.terminationHandler = { _ in
            pipe.fileHandleForReading.readabilityHandler = nil
        }
        do {
            try process.run()
            self.process = process
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            NSLog("Inès: can't read loginwindow's log: \(error)")
        }
    }

    func stop() {
        process?.terminate()
        process = nil
        buffer.removeAll()
    }

    private func receive(_ data: Data) {
        guard process != nil, !data.isEmpty else { return }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line: line)
        }
    }

    private func handle(line: Data) {
        // The first line is a plain-text "Filtering the log data…" banner.
        guard line.first == UInt8(ascii: "{"),
              let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let message = entry["eventMessage"] as? String
        else { return }
        let event: Event?
        if message.contains("_setPasswordTextFieldHidden:") {
            let hidden = message.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("hidden: 1")
            event = hidden ? .fieldHidden : .fieldShown
        } else if message.contains("INCORRECT password") {
            event = .wrongPassword
        } else if message.contains("APEventTouchIDNoMatch") {
            event = .unknownFinger
        } else {
            event = nil
        }
        if let event { onEvent?(event) }
    }
}
