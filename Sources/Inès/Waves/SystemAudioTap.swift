//
//  SystemAudioTap.swift
//  Inès
//
//  Listens to what the Mac is playing (a Core Audio process tap on the whole
//  system output, never the microphone) so the card's level bars move with
//  the actual music. The tap feeds an aggregate device whose IO proc hands us
//  float PCM on a real-time queue; it's mixed to mono and passed on.
//
//  The first start asks for "System Audio Recording" permission
//  (NSAudioCaptureUsageDescription). Without it the tap still runs but
//  delivers silence, which `WaveSource` notices and covers for.
//

import AudioToolbox
import CoreAudio
import Foundation

nonisolated final class SystemAudioTap: @unchecked Sendable {
    enum TapError: Error {
        case coreAudio(String, OSStatus)
    }

    /// Mono samples and their sample rate, on the tap's queue.
    private let onSamples: @Sendable ([Float], Double) -> Void

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "Ines.audio-tap", qos: .userInteractive)

    init(onSamples: @escaping @Sendable ([Float], Double) -> Void) {
        self.onSamples = onSamples
    }

    deinit { stop() }

    func start() throws {
        guard procID == nil else { return }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.name = "Inès level bars"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check("create tap", AudioHardwareCreateProcessTap(description, &tap))
        tapID = tap

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        try check("read tap format", AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format))

        var aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Inès level bars",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        // The output device as the clock, as Apple's sample does.
        if let output = Self.defaultOutputUID() {
            aggregate[kAudioAggregateDeviceMainSubDeviceKey] = output
            aggregate[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output]]
        }

        var device = AudioObjectID(kAudioObjectUnknown)
        try check("create aggregate device", AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device))
        aggregateID = device

        let sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 48_000
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        let onSamples = onSamples

        var proc: AudioDeviceIOProcID?
        try check("create IO proc", AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, _, _, _ in
            guard isFloat else { return }
            let mono = Self.mixToMono(input, interleaved: interleaved)
            if !mono.isEmpty { onSamples(mono, sampleRate) }
        })
        procID = proc
        try check("start device", AudioDeviceStart(device, proc))
    }

    func stop() {
        if let procID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    // MARK: - Helpers

    private static func mixToMono(_ list: UnsafePointer<AudioBufferList>, interleaved: Bool) -> [Float] {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, let firstData = first.mData else { return [] }

        if interleaved || buffers.count == 1 {
            let channels = max(1, Int(first.mNumberChannels))
            let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            let samples = firstData.assumingMemoryBound(to: Float.self)
            var mono = [Float](repeating: 0, count: frames)
            let scale = 1 / Float(channels)
            for f in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += samples[f * channels + c] }
                mono[f] = sum * scale
            }
            return mono
        }

        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        var mono = [Float](repeating: 0, count: frames)
        var used: Float = 0
        for buffer in buffers {
            guard let data = buffer.mData, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size >= frames else { continue }
            let samples = data.assumingMemoryBound(to: Float.self)
            for f in 0..<frames { mono[f] += samples[f] }
            used += 1
        }
        if used > 1 {
            let scale = 1 / used
            for f in 0..<frames { mono[f] *= scale }
        }
        return mono
    }

    private static func defaultOutputUID() -> String? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }

        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr,
              let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    private func check(_ what: String, _ status: OSStatus) throws {
        guard status == noErr else { throw TapError.coreAudio(what, status) }
    }
}
