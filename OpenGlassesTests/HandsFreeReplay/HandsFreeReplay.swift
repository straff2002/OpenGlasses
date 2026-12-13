import UIKit
@testable import OpenGlasses

/// Plan NT P0 — one hands-free job, replayed on an injected clock.
///
/// A technician reads label A, switches camera session, asks about label B while label A's late
/// photo is still on its way, then says "Next step" (and the recogniser delivers that final twice).
/// Every decision is taken by a shipped type; this file only schedules the inputs and writes down
/// what happened, in order:
///
/// * **Camera freshness** — the real `CameraService` over `MockCameraBackend`, with its
///   `monotonicClock` on the replay clock: `filteredStill(for:source:)` (which gates on
///   `CameraReadiness.hasFreshVisualEvidence`), `isCurrent(_:)` and `readinessNow`.
/// * **Photo attribution** — a `PhotoCaptureLedger` value, fed the same calls the Meta backend
///   makes (`mustHold`, `issue`, `timedOut`, `photoArrived`). The backend's continuation and timer
///   wiring around it needs the DAT SDK and is not exercised; the script's timers stand in.
/// * **Turn timing** — `TurnRecorder` over a `TurnLedger` the test owns, so the reported
///   speech-end → first audio is `TurnTimeline.perceivedLatency` as the app would record it. The
///   acknowledgement plays outside the reply's hand-off window, which is the recorder's own rule.
/// * **Procedure** — `ProcedureVoiceLoop` over a real `ProcedureRunner` (`ProcedureRunnerHost`).
///   The recogniser's final arrives through `StoppedTurnTranscript`, and the utterance is delivered
///   when that transcript settles. That "deliver on settle" step mirrors `TranscriptionService`'s
///   stopped-turn bookkeeping, which needs `SFSpeechRecognizer` and is not run here.
///
/// The provider is scripted: the reply is a fixed line per label, chosen by the evidence the turn
/// accepted. The assistant's field-turn entry point in `AppState` (smart camera, the tool loop) is
/// not driven; it is a live singleton graph with the network behind it.
///
/// Everything is invented. Labels are stand-in images told apart by size (A 8×8, B 16×16).
@MainActor
final class HandsFreeReplay {

    // MARK: - Fixtures

    enum Label: String { case a = "A", b = "B" }

    /// How the follow-up about label B ends.
    enum Ending: Equatable {
        /// The current session's photo arrives.
        case photoArrives
        /// Nothing current arrives before the capture's own timer.
        case cameraTimesOut
    }

    /// A deliberately wrong harness, for the known-bad twins: each one must make `findings` non-empty.
    enum Fault: Equatable {
        case none
        /// Answers the follow-up from the still turn 1 kept, without asking the camera.
        case reusesHeldStill
        /// Hands a photo the ledger drained as late to the capture that is waiting.
        case takesLatePhoto
        /// Delivers every recogniser final, not only the one that settles the turn. The voice loop
        /// holds the procedure to one move all the same; the wearer's words are still heard twice.
        case deliversEveryFinal
        /// Opens the reply's speech window before the acknowledgement plays.
        case acknowledgementCountsAsAnswer
    }

    /// What the wearer heard happen, in order.
    enum Event: Equatable {
        case heard(String)
        case answerHeld
        case acknowledged
        case lateCallbackDiscarded(Label)
        case evidenceAccepted(Label)
        case answered(Label)
        case askedForFreshView
        case procedureAdvanced(to: String)
    }

    /// What the scenario's checks found wrong. Empty for a correct run.
    enum Finding: Equatable {
        case eventOrder
        case answerNotHeld
        case acceptedStaleEvidence
        case labelBNotAnswered
        case freshViewNotRequested
        case lateCallbackNotDiscarded
        case procedureAdvanced(times: Int)
        case acknowledgementCountedAsAnswer
    }

    static let firstQuestion = "What's the rated voltage on this label?"
    static let followUp = "And the one beside it, what's the full-load current?"
    static let nextStep = "Next step"
    static let acknowledgement = "One moment."
    /// The scripted provider: one reply per label the turn's evidence came from.
    static let replies: [Label: String] = [
        .a: "This label reads 230 volts, single phase.",
        .b: "This label reads 4.2 amps full-load current.",
    ]

    /// The run's procedure: three plain steps, no answers, so "next" only moves.
    static let procedure = Procedure(id: "nt-p0-label-check", title: "Label check", version: "1", steps: [
        .init(id: "read-label", title: "Read the rating label",
              instruction: "Read the rating label on the outdoor unit.", defaultNext: "check-current"),
        .init(id: "check-current", title: "Compare the current",
              instruction: "Compare the measured current with the label.", defaultNext: "finish"),
        .init(id: "finish", title: "Close up", instruction: "Close the service panel.", terminal: true),
    ])

    /// Audio output: a line reaches the wearer this long after it was handed to speech.
    static let acknowledgementAudioDelay: TimeInterval = 0.2
    static let replyAudioDelay: TimeInterval = 0.4

    /// The script. Turn 1's photo (asked for at 1.3) is the late callback from A at 12.5.
    static func script(_ ending: Ending) -> [(at: TimeInterval, cue: Cue)] {
        var cues: [(at: TimeInterval, cue: Cue)] = [
            (0.0, .cameraStarted),
            (0.5, .frame(.a)),
            (1.0, .speechEnded(firstQuestion)),
            (1.3, .committed),
            (9.0, .frame(.a)),                 // the stream is still showing label A
            // 9.3: turn 1's own photo timer fires; it answers from the fresh frame of A.
            (10.5, .cameraSessionSwitched),
            (11.0, .speechEnded(followUp)),
            (11.3, .committed),
            (12.5, .photo(.a)),                // turn 1's photo, 11.2 s after it was asked for
        ]
        switch ending {
        case .photoArrives:
            cues.append((13.6, .photo(.b)))
        case .cameraTimesOut:
            // 20.5: turn 2's photo timer fires with nothing current to read.
            cues.append((22.0, .photo(.b)))    // turn 2's photo, after its own timer
        }
        cues += [
            (24.0, .speechStopped(shown: "Next")),
            (24.4, .finalResult(nextStep)),
            (24.45, .finalResult(nextStep)),   // the same final, delivered twice
        ]
        return cues
    }

    /// The events a correct run produces, in order.
    static func expectedEvents(_ ending: Ending) -> [Event] {
        let common: [Event] = [
            .heard(firstQuestion), .answerHeld, .acknowledged, .evidenceAccepted(.a), .answered(.a),
            .heard(followUp), .answerHeld, .acknowledged, .lateCallbackDiscarded(.a),
        ]
        let outcome: [Event] = ending == .photoArrives
            ? [.evidenceAccepted(.b), .answered(.b)]
            : [.askedForFreshView, .lateCallbackDiscarded(.b)]
        return common + outcome + [.heard(nextStep), .procedureAdvanced(to: "check-current")]
    }

    enum Cue {
        case cameraStarted
        /// A freshly decoded picture of a label.
        case frame(Label)
        /// A question's recognition finished; the mic went quiet.
        case speechEnded(String)
        /// The turn reached the backend and asks for evidence.
        case committed
        /// Stop and start the camera: a new session identity, the old picture cleared.
        case cameraSessionSwitched
        /// A photo from the glasses. It carries no request id.
        case photo(Label)
        /// A dictation turn was stopped with this partial on screen.
        case speechStopped(shown: String)
        /// The recogniser's final result for the stopped turn.
        case finalResult(String)
    }

    // MARK: - Outcome

    /// One turn, as the harness saw it.
    struct TurnRecord {
        var readinessAtCommit: CameraReadiness?
        var acknowledgedAt: Date?
        var answeredAt: Date?
    }

    /// Speech end to first audible answer, from the turn's `TurnTimeline`, beside the
    /// acknowledgement's own time so the two are never pooled.
    struct Latency: Equatable {
        let speechToFirstAnswer: TimeInterval?
        let speechToAcknowledgement: TimeInterval?
    }

    struct Outcome {
        let ending: Ending
        let events: [Event]
        let spoken: [String]
        let turns: [TurnTimeline]
        let records: [TurnRecord]
        /// Whether turn 1's readiness snapshot still described the camera after the switch.
        let turnOneSnapshotStillCurrent: Bool?
        let finalStepId: String?

        @MainActor var latencies: [Latency] {
            zip(turns, records).map { timeline, record in
                Latency(speechToFirstAnswer: timeline.perceivedLatency,
                        speechToAcknowledgement: record.acknowledgedAt.flatMap { ack in
                            timeline.speechEndAt.map { ack.timeIntervalSince($0) }
                        })
            }
        }

        /// The scenario's checks. A correct run finds nothing; each known-bad twin finds its fault.
        @MainActor var findings: [Finding] {
            var found: [Finding] = []
            if events != HandsFreeReplay.expectedEvents(ending) { found.append(.eventOrder) }

            let followUpAt = events.firstIndex(of: .heard(HandsFreeReplay.followUp)) ?? events.endIndex
            let afterFollowUp = Array(events[followUpAt...].dropFirst())
            if afterFollowUp.first != .answerHeld { found.append(.answerNotHeld) }
            if afterFollowUp.contains(.evidenceAccepted(.a)) || afterFollowUp.contains(.answered(.a)) {
                found.append(.acceptedStaleEvidence)
            }
            switch ending {
            case .photoArrives:
                if !afterFollowUp.contains(.answered(.b)) { found.append(.labelBNotAnswered) }
            case .cameraTimesOut:
                if !afterFollowUp.contains(.askedForFreshView) { found.append(.freshViewNotRequested) }
            }
            if !afterFollowUp.contains(.lateCallbackDiscarded(.a)) { found.append(.lateCallbackNotDiscarded) }

            let advances = events.filter { if case .procedureAdvanced = $0 { return true } else { return false } }.count
            if advances != 1 { found.append(.procedureAdvanced(times: advances)) }

            // The timeline's first audio must be the answer, never the acknowledgement before it.
            let ackCounted = zip(turns, records).contains { timeline, record in
                timeline.firstAudioAt != record.answeredAt
            }
            if ackCounted || turns.count != records.count { found.append(.acknowledgementCountedAsAnswer) }
            return found
        }
    }

    // MARK: - State

    private final class Clock {
        var seconds: TimeInterval = 0
        let epoch = Date(timeIntervalSince1970: 1_800_000_000)
        var date: Date { epoch.addingTimeInterval(seconds) }
    }

    /// The model-bound scope is filtered; the blur is not under test, so it passes pixels through.
    private final class PassThroughFilter: StillImageFiltering {
        func filteredOrUnavailable(_ image: UIImage, for scope: PrivacyFilterScope) -> UIImage? { image }
    }

    private enum Action {
        case cue(Cue)
        case photoTimer(PhotoCaptureLedger.Token)
        case acknowledgementAudible
        case replyAudible(Event, String)
    }

    private struct OpenTurn {
        var token: PhotoCaptureLedger.Token?
        var held = false
        var resolved = false
    }

    private let ending: Ending
    private let fault: Fault
    private let clock = Clock()
    private let backend: MockCameraBackend
    private let camera: CameraService
    private let filter: PassThroughFilter
    private var photos = PhotoCaptureLedger()
    private let turnLedger: TurnLedger
    private let procedureHost: ProcedureRunnerHost
    private let voiceLoop: ProcedureVoiceLoop

    private var agenda: [(at: TimeInterval, order: Int, action: Action)] = []
    private var nextOrder = 0
    private var events: [Event] = []
    private var spoken: [String] = []
    private var records: [TurnRecord] = []
    private var turn: OpenTurn?
    /// The still turn 1 answered from, with the readiness it was taken under — what a careless
    /// reader would keep and reuse.
    private var keptStill: (label: Label, readiness: CameraReadiness)?
    private var turnOneSnapshotStillCurrent: Bool?
    private var stoppedTranscript: StoppedTurnTranscript?

    init(ending: Ending, fault: Fault = .none, logger: SessionLogger) throws {
        self.ending = ending
        self.fault = fault
        backend = MockCameraBackend(capabilities: .meta)
        filter = PassThroughFilter()
        turnLedger = TurnLedger()
        camera = CameraService(backend: backend, phoneCamera: MockPhoneCamera())
        procedureHost = try ProcedureRunnerHost(Self.procedure, logger: logger)
        voiceLoop = ProcedureVoiceLoop(host: procedureHost, supportsOnDeviceRecognition: { true }, now: { [clock] in clock.date })
        backend.emitsStreamingEvents = true
        camera.monotonicClock = { [clock] in clock.seconds }
        camera.privacyFilter = filter
        TurnRecorder.reset(ledger: turnLedger, now: { [clock] in clock.date }, micRoutePorts: { [] })
    }

    // MARK: - Running

    func run() async -> Outcome {
        for (at, cue) in Self.script(ending) { schedule(.cue(cue), at: at) }
        while let next = agenda.indices.min(by: { (agenda[$0].at, agenda[$0].order) < (agenda[$1].at, agenda[$1].order) }) {
            let item = agenda.remove(at: next)
            clock.seconds = item.at
            await perform(item.action)
        }
        TurnRecorder.endTurn()
        return Outcome(ending: ending, events: events, spoken: spoken, turns: turnLedger.sealed,
                      records: records, turnOneSnapshotStillCurrent: turnOneSnapshotStillCurrent,
                      finalStepId: procedureHost.activeProcedureStep?.id)
    }

    private func schedule(_ action: Action, at: TimeInterval) {
        agenda.append((at: at, order: nextOrder, action: action))
        nextOrder += 1
    }

    private func perform(_ action: Action) async {
        switch action {
        case .cue(let cue):
            await perform(cue)
        case .photoTimer(let token):
            await photoTimerFired(token)
        case .acknowledgementAudible:
            // Outside the reply's hand-off window the recorder ignores this, which is the point.
            TurnRecorder.markPlaybackStart(at: clock.date)
            events.append(.acknowledged)
            spoken.append(Self.acknowledgement)
            if !records.isEmpty { records[records.count - 1].acknowledgedAt = clock.date }
        case .replyAudible(let event, let line):
            TurnRecorder.markPlaybackStart(at: clock.date)
            events.append(event)
            spoken.append(line)
            if !records.isEmpty { records[records.count - 1].answeredAt = clock.date }
            TurnRecorder.endTurn()
            turn = nil
        }
    }

    private func perform(_ cue: Cue) async {
        switch cue {
        case .cameraStarted:
            _ = try? await camera.startStreaming()
            backend.emitStreamUp()
        case .frame(let label):
            backend.emitFreshPicture(Self.image(label))
        case .speechEnded(let text):
            events.append(.heard(text))
            TurnRecorder.noteSpeechEnd(at: clock.date)
        case .committed:
            TurnRecorder.beginTurn()
            TurnRecorder.mark(.commit, at: clock.date)
            records.append(TurnRecord(readinessAtCommit: camera.readinessNow))
            turn = OpenTurn()
            await requestEvidence()
        case .cameraSessionSwitched:
            await camera.stopStreaming()
            _ = try? await camera.startStreaming()
            turnOneSnapshotStillCurrent = keptStill.map { camera.isCurrent($0.readiness) }
        case .photo(let label):
            await photoArrived(label)
        case .speechStopped(let shown):
            stoppedTranscript = StoppedTurnTranscript(shown: shown)
        case .finalResult(let text):
            guard var transcript = stoppedTranscript else { return }
            let wasSettled = transcript.isSettled
            transcript.noteResult(text, isFinal: true)
            stoppedTranscript = transcript
            if fault == .deliversEveryFinal || (!wasSettled && transcript.isSettled) {
                deliverToProcedure(transcript.text)
            }
        }
    }

    // MARK: - Evidence

    /// Ask for a photo, unless one is still owed; a held turn waits for the ledger to clear.
    private func requestEvidence() async {
        guard var current = turn, !current.resolved, current.token == nil else { return }
        if fault == .reusesHeldStill, let kept = keptStill {
            accept(kept.label)
            return
        }
        if !photos.mustHold(at: clock.date), let token = photos.issue(at: clock.date) {
            current.token = token
            turn = current
            schedule(.photoTimer(token), at: clock.seconds + PhotoCaptureLedger.captureTimeout)
        }
        hold()
    }

    private func hold() {
        guard var current = turn, !current.held else { return }
        current.held = true
        turn = current
        events.append(.answerHeld)
        if fault == .acknowledgementCountsAsAnswer { TurnRecorder.handOffToSpeech(at: clock.date) }
        schedule(.acknowledgementAudible, at: clock.seconds + Self.acknowledgementAudioDelay)
    }

    private func photoArrived(_ label: Label) async {
        switch photos.photoArrived(at: clock.date) {
        case .answers(let token) where turn?.token == token && turn?.resolved == false:
            accept(label)
        case .answers, .unexpected:
            events.append(.lateCallbackDiscarded(label))
        case .drainedLate:
            if fault == .takesLatePhoto, turn?.resolved == false {
                accept(label)
                return
            }
            events.append(.lateCallbackDiscarded(label))
            await requestEvidence()   // the slot is free: a held capture may ask now
        }
    }

    /// The capture's own timer. An earlier capture's timer touches nothing.
    private func photoTimerFired(_ token: PhotoCaptureLedger.Token) async {
        guard photos.timedOut(token), turn?.token == token, turn?.resolved == false else { return }
        let still = await camera.filteredStill(for: .directModelTurn, source: .cachedFrameOnly)
        if let image = still.image, let label = Self.label(of: image) {
            accept(label)
        } else {
            let reason = still.unavailableReason ?? .noStill
            resolve(with: .askedForFreshView, line: ReadingCaptureOutcome.spokenUnavailable(reason))
        }
    }

    private func accept(_ label: Label) {
        guard turn?.resolved == false else { return }
        events.append(.evidenceAccepted(label))
        if keptStill == nil { keptStill = (label, camera.readinessNow) }
        resolve(with: .answered(label), line: Self.replies[label] ?? "")
    }

    /// The scripted provider has answered: hand the reply to speech.
    private func resolve(with event: Event, line: String) {
        guard var current = turn, !current.resolved else { return }
        current.resolved = true
        turn = current
        TurnRecorder.mark(.firstToken, at: clock.date)
        TurnRecorder.mark(.generationDone, at: clock.date)
        TurnRecorder.handOffToSpeech(at: clock.date)
        schedule(.replyAudible(event, line), at: clock.seconds + Self.replyAudioDelay)
    }

    // MARK: - Procedure

    private func deliverToProcedure(_ text: String) {
        events.append(.heard(text))
        let before = procedureHost.activeProcedureStep?.id
        if let line = voiceLoop.handle(text, locale: Locale(identifier: "en_US")) { spoken.append(line) }
        let after = procedureHost.activeProcedureStep?.id
        if after != before { events.append(.procedureAdvanced(to: after ?? "finished")) }
    }

    // MARK: - Stand-in label images

    private static func image(_ label: Label) -> UIImage {
        let side: CGFloat = label == .a ? 8 : 16
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image {
            (label == .a ? UIColor.orange : UIColor.blue).setFill()
            $0.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private static func label(of image: UIImage) -> Label? {
        switch image.size.width {
        case 8: return .a
        case 16: return .b
        default: return nil
        }
    }
}
