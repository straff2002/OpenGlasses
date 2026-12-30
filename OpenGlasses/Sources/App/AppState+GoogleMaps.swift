import Foundation

/// Google Maps in a turn: where its sources can be shown, and the spoken notice.
extension AppState {
    /// Where this turn's Google Maps sources go; nil when the turn may not use Google Maps.
    func googleMapsTurn(isSaved: Bool) -> GoogleMapsTurn? {
        GoogleMapsTurn.forTurn(isSaved: isSaved, jobOpen: FieldSessionService.shared.activeSession != nil)
    }

    /// Say Google's notice after a spoken reply that used Google Maps, when one is due. It counts
    /// only if it was heard to the end.
    func sayGoogleMapsNotice(after turn: GoogleMapsTurn?) async {
        guard turn?.use != nil, GoogleMapsNotice.isDue(), !Task.isCancelled else { return }
        let outcome = await speechService.speakReporting(GoogleMapsNotice.text, source: .disclosure,
                                                         mirrorToHUD: false)
        if outcome == .completed { GoogleMapsNotice.noteSpoken() }
    }

    /// The reply as Siri or the watch reads it back, with the notice when one is due.
    func addingGoogleMapsNotice(to reply: String, turn: GoogleMapsTurn?) -> String {
        guard turn?.use != nil, GoogleMapsNotice.isDue() else { return reply }
        GoogleMapsNotice.noteSpoken()
        return reply + "\n\n" + GoogleMapsNotice.text
    }
}
