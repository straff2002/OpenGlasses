import Foundation

/// The life of one GPT-Live session as a reducer with no I/O (Plan OQ). `GPTLiveSessionService`
/// carries out the effects. One value is one session: a replacement starts from a new one.
enum GPTLiveSessionMachine {
    struct Config: Equatable, Sendable {
        /// Offer a send-only video section. The camera itself is attached later, or never.
        var offersVideo: Bool
    }

    enum Timer: String, CaseIterable, Sendable {
        case iceGathering, sessionStarted, sessionClosed

        var seconds: TimeInterval {
            switch self {
            case .iceGathering: return 10
            case .sessionStarted: return 20
            case .sessionClosed: return 15
            }
        }
    }

    enum EndReason: Equatable, Sendable {
        /// Closed by the app, or from the far end without a fault.
        case ended
        case lost
        case expired
        /// OpenAI ended the conversation over its content.
        case content
        case startFailed(GPTLiveStartFailure)
        case offerFailed
        case timedOut(Timer)

        /// A running session that a new one can carry on from.
        var isRecoverable: Bool { self == .lost || self == .expired }
    }

    enum Phase: Equatable, Sendable {
        case idle, gatheringOffer, creating, connecting
        case ready(standby: Bool)
        case closing
        case closed(EndReason)
    }

    struct State {
        fileprivate(set) var phase: Phase = .idle
        /// Nil until the answer is in, or when no video was offered.
        fileprivate(set) var videoAccepted: Bool?
        /// The last word on cost arrived with `session.closed`.
        fileprivate(set) var finalUsageConfirmed = false
        fileprivate var offersVideo = false
        /// Commands given before `session.started`, which OpenAI would refuse.
        fileprivate var queued: [GPTLiveCommand] = []
    }

    enum Input {
        case start(Config)
        case offerReady(sdp: String)
        case offerFailed
        case created(sessionID: String, answerSDP: String)
        case createFailed(GPTLiveStartFailure)
        case channelOpened
        case event(GPTLiveEvent)
        case command(GPTLiveCommand)
        case mediaDisconnected
        case timeout(Timer)
        case stop
    }

    enum Report: Equatable, Sendable {
        case ready, standby, awake, videoUnavailable, lost
        case ended(EndReason)
    }

    enum Effect {
        case makeOffer(includeVideo: Bool)
        case postOffer(sdp: String)
        case applyAnswer(sdp: String)
        case send(GPTLiveCommand)
        case armTimeout(Timer, seconds: TimeInterval)
        case cancelTimeout(Timer)
        case report(Report)
        case releaseTransport
    }

    static func reduce(_ state: State, _ input: Input) -> (State, [Effect]) {
        var next = state
        let effects = apply(input, to: &next)
        return (next, effects)
    }

    private static func apply(_ input: Input, to state: inout State) -> [Effect] {
        if case .closed = state.phase { return [] }
        switch input {
        case .start(let config): return start(config, &state)
        case .offerReady(let sdp): return offerReady(sdp, &state)
        case .offerFailed:
            guard state.phase == .gatheringOffer else { return [] }
            return end(.offerFailed, &state)
        case .created(_, let answer): return created(answer, &state)
        case .createFailed(let failure):
            guard state.phase == .creating else { return [] }
            return end(.startFailed(failure), &state)
        case .channelOpened:
            // An open channel is not a running session: `session.started` is.
            return []
        case .event(let event): return handle(event, &state)
        case .command(let command): return give(command, &state)
        case .mediaDisconnected:
            switch state.phase {
            case .closing: return end(.ended, &state)
            case .connecting, .ready: return end(.lost, &state)
            default: return []
            }
        case .timeout(let timer): return timedOut(timer, &state)
        case .stop: return stop(&state)
        }
    }

    private static func start(_ config: Config, _ state: inout State) -> [Effect] {
        guard state.phase == .idle else { return [] }
        state.phase = .gatheringOffer
        state.offersVideo = config.offersVideo
        return [arm(.iceGathering), .makeOffer(includeVideo: config.offersVideo)]
    }

    private static func offerReady(_ sdp: String, _ state: inout State) -> [Effect] {
        guard state.phase == .gatheringOffer else { return [] }
        let missing = GPTLiveSDP.missing(fromOffer: sdp)
        // Without audio or the event channel there is no session to have.
        guard !missing.contains(.audio), !missing.contains(.dataChannel) else { return end(.offerFailed, &state) }
        var effects: [Effect] = [.cancelTimeout(.iceGathering)]
        if state.offersVideo, missing.contains(.h264Video) {
            state.offersVideo = false
            state.videoAccepted = false
            effects.append(.report(.videoUnavailable))
        }
        state.phase = .creating
        effects.append(.postOffer(sdp: sdp))
        return effects
    }

    private static func created(_ answer: String, _ state: inout State) -> [Effect] {
        guard state.phase == .creating else { return [] }
        state.phase = .connecting
        var effects: [Effect] = [arm(.sessionStarted), .applyAnswer(sdp: answer)]
        if state.offersVideo {
            let accepted = GPTLiveSDP.videoAccepted(inAnswer: answer)
            state.videoAccepted = accepted
            if !accepted { effects.append(.report(.videoUnavailable)) }
        }
        return effects
    }

    private static func handle(_ event: GPTLiveEvent, _ state: inout State) -> [Effect] {
        switch (event, state.phase) {
        case (.started, .connecting):
            state.phase = .ready(standby: false)
            let queued = state.queued
            state.queued = []
            return [.cancelTimeout(.sessionStarted)] + queued.map { .send($0) } + [.report(.ready)]
        case (.error(let code, _, _, _), .connecting):
            // Nothing has been sent yet, so an error here is about the session itself.
            return end(.startFailed(GPTLiveStartFailure(code: code)), &state)
        case (.paused, .ready(standby: false)):
            state.phase = .ready(standby: true)
            return [.report(.standby)]
        case (.resumed, .ready(standby: true)):
            state.phase = .ready(standby: false)
            return [.report(.awake)]
        case (.closed(let reason, let usage), .connecting), (.closed(let reason, let usage), .ready):
            state.finalUsageConfirmed = usage != nil
            return end(endReason(for: reason), &state)
        case (.closed(_, let usage), .closing):
            state.finalUsageConfirmed = usage != nil
            return end(.ended, &state)
        default:
            return []
        }
    }

    private static func endReason(for reason: GPTLiveEvent.CloseReason) -> EndReason {
        switch reason {
        case .connectionLost: return .lost
        case .expired: return .expired
        case .content: return .content
        case .closeRequested, .remoteHangup, .unknown: return .ended
        }
    }

    private static func give(_ command: GPTLiveCommand, _ state: inout State) -> [Effect] {
        switch state.phase {
        case .ready: return [.send(command)]
        case .idle, .gatheringOffer, .creating, .connecting:
            state.queued.append(command)
            return []
        case .closing, .closed: return []
        }
    }

    private static func timedOut(_ timer: Timer, _ state: inout State) -> [Effect] {
        switch (timer, state.phase) {
        case (.iceGathering, .gatheringOffer), (.sessionStarted, .connecting):
            return end(.timedOut(timer), &state)
        case (.sessionClosed, .closing):
            return end(.ended, &state)
        default: return []
        }
    }

    private static func stop(_ state: inout State) -> [Effect] {
        switch state.phase {
        case .ready:
            state.phase = .closing
            return [arm(.sessionClosed), .send(.close)]
        case .closing, .closed: return []
        case .idle, .gatheringOffer, .creating, .connecting:
            // No command may be sent before `session.started`, so there is nothing to wait for.
            return end(.ended, &state)
        }
    }

    private static func end(_ reason: EndReason, _ state: inout State) -> [Effect] {
        state.phase = .closed(reason)
        state.queued = []
        let report: Report = reason == .lost ? .lost : .ended(reason)
        return Timer.allCases.map { .cancelTimeout($0) } + [.releaseTransport, .report(report)]
    }

    private static func arm(_ timer: Timer) -> Effect { .armTimeout(timer, seconds: timer.seconds) }
}
