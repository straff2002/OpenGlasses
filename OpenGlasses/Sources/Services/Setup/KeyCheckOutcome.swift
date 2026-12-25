import Foundation

/// What setup does with an access key once the provider has been asked about it, and what it says.
///
/// An empty model list used to count as a good key, so a key the provider had refused was announced
/// as accepted and the first conversation failed instead. The three answers are kept apart here:
/// refused is never accepted, and a key nobody could check is kept and said to be unchecked.
enum KeyCheckOutcome: Equatable {
    /// The provider let the key in and listed this many models. None is still an answer.
    case accepted(models: Int)
    /// The provider said no to this key.
    case refused
    /// Nothing was learned: no network, a timeout, or an answer that wasn't about the key.
    case notChecked

    init(_ listing: ModelFetcher.ModelListing) {
        switch listing.outcome {
        case .listed: self = .accepted(models: listing.models.count)
        case .refused: self = .refused
        case .couldNotCheck: self = .notChecked
        }
    }

    /// Whether setup carries on with the key. A bad connection must not block setup; a refusal does.
    var keepsKey: Bool { self != .refused }

    /// What VoiceOver hears. It never carries the key, or any part of it.
    func spokenLine(provider: String) -> String {
        switch self {
        case .accepted(models: 0):
            return String(localized: "Key accepted")
        case .accepted(let count):
            return String(localized: "Key accepted. \(count) models available.")
        case .refused:
            return String(localized: "\(provider) refused this key, so it isn't saved. Check that you copied all of it, then paste it again.")
        case .notChecked:
            return String(localized: "Key saved, but it couldn't be checked with \(provider). You can carry on. If your assistant doesn't answer, check the key in Settings.")
        }
    }

    /// The same check after an account sign-in, where the account is the credential and setup
    /// carries on either way. Nil when the models are there, which the page shows by listing them.
    var signInNote: String? {
        if case .accepted(let count) = self, count > 0 { return nil }
        return String(localized: "ChatGPT is connected, but its model list couldn't be loaded. You can continue with the current default and refresh models later in Settings.")
    }
}
