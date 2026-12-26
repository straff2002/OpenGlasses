import Foundation

/// Which live modes the live model in use is offered (Plan OR §7).
///
/// Every list of live modes and the stored choice ask here, so a watch mode appears only where
/// the model can keep its promise, and a choice made on one model is not carried to another that
/// can't run it.
enum LiveModeOffer {

    /// What the chosen live model can do for a watch mode.
    struct Engine: Equatable {
        /// It takes pictures.
        var sees: Bool
        var drive: WatchDrive

        /// No live model, or one that can't see. No watch mode is offered.
        static let none = Engine(sees: false, drive: .none)

        init(sees: Bool, drive: WatchDrive) {
            self.sees = sees
            self.drive = drive
        }

        /// - Parameters:
        ///   - speaksByItself: the model says lines nobody asked for when its prompt tells it to.
        ///   - canAskSilently: a session can put a question to it without the wearer hearing the
        ///     answer `NOTHING`.
        init(capabilities: RealtimeCapabilities?, speaksByItself: Bool, canAskSilently: Bool) {
            guard let capabilities else {
                self = .none
                return
            }
            self.init(sees: capabilities.vision,
                      drive: WatchDrive.session(capabilities: capabilities, canAskSilently: canAskSilently,
                                                speaksByItself: speaksByItself))
        }
    }

    /// Whether a session on this protocol can put a question to the model without the wearer
    /// hearing the answer `NOTHING`. Only OpenAI's current Realtime protocol can, and only where
    /// that route is switched on. Without it Observation, Audio Description and Find Something
    /// are offered only on a model that speaks by itself.
    static func asksSilently(_ profile: RealtimeProtocolProfile, switches: WatchEngineRoute.Switches) -> Bool {
        profile == .openAIRealtimeV1 && switches.isOn(.openAIRealtimeAsk)
    }

    /// Whether a Gemini Live model says lines nobody asked for: one that takes proactive video,
    /// where that route is switched on. `chosenAtStart` is the app's own entry, whose model is
    /// picked from the account's list as the session starts and so is not known here.
    static func geminiSpeaksByItself(model: String, chosenAtStart: Bool,
                                     switches: WatchEngineRoute.Switches) -> Bool {
        switches.isOn(.geminiProactiveVideo) && !chosenAtStart && GeminiLiveProactivity.takesVideo(model)
    }

    /// A live mode that is not a watch mode is offered on every engine.
    static func offers(_ modeID: String, engine: Engine) -> Bool {
        WatchDrive.offered(liveModeID: modeID, drive: engine.drive, seesFrames: engine.sees)
    }

    /// Every live mode the engine is offered: the shipped ones, then the watch modes it can run.
    static func modes(engine: Engine) -> [LiveAIMode] {
        LiveAIMode.builtIn + LiveAIMode.watchModes.filter { offers($0.id, engine: engine) }
    }

    /// The mode a stored id stands for. One the engine is not offered, or that this build does not
    /// have, is the first one, Standard.
    static func mode(storedID: String, engine: Engine) -> LiveAIMode {
        modes(engine: engine).first { $0.id == storedID } ?? LiveAIMode.builtIn[0]
    }
}

extension LiveModeStart.Session {
    /// The session a mode would start in, from what its live model can do.
    init(engine: LiveModeOffer.Engine, cameraAvailable: Bool) {
        self.init(modelSees: engine.sees, cameraAvailable: cameraAvailable, drive: engine.drive)
    }
}
