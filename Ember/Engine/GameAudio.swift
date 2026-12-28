import Observation
import AVFoundation
import Foundation

/// The game's sound, and how it shares the speaker with other apps.
@MainActor
@Observable
final class GameAudio {
    static let shared = GameAudio()

    /// OpenAL's AL_GAIN.
    private static let alGain: Int32 = 0x100A

    /// The game's sound on or off. Applies at once.
    var soundOn = UserDefaults.standard.object(forKey: "settings.gameSound") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(soundOn, forKey: "settings.gameSound")
            apply()
        }
    }

    /// Let music from other apps keep playing under the game.
    var mixWithOthers = UserDefaults.standard.bool(forKey: "settings.mixAudio") {
        didSet {
            UserDefaults.standard.set(mixWithOthers, forKey: "settings.mixAudio")
            configureSession()
        }
    }

    /// Play even with the iPhone in silent mode, like a video does. Off:
    /// the game follows the silent switch, like most games.
    var ignoresSilentMode = UserDefaults.standard.bool(forKey: "settings.soundInSilentMode") {
        didSet {
            UserDefaults.standard.set(ignoresSilentMode, forKey: "settings.soundInSilentMode")
            configureSession()
        }
    }

    /// The iPhone is in silent mode, as last checked.
    private(set) var deviceSilent = false

    /// Turned on in the game's menu during silent mode: sounds over it
    /// until silent mode ends or the app closes.
    private(set) var overSilence = false

    /// What the player hears now, which is what the menu shows.
    var audible: Bool { soundOn && (!deviceSilent || ignoresSilentMode || overSilence) }

    /// The menu's Sound tile: off is always silent; on is always heard,
    /// in silent mode too.
    func toggleAudible() {
        if audible {
            overSilence = false
            soundOn = false
        } else {
            overSilence = deviceSilent
            soundOn = true
        }
    }

    func checkSilentMode() async {
        silentModeChanged(to: await SilentMode.isOn())
    }

    func silentModeChanged(to silent: Bool) {
        if deviceSilent != silent { deviceSilent = silent }
        if !silent, overSilence {
            overSilence = false
            configureSession()
        }
    }

    /// Whether other apps' audio plays on: asked for, or the game is
    /// silent anyway.
    var mixes: Bool { mixWithOthers || !soundOn }

    private init() {}

    /// Before the engine starts: the audio session for the game.
    /// Ambient mixes with other apps, solo ambient stops their audio, and
    /// both follow the silent switch; playback sounds regardless of it.
    func configureSession() {
        let session = AVAudioSession.sharedInstance()
        if (ignoresSilentMode || overSilence) && soundOn {
            try? session.setCategory(.playback, mode: .default, options: mixes ? [.mixWithOthers] : [])
        } else if mixes {
            try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        } else {
            try? session.setCategory(.soloAmbient, mode: .default)
        }
        try? session.setActive(true)
    }

    /// Mutes or unmutes every sound of the running game. Harmless before
    /// the engine's audio exists (OpenAL ignores it without a context).
    func apply() {
        alListenerf(Self.alGain, soundOn ? 1 : 0)
        configureSession()
        #if DEBUG
        var gain: Float = -1
        alGetListenerf(Self.alGain, &gain)
        print("[ember-audio] game sound \(soundOn ? "on" : "off"), listener gain \(gain), mixes \(mixes), category \(AVAudioSession.sharedInstance().category.rawValue)")
        #endif
    }
}
