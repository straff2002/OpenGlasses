import Foundation

/// Running one of the app's own suggestions (`ScenarioCatalog`), wherever it was tapped.
extension AppState {

    /// Starts a suggestion's turn, asking about sharing first when its service isn't allowed.
    ///
    /// Not now keeps later requests from being sent without asking, but a suggestion is the app's
    /// own offer and the person has just tapped it, so refusing it would leave them nowhere. If
    /// they say Not now again, nothing is sent and the suggestion stays untried.
    func runSuggestion(_ entry: ScenarioEntry) async {
        // Offline the turn is answered on the phone or held, so there is nothing to ask yet.
        if reachability.isOnline,
           let service = CloudServiceFactsProvider.suggestionService(
               takesPicture: entry.scenario.kind == .photoPrompt),
           await CloudProcessingConsent.shared.askAgain(about: service) == .notAllowed {
            return
        }
        // Read after the question: a turn may have started while it was up, and one sent now
        // would be dropped without a word.
        guard ScenarioProgressStore.shared.begin(entry, acceptsTurn: acceptsTypedTurn) == .run else { return }
        await HomeGridDispatcher.run(.builtIn(entry.scenario.action), on: self)
    }
}
