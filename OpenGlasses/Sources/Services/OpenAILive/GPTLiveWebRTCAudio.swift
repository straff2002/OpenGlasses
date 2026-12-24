import AVFoundation
import Foundation
import WebRTC

/// WebRTC's audio under the app's own `AVAudioSession` (Plan OQ).
///
/// The app keeps the session: `AudioSessionCoordinator` holds the lease and the route. WebRTC is in
/// manual mode, so it captures and plays only between `start()` and `stop()`, and its configuration
/// copies the category, mode and options already applied, so starting it changes none of them.
///
/// These settings are global to WebRTC, so one connection holds them at a time. A session that is
/// still saying goodbye gives them up at once to the next one, or to an expert call.
@MainActor
final class GPTLiveWebRTCAudio {
    private static weak var holder: GPTLiveWebRTCAudio?

    /// Another connection needs WebRTC's audio, so this one has to close.
    var onEvicted: (() -> Void)?

    private var before: (useManualAudio: Bool, isAudioEnabled: Bool, configuration: RTCAudioSessionConfiguration)?
    private var isRunning = false
    private var observers: [NSObjectProtocol] = []

    static func evictHolder() { holder?.onEvicted?() }

    /// Call before the peer connection exists, or WebRTC takes the session for itself.
    func hold() {
        guard before == nil else { return }
        if Self.holder !== self { Self.evictHolder() }
        Self.holder = self
        let audio = RTCAudioSession.sharedInstance()
        before = (audio.useManualAudio, audio.isAudioEnabled, RTCAudioSessionConfiguration.webRTC())
        audio.useManualAudio = true
        audio.isAudioEnabled = false
    }

    func start() {
        guard before != nil else { return }
        copyAppConfiguration()
        let audio = RTCAudioSession.sharedInstance()
        if !isRunning {
            isRunning = true
            audio.audioSessionDidActivate(AVAudioSession.sharedInstance())
            observe()
        } else {
            audio.isAudioEnabled = false
        }
        audio.isAudioEnabled = true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        let audio = RTCAudioSession.sharedInstance()
        audio.isAudioEnabled = false
        audio.audioSessionDidDeactivate(AVAudioSession.sharedInstance())
    }

    /// Call after the peer connection has closed.
    func release() {
        stop()
        guard let before else { return }
        self.before = nil
        RTCAudioSessionConfiguration.setWebRTC(before.configuration)
        let audio = RTCAudioSession.sharedInstance()
        audio.isAudioEnabled = before.isAudioEnabled
        audio.useManualAudio = before.useManualAudio
        if Self.holder === self { Self.holder = nil }
    }

    private func copyAppConfiguration() {
        let session = AVAudioSession.sharedInstance()
        let configuration = RTCAudioSessionConfiguration()
        configuration.category = session.category.rawValue
        configuration.mode = session.mode.rawValue
        configuration.categoryOptions = session.categoryOptions
        RTCAudioSessionConfiguration.setWebRTC(configuration)
    }

    // MARK: - Interruptions and route changes

    private func observe() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                            queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(
                rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            guard let type else { return }
            let shouldResume = options.contains(.shouldResume)
            MainActor.assumeIsolated { self?.interrupted(type, shouldResume: shouldResume) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                            queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard let reason else { return }
            MainActor.assumeIsolated { self?.routeChanged(reason) }
        })
    }

    private func interrupted(_ type: AVAudioSession.InterruptionType, shouldResume: Bool) {
        switch AudioInterruptionPolicy.action(for: type, shouldResume: shouldResume, isCapturing: isRunning) {
        case .pause:
            RTCAudioSession.sharedInstance().isAudioEnabled = false
        case .resume, .resetGraph:
            // A call can hand the session to someone else before it ends.
            let owner = AudioSessionCoordinator.shared.currentOwner
            guard AudioInterruptionPolicy.mayResume(engineOwner: .openAILive, currentOwner: owner) else { return }
            Task { [weak self] in
                await AudioSessionCoordinator.shared.ensureActiveOffMain()
                guard let self, self.isRunning else { return }
                self.restart()
            }
        case .none: break
        }
    }

    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason) {
        guard AudioInterruptionPolicy.action(for: reason, isCapturing: isRunning) == .resetGraph else { return }
        restart()
    }

    private func restart() {
        let audio = RTCAudioSession.sharedInstance()
        audio.isAudioEnabled = false
        audio.isAudioEnabled = true
        PrivacyLog.realtimeSession(.openai, .audioModeSwitched, detail: PrivacyToken("gptLiveRestart"))
    }
}
