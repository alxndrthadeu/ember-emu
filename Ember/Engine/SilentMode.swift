import AudioToolbox
import Foundation

/// Whether the iPhone is in silent mode. iOS has no property for it, so
/// this plays half a second of nothing as a system sound: in silent mode
/// iOS skips it and reports back at once, otherwise only when it ends.
@MainActor
enum SilentMode {
    private static var sound: SystemSoundID?

    static func isOn() async -> Bool {
        #if DEBUG
        // Development aid: EMBER_SILENT=1 acts as if it were on.
        if ProcessInfo.processInfo.environment["EMBER_SILENT"] == "1" { return true }
        #endif
        #if targetEnvironment(simulator)
        return false
        #else
        guard let sound = prepare() else { return false }
        let start = ContinuousClock.now
        await play(sound)
        let elapsed = ContinuousClock.now - start
        #if DEBUG
        print("[ember-audio] silent mode check: \(elapsed)")
        #endif
        return elapsed < .milliseconds(250)
        #endif
    }

    /// Nonisolated, with a sendable closure: iOS answers on a queue of its
    /// own, and a closure tied to the main actor would crash there.
    private nonisolated static func play(_ sound: SystemSoundID) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            AudioServicesPlaySystemSoundWithCompletion(sound) { @Sendable in done.resume() }
        }
    }

    /// The silent file (8 kHz, 16-bit mono WAV), written once.
    private static func prepare() -> SystemSoundID? {
        if let sound { return sound }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("silence.wav")
        let samples = 4000 * 2
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var wav = Data("RIFF".utf8) + bytes(UInt32(36 + samples)) + Data("WAVEfmt ".utf8)
        wav += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1))
        wav += bytes(UInt32(8000)) + bytes(UInt32(16000)) + bytes(UInt16(2)) + bytes(UInt16(16))
        wav += Data("data".utf8) + bytes(UInt32(samples)) + Data(count: samples)
        var id: SystemSoundID = 0
        guard (try? wav.write(to: url)) != nil,
              AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return nil }
        // An interface sound: the kind silent mode silences.
        var isInterface: UInt32 = 1
        AudioServicesSetProperty(kAudioServicesPropertyIsUISound, UInt32(MemoryLayout<SystemSoundID>.size), &id,
                                 UInt32(MemoryLayout<UInt32>.size), &isInterface)
        sound = id
        return id
    }
}
