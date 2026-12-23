import AVFoundation

/// Records a sound for a moment of a conversation (Plan OO P2).
///
/// It opens no engine of its own. `CaptureAudioRouter` hands it the listener's microphone while the
/// app is listening and brings one up when it isn't, as it does for every other recording, so the
/// wake phrase keeps working either side of it. What is recorded stays in memory until the wearer
/// chooses the part to keep, and only that part is ever saved.
@MainActor
final class SoundRecorder: ObservableObject {

    enum Phase: Equatable {
        case idle, starting, recording
        case refused(Refusal)
    }

    enum Refusal: Equatable {
        case microphoneOff, muted, busy, nothingHeard

        var message: String {
            switch self {
            case .microphoneOff: return String(localized: "Avenkin can't use the microphone. Allow it in iOS Settings.")
            case .muted: return String(localized: "Your microphone is muted. Unmute it to record.")
            case .busy: return String(localized: "Finish your conversation, then record.")
            case .nothingHeard: return String(localized: "Nothing was recorded. Try again.")
            }
        }
    }

    /// Longer than any moment, so there is something to choose from.
    static let longest: TimeInterval = 15
    /// How long the microphone gets to produce its first sound.
    static let patience: TimeInterval = 5

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var seconds: TimeInterval = 0
    /// What was recorded, once it has ended. Taken by the screen, which offers the part to keep.
    @Published var recorded: SoundDecoder.Decoded?

    private static let consumerId = "sound_recorder"
    private var source: (any BroadcastAudioProviding)?
    private var sink: SoundSink?
    private var watch: Task<Void, Never>?

    var isActive: Bool { phase == .starting || phase == .recording }

    /// Why a recording can't start. Pure.
    nonisolated static func refusal(permitted: Bool, muted: Bool, busy: Bool) -> Refusal? {
        if !permitted { return .microphoneOff }
        if muted { return .muted }
        return busy ? .busy : nil
    }

    func start(from source: any BroadcastAudioProviding, muted: Bool, busy: @escaping @MainActor () -> Bool) {
        guard !isActive else { return }
        recorded = nil
        seconds = 0
        phase = .starting
        watch = Task { [weak self] in
            let permitted = await AVAudioApplication.requestRecordPermission()
            guard let self, !Task.isCancelled, self.phase == .starting else { return }
            if let refusal = Self.refusal(permitted: permitted, muted: muted, busy: busy()) {
                self.phase = .refused(refusal)
                return
            }
            let sink = SoundSink(longest: Self.longest)
            self.sink = sink
            self.source = source
            source.addAudioBufferConsumer(id: Self.consumerId) { sink.take($0) }
            await self.follow(sink)
        }
    }

    /// The wearer pressed Stop, or the longest recording was reached.
    func finish() {
        guard isActive else { return }
        let sink = self.sink
        letGo()
        guard let sink else {
            phase = .idle
            return
        }
        phase = .idle
        Task { [weak self] in
            let decoded = await Task.detached { sink.sound() }.value
            guard let self, self.phase == .idle else { return }
            if let decoded { self.recorded = decoded } else { self.phase = .refused(.nothingHeard) }
        }
    }

    /// Stop and keep nothing: the screen went away, or a conversation began.
    func cancel() {
        letGo()
        if isActive { phase = .idle }
    }

    private func letGo() {
        watch?.cancel()
        watch = nil
        source?.removeAudioBufferConsumer(id: Self.consumerId)
        source = nil
        sink = nil
    }

    private func follow(_ sink: SoundSink) async {
        let began = Date()
        while !Task.isCancelled {
            seconds = sink.seconds
            if seconds > 0, phase == .starting { phase = .recording }
            if seconds >= Self.longest { return finish() }
            // The router only logs a microphone that wouldn't start, so silence is how it shows.
            if seconds == 0, Date().timeIntervalSince(began) > Self.patience {
                letGo()
                phase = .refused(.nothingHeard)
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

/// Collects a recording's buffers, which arrive on the audio system's thread.
final class SoundSink: @unchecked Sendable {
    private let lock = NSLock()
    private let longest: TimeInterval
    private var samples: [Float] = []
    private var rate: Double = 0

    init(longest: TimeInterval) { self.longest = longest }

    var seconds: TimeInterval { lock.withLock { rate > 0 ? Double(samples.count) / rate : 0 } }

    func take(_ buffer: AVAudioPCMBuffer) {
        let incoming = SoundDecoder.mono(buffer)
        guard !incoming.isEmpty else { return }
        lock.withLock {
            // The router holds one format for a whole recording; a different one can't be joined on.
            if rate == 0 { rate = buffer.format.sampleRate }
            guard rate == buffer.format.sampleRate else { return }
            samples += incoming.prefix(max(0, Int((longest * rate).rounded(.up)) - samples.count))
        }
    }

    /// The recording at the app's rate, or nil when it holds no sound.
    func sound() -> SoundDecoder.Decoded? {
        let (samples, rate) = lock.withLock { (self.samples, self.rate) }
        guard rate > 0, (samples.map(abs).max() ?? 0) >= 0.001,
              let resampled = try? SoundDecoder.resampled(samples, from: rate) else { return nil }
        return SoundDecoder.Decoded(samples: resampled, truncated: false)
    }
}
