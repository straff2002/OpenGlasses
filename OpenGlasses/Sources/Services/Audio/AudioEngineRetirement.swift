import AVFoundation

/// Lets go of an `AVAudioEngine` safely: stop it, keep it alive for a moment, then release it on
/// the main thread.
///
/// When the route changes, AVFAudio posts the engine's configuration-change notification from a
/// queue of its own, and that work doesn't keep the engine alive while it waits to run. An engine
/// whose last reference goes in the meantime is released again after it has been freed. The app
/// replaces engines exactly when the route changes, so the two meet: build 858 crashed there in
/// the wake word's hand-off to the conversation mic (`objc_release` on a dispatch worker, no app
/// frames on the thread), and a build 556 crash has the same shape.
///
/// Every engine the app owns goes through here when it is replaced, dropped or never used.
enum AudioEngineRetirement {
    /// How long a dropped engine is kept. AVFAudio queues its work at once, so this only has to
    /// outlast a busy moment.
    static let hold: TimeInterval = 2

    /// Safe from any thread. The engine's owner removes its own tap.
    static func retire(_ engine: AVAudioEngine?) {
        guard let engine else { return }
        if engine.isRunning { engine.stop() }
        keepAlive(engine, for: hold)
    }

    /// Hold `object` for `delay` seconds, then drop the reference on the main thread.
    static func keepAlive(_ object: AnyObject, for delay: TimeInterval) {
        let kept = Kept(object)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { kept.object = nil }
    }

    /// Touched by one thread at a time: the caller that fills it, then the main thread.
    private final class Kept: @unchecked Sendable {
        var object: AnyObject?
        init(_ object: AnyObject) { self.object = object }
    }
}
