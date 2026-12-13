import Foundation

/// The glasses-microphone stream core (`docs/heycyan-protocol.md` §4.10). Pure, time injected.
///
/// - **Start**: mode 7 (`02 01 07`, speech recognition; the wire form is inferred from the mode
///   table, and another client uses it in practice), then a heartbeat **at once** — a late first
///   heartbeat let the stream stall — and every ``heartbeatInterval`` after.
/// - **Audio**: `0x59` frames, each a whole number of 40-byte Opus packets, passed on as received.
///   The glasses beep into the stream as it opens (~0.9 s); ``beepWindow`` is exposed for a
///   consumer's endpointing, nothing is dropped here.
/// - **Health**: no audio within ``startTimeout`` is a failed start; a gap of ``stallGap`` once
///   audio has flowed is a stall (seen after a photo transfer).
/// - **Stop**: mode 11 (`02 01 0b`). A photo must then wait ``HeyCyanCaptureMachine/micStopSettle``
///   (the session passes ``photoBlockedUntil`` to the capture machine): a photo requested as voice
///   mode ends is lost.
///
/// Mode 7 is sent once, not retried: whether the glasses refused it cannot be read from the reply
/// (`CaptureControlReply`), and a blind resend risks a second beep. A failed start is reported
/// instead. Not wired into the voice loop: the backend hands frames to whoever asked.
struct HeyCyanMicrophoneStream {

    static let heartbeatInterval: TimeInterval = 3
    static let startTimeout: TimeInterval = 3
    static let stallGap: TimeInterval = 1.5
    static let beepWindow: TimeInterval = 1.0
    /// The mode number the heartbeat carries while the microphone streams (SDK bytes; the reading
    /// of the byte as "the current mode" is inferred).
    static let heartbeatMode: UInt8 = HeyCyanMode.speechRecognition.rawValue

    enum State: Equatable {
        case stopped
        case starting(since: TimeInterval)
        case streaming(since: TimeInterval, lastAudioAt: TimeInterval)
        case stalled(since: TimeInterval)
        case failedToStart
    }

    enum Effect: Equatable {
        case send(CaptureCommand)
        case audio([Data])
        case failedToStart
        case stalled
        case resumed
    }

    var heartbeatForm: CaptureCommand.ReadForm = .sdk

    private(set) var state: State = .stopped
    private(set) var nextHeartbeatAt: TimeInterval?
    private(set) var photoBlockedUntil: TimeInterval?
    private(set) var packetsReceived = 0
    private(set) var unevenFrames = 0

    init() {}

    /// Open, or opening: the camera is refused for the whole time.
    var isOpen: Bool {
        switch state {
        case .starting, .streaming, .stalled: return true
        case .stopped, .failedToStart: return false
        }
    }

    mutating func start(at now: TimeInterval) -> [Effect] {
        guard !isOpen else { return [] }
        state = .starting(since: now)
        nextHeartbeatAt = now + Self.heartbeatInterval
        packetsReceived = 0
        return [.send(.control(.setMode(.speechRecognition))), .send(heartbeat)]
    }

    mutating func stop(at now: TimeInterval) -> [Effect] {
        guard isOpen else { return [] }
        state = .stopped
        nextHeartbeatAt = nil
        photoBlockedUntil = now + HeyCyanCaptureMachine.micStopSettle
        return [.send(.control(.setMode(.speechRecognitionStop)))]
    }

    /// The link dropped: nothing to send, nothing to wait for.
    mutating func disconnected() {
        state = .stopped
        nextHeartbeatAt = nil
        photoBlockedUntil = nil
    }

    mutating func receive(_ frame: HeyCyanOpusFrame, at now: TimeInterval) -> [Effect] {
        if frame.leftoverBytes != 0 { unevenFrames += 1 }
        guard isOpen, !frame.packets.isEmpty else { return [] }
        packetsReceived += frame.packets.count
        var effects: [Effect] = []
        switch state {
        case .starting(let since):
            state = .streaming(since: since, lastAudioAt: now)
        case .streaming(let since, _):
            state = .streaming(since: since, lastAudioAt: now)
        case .stalled(let since):
            state = .streaming(since: since, lastAudioAt: now)
            effects.append(.resumed)
        default:
            break
        }
        effects.append(.audio(frame.packets))
        return effects
    }

    mutating func tick(at now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        switch state {
        case .starting(let since) where now - since >= Self.startTimeout:
            state = .failedToStart
            nextHeartbeatAt = nil
            photoBlockedUntil = now + HeyCyanCaptureMachine.micStopSettle
            // Leave the mode we asked for, so the glasses are not left listening.
            return [.failedToStart, .send(.control(.setMode(.speechRecognitionStop)))]
        case .streaming(let since, let lastAudioAt) where now - lastAudioAt >= Self.stallGap:
            state = .stalled(since: since)
            effects.append(.stalled)
        default:
            break
        }
        if let due = nextHeartbeatAt, now >= due, isOpen {
            nextHeartbeatAt = now + Self.heartbeatInterval
            effects.append(.send(heartbeat))
        }
        return effects
    }

    /// Whether `now` is still inside the opening beep.
    func isInBeepWindow(at now: TimeInterval) -> Bool {
        switch state {
        case .starting(let since), .streaming(let since, _), .stalled(let since):
            return now - since < Self.beepWindow
        default:
            return false
        }
    }

    private var heartbeat: CaptureCommand { .heartbeat(mode: Self.heartbeatMode, form: heartbeatForm) }
}
