import Contacts
import Foundation

/// Whether a name is in the phone's contacts, for deciding if a word that sounds like the app's name
/// is really a person. Looked up on the phone, and only once access has been given for something
/// else: this never asks. Answers are kept, because partial results repeat the same words many times
/// a second, until Contacts changes.
@MainActor
final class KnownContactNames {
    static let shared = KnownContactNames()

    private var answers: [String: Bool] = [:]

    private init() {
        NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in KnownContactNames.shared.answers = [:] }
        }
    }

    func contains(_ name: String) -> Bool {
        guard ContactLookupHelper.canReadContacts else { return false }
        let key = name.lowercased()
        if let known = answers[key] { return known }
        let found = !ContactLookupHelper.cards(name: name).isEmpty
        answers[key] = found
        return found
    }
}
