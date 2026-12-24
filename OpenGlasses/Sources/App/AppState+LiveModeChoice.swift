import Foundation

/// Choosing the live mode on screen (`LiveModeSection`).
extension AppState {

    /// Select a live mode and tell VoiceOver. A running live session restarts under it, through the
    /// same activation owner as the Siri actions but on the engine already running. With no session
    /// running, nothing starts.
    func chooseLiveMode(_ id: String) {
        let mode = LiveModeChoice.selected(storedID: id)
        let engine = isSessionActive(currentMode) ? currentMode : nil
        let step = LiveModeChoice.step(choosing: mode.id, selectedID: Config.activeLiveAIMode.id,
                                       runningEngine: engine)
        guard step != .nothing else { return }
        Config.setActiveLiveAIModeId(mode.id)
        SessionAnnouncer.say(SelectionAnnouncement.liveMode(named: mode.displayName))
        if case .selectAndRestart(let running) = step {
            Task { await requestLiveSession(running, source: .appUI, restartIfActive: true) }
        }
    }
}
