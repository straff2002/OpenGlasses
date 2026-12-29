import Foundation

/// What a request to run a live conversation does, whatever asked for it (Plan OU).
///
/// Voice, the assistant's own tool, the glasses, Shortcuts and the screen all ask here, so the same
/// request in the same state has the same answer and the same words. Pure: it decides, and the
/// activation owner (`LiveSessionActivator`) does the starting and stopping.
enum LiveControl {

    enum Request: Equatable, Sendable {
        /// A live conversation in the live mode already chosen.
        case start
        /// One in the live mode with this id, whatever is running now.
        case startMode(String)
        /// The running conversation, in another live mode.
        case changeMode(String)
        case cameraOn, cameraOff, cameraStatus
        case end
        /// End it and go back to the wake phrase and ordinary turns.
        case ordinaryVoice
    }

    enum Source: CaseIterable, Sendable {
        /// Words the app matched itself.
        case voice
        /// The wake phrase, with a live mode selected.
        case wakePhrase
        /// The assistant's tool.
        case assistant
        /// A temple tap, the capture button, a controller or a ring.
        case glasses
        /// Siri, the Action Button or a Shortcut.
        case shortcut
        /// A control on the phone's screen.
        case screen

        /// Whether the phone is known to be in the wearer's hand, unlocked and looked at.
        var isScreen: Bool { self == .screen }
    }

    enum Phase: CaseIterable, Sendable {
        case none, starting, running
    }

    enum Camera: Equatable, Sendable {
        /// Off because the wearer turned it off.
        case off
        case starting
        case on
        /// The conversation has no pictures, for the reason in words.
        case unavailable(String)
    }

    struct State: Equatable, Sendable {
        /// Whether a live mode is selected, as opposed to ordinary voice.
        var liveSelected = false
        var phase: Phase = .none
        var asleep = false
        /// The live mode chosen, and the one a running conversation is in.
        var liveModeID = "standard"
        /// Why no conversation can start on the selected live model, in words, or nil when one can.
        var engineRefusal: String?
        /// What a session on that model can do for a mode started by name.
        var session = LiveModeStart.Session(modelSees: true, cameraAvailable: true, drive: .none)
        var camera: Camera = .off
        /// Meta AI, or iOS for the phone's own camera, allows it.
        var cameraAllowed = true
    }

    enum Effect: Equatable, Sendable {
        case none
        /// Start, in the live mode with this id, or the one chosen when nil.
        case start(modeID: String?)
        /// Stop the running conversation and start it again in this live mode.
        case restart(modeID: String)
        case startCamera
        /// Ask for camera access, which opens another app, then start it.
        case askForCamera
        case stopCamera
        case end
        /// End what is running and select ordinary voice.
        case switchToOrdinaryVoice

        /// Whether carrying it out takes the wearer out of the app.
        var leavesTheApp: Bool { self == .askForCamera }
    }

    struct Answer: Equatable, Sendable {
        var effect: Effect
        /// What to say now, or nil when the effect makes its own sound or nothing changed.
        var line: String?
        var isRefusal = false

        static let nothing = Answer(effect: .none, line: nil)
        static func refuse(_ line: String) -> Answer { Answer(effect: .none, line: line, isRefusal: true) }
    }

    static func resolve(_ request: Request, state: State, source: Source) -> Answer {
        switch request {
        case .start:
            // The listener reports the wake phrase asleep only with "wake up" after it, and that
            // has already woken the assistant. Anything else heard asleep starts nothing.
            if source == .wakePhrase, state.asleep { return .nothing }
            guard state.phase == .none else { return .nothing }
            if let refusal = state.engineRefusal { return .refuse(refusal) }
            return Answer(effect: .start(modeID: nil), line: nil)

        case .startMode(let id), .changeMode(let id):
            if case .changeMode = request, state.phase == .none { return .refuse(Line.notRunning) }
            // The same request again, or the mode it is already in.
            if state.phase != .none, state.liveModeID == id { return .nothing }
            if let refusal = state.engineRefusal { return .refuse(refusal) }
            switch LiveModeStart.decide(modeID: id, session: state.session) {
            case .refused(let refusal):
                return .refuse(refusal.spoken)
            case .start(let mode):
                return Answer(effect: state.phase == .none ? .start(modeID: id) : .restart(modeID: id),
                              line: LiveModeStart.announcement(for: mode))
            }

        case .cameraOn:
            guard state.phase != .none else { return .refuse(Line.notRunning) }
            switch state.camera {
            case .on: return Answer(effect: .none, line: Line.cameraAlreadyOn)
            case .starting: return Answer(effect: .none, line: Line.cameraStarting)
            case .off, .unavailable: break
            }
            guard state.session.modelSees else { return .refuse(Line.modelCantSee) }
            guard state.cameraAllowed else {
                // Asking opens Meta AI. On a phone in a pocket nobody would see it.
                return source.isScreen ? Answer(effect: .askForCamera, line: nil) : .refuse(Line.cameraNotAllowed)
            }
            guard state.session.cameraAvailable else { return .refuse(Line.noCamera) }
            return Answer(effect: .startCamera, line: Line.cameraStarting)

        case .cameraOff:
            guard state.phase != .none else { return .refuse(Line.notRunning) }
            switch state.camera {
            case .off: return Answer(effect: .none, line: Line.cameraOff)
            // Stopped even when it has no pictures: a stream may be trying to come back.
            case .on, .starting, .unavailable: return Answer(effect: .stopCamera, line: Line.cameraOff)
            }

        case .cameraStatus:
            guard state.phase != .none else { return Answer(effect: .none, line: Line.notRunning) }
            switch state.camera {
            case .on: return Answer(effect: .none, line: Line.cameraOn)
            case .starting: return Answer(effect: .none, line: Line.cameraStarting)
            case .off: return Answer(effect: .none, line: Line.cameraOff)
            case .unavailable(let reason): return Answer(effect: .none, line: reason)
            }

        case .end:
            // The ending has its own sound.
            return state.phase == .none ? .nothing : Answer(effect: .end, line: nil)

        case .ordinaryVoice:
            return state.liveSelected ? Answer(effect: .switchToOrdinaryVoice, line: nil) : .nothing
        }
    }

    enum Line {
        static var notRunning: String { String(localized: "There's no live conversation running.") }
        static var cameraOn: String { String(localized: "The camera is on.") }
        static var cameraAlreadyOn: String { String(localized: "The camera is already on.") }
        static var cameraStarting: String { String(localized: "The camera is starting.") }
        static var cameraOff: String { String(localized: "The camera is off.") }
        static var modelCantSee: String { String(localized: "The live model in use can't see, so the camera stays off.") }
        static var noCamera: String { String(localized: "There's no camera to start. Connect your glasses first.") }
        static var cameraNotAllowed: String {
            String(localized: "Camera access isn't allowed yet. Allow it in Avenkin on your phone.")
        }
        static var noEngine: String {
            String(localized: "I can't start a live conversation. No live model is set up. Add one in Avenkin settings.")
        }
    }
}

/// Which live engine a start from ordinary voice uses. Pure.
enum LiveEngineChoice {
    /// The selected live mode when there is one, set up or not: starting another in its place would
    /// change the wearer's choice behind their back. In ordinary voice, the live model chosen in the
    /// model list, then the older Gemini and OpenAI entries; nil when none is set up.
    static func target(current: AppMode, isSetUp: (AppMode) -> Bool) -> AppMode? {
        if current.isRealtime { return current }
        return [AppMode.openaiCompatibleRealtime, .geminiLive, .openaiRealtime].first(where: isSetUp)
    }
}
