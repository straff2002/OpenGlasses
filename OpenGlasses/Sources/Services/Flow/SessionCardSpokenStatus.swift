import Foundation

/// The session card's status row as VoiceOver reads it: one line, the most useful part first.
enum SessionCardSpokenStatus {

    /// What a live conversation adds to the line.
    struct Live: Equatable {
        /// The model behind a saved entry, whose name is often only the provider's.
        var modelID: String? = nil
        /// The selected live mode, or nil for Standard.
        var liveModeName: String? = nil
        /// `CameraReadiness.statusPhrase`: said in every phase. The drawn chip goes away when the
        /// camera is off, and a chip that is not there cannot be heard.
        var camera: String
    }

    /// State, engine and model, live mode, camera. `live` is nil in Direct mode.
    ///
    /// The middot in the drawn label is a visual separator that VoiceOver reads as "middle dot",
    /// so it becomes a pause. The trailing ellipsis of "Listening…" means "ongoing" to the eye and
    /// is read as a stumble, so it is dropped.
    static func line(state: String, modeLabel: String, live: Live?) -> String {
        let spokenState = state
            .replacingOccurrences(of: "...", with: "")
            .replacingOccurrences(of: "\u{2026}", with: "")
        let spokenLabel = modeLabel.replacingOccurrences(of: " \u{00B7} ", with: ", ")
        var parts = [spokenState, spokenLabel]
        if let live {
            if let modelID = live.modelID, !modelID.isEmpty,
               !spokenLabel.localizedCaseInsensitiveContains(modelID) {
                parts.append(modelID)
            }
            if let name = live.liveModeName { parts.append(name) }
            parts.append(live.camera)
        }
        return parts.joined(separator: ", ")
    }
}
