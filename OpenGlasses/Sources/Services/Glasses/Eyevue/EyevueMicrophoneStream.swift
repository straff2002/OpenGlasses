import Foundation

/// The glasses' own microphone over the app's link (`docs/eyevue-protocol.md` §6). Pure, time passed in.
///
/// On until told to stop: the glasses never say when somebody has finished talking. Used by Glasses check,
/// which counts what arrives. Talking to the assistant uses the iPhone's Bluetooth audio instead.
struct EyevueMicrophoneStream {

    static let startTimeout: TimeInterval = 3
    /// Packets come every 20 ms, and the longest gap measured was 59 ms.
    static let stallGap: TimeInterval = 1.5

    enum Effect: Equatable {
        case send(EyevueCommand)
        case audio(Data)
        case failedToStart
        case stalled
    }

    private enum State: Equatable {
        case off
        case starting(since: TimeInterval)
        case streaming(lastAt: TimeInterval)
        case stalled
    }

    private var state: State = .off
    /// A photo asked for before this waits for it.
    private(set) var photoBlockedUntil: TimeInterval?

    var isOpen: Bool { state != .off }

    mutating func start(at now: TimeInterval) -> [Effect] {
        guard !isOpen else { return [] }
        state = .starting(since: now)
        return [.send(.microphoneOn)]
    }

    mutating func stop(at now: TimeInterval) -> [Effect] {
        guard isOpen else { return [] }
        state = .off
        photoBlockedUntil = now + EyevueCaptureMachine.microphoneSettle
        return [.send(.microphoneOff)]
    }

    mutating func receive(_ packet: Data, at now: TimeInterval) -> [Effect] {
        guard isOpen else { return [] }
        state = .streaming(lastAt: now)
        return [.audio(packet)]
    }

    mutating func tick(at now: TimeInterval) -> [Effect] {
        switch state {
        case .starting(let since) where now - since >= Self.startTimeout:
            return [.failedToStart] + stop(at: now)
        case .streaming(let lastAt) where now - lastAt >= Self.stallGap:
            state = .stalled
            return [.stalled]
        default:
            return []
        }
    }

    mutating func disconnected() {
        state = .off
        photoBlockedUntil = nil
    }
}
