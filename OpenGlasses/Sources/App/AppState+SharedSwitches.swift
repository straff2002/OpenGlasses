import Foundation

/// Switches that do more than store a value, and are drawn in more than one place (Plan PW): their
/// own screen and a Set up list. One writer each, so a switch does the same whichever was used.
extension AppState {
    /// "Let Avenkin work on its own". The scheduler follows what was stored, which an organisation's
    /// profile may have refused to change.
    func setWorksOnItsOwn(_ on: Bool) {
        Config.setAgentModeEnabled(on)
        if Config.agentModeEnabled {
            agentScheduler.start()
        } else {
            agentScheduler.stop()
        }
    }

    /// "Save When a Drive Ends". Location is asked for here, as it is switched on, if nobody has been
    /// asked.
    func setParkingAutoSave(_ on: Bool) {
        Config.parkingAutoSaveEnabled = on
        if on { Task { await locationService.askIfNeeded() } }
    }
}
