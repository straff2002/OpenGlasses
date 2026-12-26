import Foundation

/// Choosing the live mode (`LiveAIMode`) on screen: which ones are listed, and what choosing one
/// asks for. Pure, so both are tested without a view or a session.
enum LiveModeChoice {

    /// What choosing a live mode requires.
    enum Step: Equatable {
        /// It is the selected one already.
        case nothing
        /// Store it. The next live session uses it.
        case select
        /// Store it and restart the running session, which reads its instruction when it starts.
        case selectAndRestart(AppMode)
    }

    /// The live modes to list, in the shipped order. `modes` is what the live model in use is
    /// offered (`LiveModeOffer.modes`), so a watch mode is listed only where it can run.
    ///
    /// The Interpreter is left out: it is asked for by voice with a language, runs only on Gemini
    /// Live and only when switched on under Translation, so chosen here it could refuse to start.
    /// It is listed while it is the selected one (a Shortcut can select it), so the picker always
    /// has a row for its selection and the wearer has a way out of it.
    static func listed(selectedID: String, from modes: [LiveAIMode] = LiveAIMode.builtIn) -> [LiveAIMode] {
        modes.filter { $0.id != LiveAIMode.interpreterID || $0.id == selectedID }
    }

    /// The live mode a stored id stands for, read as `Config.activeLiveAIMode` reads it: an id
    /// nothing answers to, or a watch mode the live model in use is not offered, is the first
    /// one, Standard.
    ///
    /// - Parameter engine: read only for a watch mode's id, because finding it reads the Keychain.
    static func selected(storedID: String,
                         engine: @autoclosure () -> LiveModeOffer.Engine = Config.liveWatchEngine) -> LiveAIMode {
        LiveModeOffer.mode(storedID: storedID, engine: WatchMode(liveModeID: storedID) == nil ? .none : engine())
    }

    /// `runningEngine` is the conversation mode whose live session is running, or nil.
    static func step(choosing id: String, selectedID: String, runningEngine: AppMode?) -> Step {
        guard id != selectedID else { return .nothing }
        return runningEngine.map(Step.selectAndRestart) ?? .select
    }

    /// The live mode as the status line names it: nothing for Standard, which adds nothing.
    static func statusName(storedID: String,
                           engine: @autoclosure () -> LiveModeOffer.Engine = Config.liveWatchEngine) -> String? {
        let mode = selected(storedID: storedID, engine: engine())
        return mode.id == LiveAIMode.builtIn[0].id ? nil : mode.displayName
    }
}
