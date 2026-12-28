#if DEBUG
import AppKit

/// Development aid: drives a game instance from the ember-play link's
/// `script` (the library passes EMBER_SCRIPT through it). Steps of
/// "seconds:action", as EMBER_KEYS on iPhone:
///   enter, esc, up, down, left, right, shift  a key tap
///   save:<slot>, load:<slot>                   a save state
///   cover, shot                                cover or screenshot
///   restart                                    the game from its title
///   window:<name>                              the window as <name>.png
///   quit                                       ends the game
@MainActor
enum DevelopmentScript {
    static func run(_ script: String?) {
        guard let script, !script.isEmpty else { return }
        Task { @MainActor in
            for step in script.split(separator: ",") {
                let parts = step.split(separator: ":", maxSplits: 2).map(String.init)
                guard parts.count >= 2, let seconds = Double(parts[0]) else { continue }
                try? await Task.sleep(for: .seconds(seconds))
                perform(parts[1], argument: parts.count > 2 ? parts[2] : nil)
            }
        }
    }

    /// Writes this app's own window to
    /// tmp/<name>.png in its container, for scripts/mac-screenshots.sh.
    /// An app may picture its own windows without the screen recording
    /// permission, but only through a call the SDK no longer declares.
    static func captureWindow(_ name: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let window = NSApp.windows.filter({ $0.isVisible && $0.level == .normal })
                .max(by: { $0.frame.width < $1.frame.width }) else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // Only this window (8), at full resolution, without its shadow (1 | 8).
        guard let image = capture(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".png")
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        print("[ember-script] window \(url.path)")
    }

    private static func perform(_ action: String, argument: String?) {
        let keys: [String: GameKey] = ["enter": .confirm, "esc": .back, "up": .up, "down": .down,
                                       "left": .left, "right": .right, "shift": .start]
        if let key = keys[action] {
            KeyTapper.tap(key)
            print("[ember-script] \(action)")
            return
        }
        switch action {
        case "save", "load":
            Task {
                let outcome = await EngineSession.shared.requestState(action, slot: argument ?? "dev")
                print("[ember-script] \(action) \(argument ?? "dev"): \(outcome)")
            }
        case "cover":
            EngineSession.shared.saveCover()
        case "shot":
            EngineSession.shared.saveScreenshot { print("[ember-script] shot \($0?.path ?? "failed")") }
        case "window":
            captureWindow(argument ?? "window")
        case "restart":
            EngineSession.shared.restart()
            print("[ember-script] restart")
        case "quit":
            EngineSession.shared.quit()
        default:
            break
        }
    }
}
#endif
