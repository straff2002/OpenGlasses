import Foundation

/// The composed words of the tour-or-project review (Plan NZ P3): counts, the disclosure before
/// the model is asked, and what came of it. Each count is its own string so each language can say
/// its plural.
enum TourDraftWording {

    static func stopsHeader(_ count: Int) -> String {
        String(localized: "Stops (\(count))",
               comment: "Tour from an old conversation, review: the header over the list of stops found. The number is how many stops.")
    }

    /// The one button: what it will make.
    static func makeButton(_ kind: TourDraft.Kind) -> String {
        switch kind {
        case .tour:
            return String(localized: "Make this tour",
                          comment: "Tour from an old conversation, review: the one button that creates the tour, its stops and their documents.")
        case .project:
            return String(localized: "Make this project",
                          comment: "Project from an old conversation, review: the one button that creates the project and its documents. Shown when no stops were found.")
        }
    }

    /// How the stops were found, under the name.
    static func methodLine(_ draft: TourDraft) -> String {
        switch draft.method {
        case .structure where draft.conversationIDs.count > 1:
            return String(localized: "Stops found in the conversation with the fullest plan, from its headings. Each stop's document is the old assistant's text, as it wrote it.",
                          comment: "Tour from several old conversations about one trip, review: the stops come from only one of them, the one that set out the most complete plan.")
        case .structure:
            return String(localized: "Stops found from the plan's headings, its last version when it was changed. Each stop's document is the old assistant's text, as it wrote it.",
                          comment: "Tour from an old conversation, review: how the stops were found (from the headings or day lines of the old assistant's last plan, without a model).")
        case .model:
            return String(localized: "Stops your model pointed at. Each stop's document is the old assistant's text, as it wrote it.",
                          comment: "Tour from an old conversation, review: the wearer's AI model was asked to find the stops; it only pointed at the text, which is kept as the old assistant wrote it.")
        case .plain:
            return draft.conversationIDs.count > 1
                ? String(localized: "No stops: this becomes a project with one document for each conversation.",
                         comment: "Project from several old conversations with one title, review: there are no stops, and each conversation becomes one document.")
                : String(localized: "No stops were found, so this becomes a project with one document: the old assistant's replies.",
                         comment: "Project from an old conversation, review: no day or step headings were found, so it becomes a project with one document holding the old assistant's replies.")
        }
    }

    /// Under the documents that belong to no stop.
    static func alsoKept(_ draft: TourDraft) -> String {
        draft.conversationIDs.count > 1
            ? String(localized: "Anything else said in the plan's conversation, and each of the other conversations whole, in documents of their own.",
                     comment: "Tour from several old conversations about one trip, review: the footer under the documents that belong to no stop. One holds the rest of the conversation the stops came from; the others each hold one of the other conversations.")
            : String(localized: "What the old assistant said before the first stop and after the plan, in a document of its own.",
                     comment: "Tour from an old conversation, review: the footer under the document that belongs to no stop.")
    }

    /// Before the model is asked: which provider, how much text, and what is done with the answer.
    static func disclosure(provider: String, onDevice: Bool, characters: Int, replies: Int) -> String {
        if onDevice {
            return String(localized: "\(provider) can try to find the stops, on this iPhone. Nothing is sent. Its answer only points at the text: each stop keeps the old assistant's own words.",
                          comment: "Tour from an old conversation, before asking an on-device model to find the stops. The placeholder is the model's name (for example Apple Intelligence).")
        }
        return String(localized: "This sends the old assistant's \(replies) replies in this conversation, \(characters) characters, to \(provider), once. Its answer only points at the text: each stop keeps the old assistant's own words, and nothing else is done with it.",
                      comment: "Tour from an old conversation, before asking the wearer's cloud AI provider to find the stops: how many replies and characters are sent, and to which provider. The last placeholder is the provider's name (for example Anthropic (Claude)).")
    }

    static func workItOutButton(provider: String) -> String {
        String(localized: "Work it out with \(provider)",
               comment: "Tour from an old conversation: the button that asks the wearer's AI model, once, to find the stops. The placeholder is the provider's name (for example Anthropic (Claude)).")
    }

    static func refusal(_ refusal: TourDraftModelFallback.Refusal) -> String {
        switch refusal {
        case .medicalCompliance:
            return String(localized: "Your model isn't asked about old conversations while Medical Compliance mode is on.",
                          comment: "Tour from an old conversation: why the model can't be asked to find the stops.")
        case .noModel:
            return String(localized: "Choose an AI model in Settings to have it find the stops.",
                          comment: "Tour from an old conversation: no AI model is set up, so it can't be asked to find the stops.")
        case .spendCap:
            return String(localized: "Your spending limit for the AI is reached, so it isn't asked.",
                          comment: "Tour from an old conversation: the wearer's AI spend cap is reached, so the model is not asked to find the stops.")
        }
    }

    static func modelOutcome(_ outcome: TourDraftFlow.ModelOutcome) -> String? {
        switch outcome {
        case .found(_, let dropped) where dropped > 0:
            return String(localized: "\(dropped) stops it gave weren't in the conversation's text and were left out.",
                          comment: "Tour from an old conversation, after the model answered: how many stops it named could not be found word for word in the text and were dropped.")
        case .found:
            return nil
        case .tooFewStops:
            return String(localized: "Your model didn't find a plan with stops in this conversation. It stays a project with one document.",
                          comment: "Tour from an old conversation, after the model answered: fewer than two stops were found in the text.")
        case .noAnswer:
            return String(localized: "Your model didn't answer. Nothing was changed.",
                          comment: "Tour from an old conversation: the model call failed or gave an unreadable answer.")
        case .refused(let refusal):
            return Self.refusal(refusal)
        case .notOffered:
            return nil
        }
    }

    /// After Make: what was made.
    static func made(_ persona: Persona) -> String {
        if let stops = persona.tour?.stops.count {
            return String(localized: "Made the tour “\(persona.name)” with \(stops) stops.",
                          comment: "Tour from an old conversation: the result after the tour was created. The first placeholder is its name; the number is how many stops.")
        }
        return String(localized: "Made the project “\(persona.name)”.",
                      comment: "Project from an old conversation: the result after the project was created. The placeholder is its name.")
    }
}
