//
//  ines-capture.swift
//  Inès tools
//
//  Records the main display with ScreenCaptureKit, for the website's demo
//  footage of Inès's desktop artwork mode.
//
//  Build:  swiftc -O -parse-as-library Tools/capture/ines-capture.swift -o <out>/ines-capture
//  Run:    ines-capture --out demo.mov --seconds 90 [--reveal-desktop] [--audio] [--cursor]
//                       [--no-menu-bar] [--fps 60] [--codec hevc|h264|prores] [--exclude <bundle id>]...
//
//  --reveal-desktop hides every regular app except Finder and Inès for the
//  take, and unhides them afterwards. Merely leaving their windows out of
//  the capture (--exclude) isn't enough for artwork mode: Inès pauses its
//  animated cover while windows cover it, so the desktop has to really be
//  visible.
//
//  --on-lock [--lock-now] [--dir <folder>] instead records the lock screen,
//  from the lock to the unlock, into <folder>, then quits (see
//  `LockRecorder`). `record-lock.sh` runs it that way.
//
//  Stops after --seconds, or on Ctrl-C / SIGTERM, always finishing the file.
//  Needs Screen Recording permission for whatever launched it (Terminal,
//  VS Code, …).
//

import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit

struct Options {
    var out = URL(filePath: "ines-capture.mov")
    var seconds: Double?
    var fps = 60
    var codec = AVVideoCodecType.hevc
    var audio = false
    var cursor = false
    var revealDesktop = false
    var noMenuBar = false
    var onLock = false
    var lockNow = false
    var dir = URL(filePath: FileManager.default.currentDirectoryPath)
    var exclude: [String] = []

    static let ines = "prod-ine-s.Ine-s"

    static func parse() -> Options {
        var o = Options()
        var args = CommandLine.arguments.dropFirst().makeIterator()
        while let arg = args.next() {
            switch arg {
            case "--out": o.out = URL(filePath: args.next() ?? "ines-capture.mov")
            case "--seconds": o.seconds = args.next().flatMap(Double.init)
            case "--fps": o.fps = args.next().flatMap(Int.init) ?? 60
            case "--codec":
                switch args.next() {
                case "h264": o.codec = .h264
                case "prores": o.codec = .proRes422HQ
                default: o.codec = .hevc
                }
            case "--audio": o.audio = true
            case "--cursor": o.cursor = true
            case "--reveal-desktop": o.revealDesktop = true
            case "--no-menu-bar": o.noMenuBar = true
            case "--on-lock": o.onLock = true
            case "--lock-now": o.lockNow = true
            case "--dir": o.dir = URL(filePath: args.next() ?? ".")
            case "--exclude": if let id = args.next() { o.exclude.append(id) }
            default:
                FileHandle.standardError.write(Data("unknown option \(arg)\n".utf8))
                exit(2)
            }
        }
        return o
    }
}

/// Hides the other apps so the desktop shows, and puts everything back.
@MainActor
final class DesktopReveal {
    private var hidden: [NSRunningApplication] = []
    private var cursor: CGPoint?

    func reveal(parkingAwayFrom avoid: [CGRect]) {
        let keep: Set<String> = ["com.apple.finder", Options.ines]
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && !app.isHidden
            && !keep.contains(app.bundleIdentifier ?? "") && app.processIdentifier != getpid() {
            if app.hide() { hidden.append(app) }
        }
        // Park the pointer on bare desktop, so no widget sits in its hover
        // state, away from the screen's hot corners.
        cursor = CGEvent(source: nil)?.location
        let main = CGDisplayBounds(CGMainDisplayID())
        let candidates = stride(from: 0.12, through: 0.88, by: 0.04).flatMap { fx in
            stride(from: 0.15, through: 0.85, by: 0.05).map { fy in
                CGPoint(x: main.minX + main.width * fx, y: main.minY + main.height * fy)
            }
        }
        if let spot = candidates.first(where: { p in !avoid.contains { $0.insetBy(dx: -40, dy: -40).contains(p) } }) {
            CGWarpMouseCursorPosition(spot)
        }
    }

    func restore() {
        for app in hidden { app.unhide() }
        hidden = []
        if let cursor { CGWarpMouseCursorPosition(cursor) }
        cursor = nil
    }
}

final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, SCStreamOutput, @unchecked Sendable {
    private var stream: SCStream?
    private var finished: Once?
    /// macOS ended the stream itself (it does a few seconds into a lock).
    /// The recording output has already closed the file by then.
    private(set) var isDead = false
    var onDeath: (@Sendable (Error) -> Void)?

    private var output: SCRecordingOutput?
    private var options: Options?
    private(set) var recordingStarted: Date?

    /// `recording: false` runs the stream without writing a file yet; call
    /// `beginRecording()` to start the file on the live stream.
    func start(_ o: Options, recording: Bool = true) async throws {
        options = o
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw CocoaError(.featureUnsupported)
        }
        let excluded = content.applications.filter { o.exclude.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])

        let config = SCStreamConfiguration()
        // Native pixels, not points.
        let scale = Int(filter.pointPixelScale.rounded())
        config.width = Int(filter.contentRect.width) * max(scale, 1)
        config.height = Int(filter.contentRect.height) * max(scale, 1)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(o.fps))
        config.queueDepth = 8
        config.showsCursor = o.cursor
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorSpaceName = CGColorSpace.displayP3
        config.capturesAudio = o.audio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        // A frame sink, so the stream runs; the recording output writes the file.
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .global(qos: .utility))
        if o.audio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: .global(qos: .utility)) }

        if recording { try addOutput(to: stream, o) }

        try await stream.startCapture()
        self.stream = stream
        log((recording ? "recording" : "armed") + " \(config.width)×\(config.height) @ \(o.fps) fps → \(o.out.lastPathComponent)")

        // The system's purple "recording" pill in the menu bar is a Window
        // Server window ("StatusIndicator") that only exists once capture has
        // started, so it can't be in the first filter: leave it out now. The
        // first few frames may still show it; trim them.
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let now = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { continue }
            let indicators = now.windows.filter { $0.title == "StatusIndicator" }
            guard !indicators.isEmpty else { continue }
            // On macOS 26+ the status items (and the screen-sharing pill
            // Control Center adds while capturing) are drawn inside the one
            // "Menubar" window, so the pill can only go with the whole bar.
            let menuBar = o.noMenuBar ? now.windows.filter { ["Menubar", "underbelly"].contains($0.title ?? "") } : []
            let leftOut = indicators + menuBar + now.windows.filter { o.exclude.contains($0.owningApplication?.bundleIdentifier ?? "") }
            try? await stream.updateContentFilter(SCContentFilter(display: display, excludingWindows: leftOut))
            log("left out \(indicators.count) recording indicator window(s)")
            break
        }
    }

    private func addOutput(to stream: SCStream, _ o: Options) throws {
        try? FileManager.default.removeItem(at: o.out)
        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = o.out
        rc.outputFileType = o.out.pathExtension.lowercased() == "mp4" ? .mp4 : .mov
        rc.videoCodecType = o.codec
        let recording = SCRecordingOutput(configuration: rc, delegate: self)
        try stream.addRecordingOutput(recording)
        output = recording
        recordingStarted = .now
    }

    /// Starts the file on a stream started with `recording: false`.
    func beginRecording() {
        guard let stream, let options, output == nil, !isDead else { return }
        do { try addOutput(to: stream, options) } catch {
            log("couldn't start the ScreenCaptureKit file: \(error.localizedDescription)")
        }
    }

    var isRecording: Bool { output != nil }

    func stop() async {
        guard let stream, !isDead else { return }
        self.stream = nil
        guard output != nil else {
            // Armed only: no file to finish.
            try? await stream.stopCapture()
            return
        }
        // Whichever comes first: the file is finished, or 5 s pass. Never
        // wait forever on a stream that won't report back.
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let once = Once { c.resume() }
            finished = once
            Task { try? await stream.stopCapture() }
            Task { try? await Task.sleep(for: .seconds(5)); once.fire() }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        log("stream stopped: \(error.localizedDescription)")
        isDead = true
        finished?.fire()
        onDeath?(error)
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        finished?.fire()
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        log("recording failed: \(error.localizedDescription)")
        finished?.fire()
    }
}

/// Runs its action once, from whichever thread gets there first.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?
    init(_ action: @escaping () -> Void) { self.action = action }
    func fire() {
        lock.lock(); let a = action; action = nil; lock.unlock()
        a?()
    }
}

func log(_ s: String) { FileHandle.standardError.write(Data("[ines-capture] \(s)\n".utf8)) }

/// Inès's on-screen windows, in global display coordinates.
func inesWindowFrames() -> [CGRect] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: Options.ines).map(\.processIdentifier))
    return list.compactMap { info in
        guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
              let b = info[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: b) else { return nil }
        // Skip the full-screen gradient: only the widgets matter.
        return rect.width >= CGDisplayBounds(CGMainDisplayID()).width ? nil : rect
    }
}

/// The pre-ScreenCaptureKit display stream, reached with dlsym: the SDK
/// marks it obsolete from macOS 15, but CoreGraphics still has it and it
/// still streams. It's a second, independent path to the screen, kept for
/// the lock screen, where macOS ends ScreenCaptureKit streams a few seconds
/// in. Video only; HEVC straight to a .mov.
final class DisplayStreamWriter: @unchecked Sendable {
    private typealias Handler = @convention(block) (Int32, UInt64, IOSurfaceRef?, OpaquePointer?) -> Void
    private typealias Create = @convention(c) (UInt32, Int, Int, Int32, CFDictionary?, DispatchQueue, Handler) -> Unmanaged<CFTypeRef>?
    private typealias Control = @convention(c) (CFTypeRef) -> Int32

    let url: URL
    private let queue = DispatchQueue(label: "ines-capture.display-stream")
    private var stream: CFTypeRef?
    private var stopFn: Control?
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var started = false
    /// Frames are only kept once this is set: the stream runs from before
    /// the lock (macOS won't start one on a locked screen), and the frames
    /// until the lock are thrown away.
    private var isRecording = false
    private var firstFrame: CMTime?
    private var lastFrame: CMTime?
    private(set) var frames = 0
    private(set) var blanks = 0
    private(set) var dropped = 0

    init(url: URL, fps: Int) throws {
        self.url = url
        let display = CGMainDisplayID()
        let mode = CGDisplayCopyDisplayMode(display)
        let width = mode?.pixelWidth ?? CGDisplayPixelsWide(display)
        let height = mode?.pixelHeight ?? CGDisplayPixelsHigh(display)

        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 45_000_000,
                AVVideoExpectedSourceFrameRateKey: fps,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)

        guard let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let createSym = dlsym(cg, "CGDisplayStreamCreateWithDispatchQueue"),
              let startSym = dlsym(cg, "CGDisplayStreamStart"),
              let stopSym = dlsym(cg, "CGDisplayStreamStop") else {
            throw CocoaError(.featureUnsupported)
        }
        func key(_ name: String) -> CFString? {
            dlsym(cg, name)?.assumingMemoryBound(to: CFString.self).pointee
        }
        var properties: [CFString: Any] = [:]
        if let k = key("kCGDisplayStreamShowCursor") { properties[k] = false }
        if let k = key("kCGDisplayStreamQueueDepth") { properties[k] = 8 }
        if let k = key("kCGDisplayStreamMinimumFrameTime") { properties[k] = 1.0 / Double(fps) }

        let handler: Handler = { [unowned self] status, time, surface, _ in
            // 0 complete, 1 idle (nothing changed), 2 blank, 3 stopped.
            switch status {
            case 0:
                guard let surface else { return }
                self.append(surface, hostTime: time)
            case 2:
                if self.isRecording { self.blanks += 1 }
            default:
                break
            }
        }
        let create = unsafeBitCast(createSym, to: Create.self)
        // '420v': the same 4:2:0 video-range format the encoder wants.
        guard let made = create(display, width, height, 0x3432_3076, properties as CFDictionary, queue, handler) else {
            throw CocoaError(.featureUnsupported)
        }
        stream = made.takeRetainedValue()
        stopFn = unsafeBitCast(stopSym, to: Control.self)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        guard unsafeBitCast(startSym, to: Control.self)(stream!) == 0 else { throw CocoaError(.featureUnsupported) }
        log("display stream \(width)×\(height) → \(url.lastPathComponent)")
    }

    func beginRecording() {
        queue.async { self.isRecording = true }
    }

    /// Seconds between the first and last frame kept.
    var covered: Double {
        queue.sync {
            guard let firstFrame, let lastFrame else { return 0 }
            return (lastFrame - firstFrame).seconds
        }
    }

    private func append(_ surface: IOSurfaceRef, hostTime: UInt64) {
        guard isRecording else { return }
        var unmanaged: Unmanaged<CVPixelBuffer>?
        guard CVPixelBufferCreateWithIOSurface(nil, surface, nil, &unmanaged) == kCVReturnSuccess,
              let buffer = unmanaged?.takeRetainedValue() else { return }
        let time = CMClockMakeHostTimeFromSystemUnits(hostTime)
        if !started {
            writer.startSession(atSourceTime: time)
            started = true
        }
        if input.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: time) {
            frames += 1
            if firstFrame == nil { firstFrame = time }
            lastFrame = time
        } else {
            dropped += 1
        }
    }

    func stop() async {
        if let stream, let stopFn { _ = stopFn(stream) }
        stream = nil
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                guard started else {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    c.resume()
                    return
                }
                input.markAsFinished()
                writer.finishWriting { c.resume() }
            }
        }
    }
}

/// `--on-lock`: records the lock screen, from the lock until the unlock,
/// then saves and quits. A take saves
///   lock-<time>.mov       display stream (video only)
///   lock-<time>-sck.mov   ScreenCaptureKit (video + audio)
///
/// macOS won't START a capture on a locked screen (the display stream comes
/// back empty, ScreenCaptureKit says "user declined TCCs"), so both are
/// started while unlocked, "armed" (frames thrown away), and only begin
/// keeping frames at the lock. ScreenCaptureKit is then cut off ~6.5 s into
/// the lock; the display stream is the one meant to run to the unlock.
/// `--lock-now` locks the Mac itself after a 3 s countdown.
@MainActor
final class LockRecorder {
    private let options: Options
    private var session: Session?
    private var observers: [NSObjectProtocol] = []
    private var isLocked = false

    init(options: Options) { self.options = options }

    func start() async {
        let center = DistributedNotificationCenter.default()
        // INES_CAPTURE_TEST=1 listens for stand-in notifications instead, to
        // try the pipeline without locking (posting the real ones would make
        // Inès put up its lock overlay).
        let test = ProcessInfo.processInfo.environment["INES_CAPTURE_TEST"] == "1"
        let lock = test ? "ines.capture.test.lock" : "com.apple.screenIsLocked"
        let unlock = test ? "ines.capture.test.unlock" : "com.apple.screenIsUnlocked"
        observers.append(center.addObserver(forName: .init(lock), object: nil, queue: .main) { _ in
            Task { @MainActor in self.didLock() }
        })
        observers.append(center.addObserver(forName: .init(unlock), object: nil, queue: .main) { _ in
            Task { @MainActor in await self.didUnlock() }
        })

        await arm()
        guard session?.canRecord == true else {
            log("not locking: nothing can record.")
            exit(1)
        }
        if options.lockNow && !test {
            for n in [3, 2, 1] {
                log("locking in \(n)…")
                try? await Task.sleep(for: .seconds(1))
            }
            // Start keeping frames now, so the lock's own transition is in.
            session?.beginRecording()
            ScreenLock.now()
        } else {
            log("lock the Mac (⌃⌘Q) to record; unlock to stop and save. Ctrl-C to quit.")
        }
    }

    /// Streams running, not yet keeping frames.
    private func arm() async {
        let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: .current, calendar: .current))
        let session = Session(options: options, stamp: stamp)
        self.session = session
        await session.arm()
    }

    private func didLock() {
        guard !isLocked else { return }
        isLocked = true
        log("locked — recording")
        session?.beginRecording()
    }

    private func didUnlock() async {
        guard isLocked else { return }
        isLocked = false
        log("unlocked — saving")
        if let session {
            self.session = nil
            await session.end()
        }
        // One take per run: lock, unlock, saved, done.
        exit(0)
    }

    /// Stops a take in progress, for Ctrl-C.
    func finish() async {
        guard let session else { return }
        self.session = nil
        await session.end(saving: isLocked)
    }

    @MainActor
    final class Session {
        let options: Options
        let stamp: String
        private var display: DisplayStreamWriter?
        private var sck: Recorder?
        private var began: Date?
        private var sckDiedAfter: Double?

        init(options: Options, stamp: String) {
            self.options = options
            self.stamp = stamp
        }

        private func file(_ suffix: String) -> URL {
            options.dir.appending(path: "lock-\(stamp)\(suffix).mov")
        }

        func arm() async {
            do {
                display = try DisplayStreamWriter(url: file(""), fps: options.fps)
            } catch {
                log("display stream unavailable: \(error.localizedDescription)")
            }
            var o = options
            o.out = file("-sck")
            o.audio = true
            let recorder = Recorder()
            recorder.onDeath = { _ in
                Task { @MainActor in
                    if let began = self.began, self.sckDiedAfter == nil {
                        self.sckDiedAfter = Date.now.timeIntervalSince(began)
                        log(String(format: "macOS stopped ScreenCaptureKit %.1f s into the lock", self.sckDiedAfter!))
                    }
                }
            }
            do {
                try await recorder.start(o, recording: false)
                sck = recorder
            } catch {
                log("ScreenCaptureKit unavailable: \(error.localizedDescription)")
            }
            if display == nil && sck == nil {
                log("nothing to record with — is Screen Recording allowed for this terminal app?")
            }
        }

        var canRecord: Bool { display != nil || sck != nil }

        func beginRecording() {
            guard began == nil else { return }
            began = .now
            display?.beginRecording()
            sck?.beginRecording()
        }

        func end(saving: Bool = true) async {
            await sck?.stop()
            await display?.stop()
            guard saving, let began else { return }
            log(String(format: "lock lasted %.1f s", Date.now.timeIntervalSince(began)))
            if let display {
                log(String(format: "display stream kept %.1f s: %d frames, %d blank, %d dropped",
                           display.covered, display.frames, display.blanks, display.dropped))
            }
            for url in [file(""), file("-sck")] where FileManager.default.fileExists(atPath: url.path) {
                let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
                log(String(format: "saved %@  (%.1f s)", url.lastPathComponent, duration))
            }
        }
    }
}

/// Locks the screen at once, like ⌃⌘Q (login.framework, private).
enum ScreenLock {
    static func now() {
        typealias LockFn = @convention(c) () -> Int32
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else {
            log("couldn't lock: lock it yourself (⌃⌘Q)")
            return
        }
        _ = unsafeBitCast(symbol, to: LockFn.self)()
    }
}

@main
struct Main {
    @MainActor
    static func main() async {
        let o = Options.parse()
        _ = NSApplication.shared  // AppKit, for hiding apps

        if o.onLock {
            // Screen Recording permission belongs to the app the shell runs
            // in (Terminal, VS Code…), not to this tool.
            if !CGPreflightScreenCaptureAccess() {
                CGRequestScreenCaptureAccess()
                log("""
                    no Screen Recording permission for the app this runs in.
                      System Settings › Privacy & Security › Screen & System Audio Recording:
                      turn on the terminal app you ran this from (e.g. Terminal), then quit it
                      (⌘Q), reopen it and run this again.
                    """)
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                exit(1)
            }
            try? FileManager.default.createDirectory(at: o.dir, withIntermediateDirectories: true)
            let recorder = LockRecorder(options: o)
            await recorder.start()
            for sig in [SIGINT, SIGTERM] {
                signal(sig, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                source.setEventHandler {
                    Task { @MainActor in
                        await recorder.finish()
                        exit(0)
                    }
                }
                source.resume()
                sources.append(source)
            }
            // Keep running; everything happens on notifications.
            while true { try? await Task.sleep(for: .seconds(3600)) }
        }
        let reveal = DesktopReveal()
        if o.revealDesktop {
            reveal.reveal(parkingAwayFrom: inesWindowFrames())
            // Give the window server a beat to update occlusion, so Inès
            // resumes its video before the first frame.
            try? await Task.sleep(for: .seconds(1.5))
        }

        let recorder = Recorder()
        do {
            try await recorder.start(o)
        } catch {
            log("couldn't start: \(error.localizedDescription)")
            reveal.restore()
            exit(1)
        }

        // Stop on time, or on a signal.
        let stopSignal = AsyncStream<Void> { continuation in
            for sig in [SIGINT, SIGTERM] {
                signal(sig, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                source.setEventHandler { continuation.yield() }
                source.resume()
                Self.sources.append(source)
            }
            if let seconds = o.seconds {
                Task { try? await Task.sleep(for: .seconds(seconds)); continuation.yield() }
            }
        }
        for await _ in stopSignal { break }

        await recorder.stop()
        reveal.restore()
        log("saved \(o.out.path)")
        exit(0)
    }

    @MainActor static var sources: [DispatchSourceSignal] = []
}
