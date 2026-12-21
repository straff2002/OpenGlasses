import Foundation

/// The words of "What's in your export" (Plan NZ P2) that are composed from counts and signals.
/// Each count is its own string, so each language can say its plural; the pieces are joined by
/// the system's list formatting in the wearer's language.
enum ExportSurveyWording {

    /// "2 trips, 1 project, 12 lines about you and how you like answers and 212 other
    /// conversations, not brought in." Only counts above zero are said; a file that reached the
    /// screen always has one. A suggestion taken off the list counts as other conversations.
    static func summary(_ shown: ShownSuggestions) -> String {
        var pieces: [String] = []
        if !shown.trips.isEmpty {
            pieces.append(String(localized: "\(shown.trips.count) trips",
                                 comment: "What's in your export: how many trips were found, each from one old conversation or several. A count of trips; part of a list joined by the system."))
        }
        if !shown.projects.isEmpty {
            pieces.append(String(localized: "\(shown.projects.count) projects",
                                 comment: "What's in your export: how many projects were found (a conversation the wearer kept coming back to, or several with one title). A count of projects; part of a list joined by the system."))
        }
        if shown.survey.memoryLines > 0 {
            pieces.append(String(localized: "\(shown.survey.memoryLines) lines about you and how you like answers",
                                 comment: "What's in your export: how many lines the old assistant kept about the wearer (custom instructions or its memory). A count of lines; part of a list joined by the system."))
        }
        if shown.otherConversations > 0 {
            pieces.append(String(localized: "\(shown.otherConversations) other conversations, not brought in",
                                 comment: "What's in your export: how many old conversations are neither a trip nor a project; they are counted and left, never imported. A count of conversations; part of a list joined by the system."))
        }
        return ListFormatter.localizedString(byJoining: pieces)
    }

    /// The button that puts back what was taken off the list.
    static func showRemoved(_ count: Int) -> String {
        String(localized: "Show the \(count) removed again",
               comment: "What's in your export: a button, shown after the wearer took trips or projects off the list by swiping; it puts them all back on the list. The number is how many were taken off.")
    }

    /// A row's detail line: for a trip of several conversations, how many, then what was noticed.
    static func detail(_ suggestion: ExportSurvey.Suggestion) -> String {
        let count = suggestion.conversationIDs.count
        guard suggestion.kind == .trip, count > 1 else { return noticed(suggestion) }
        let conversations = String(localized: "\(count) conversations",
                                   comment: "What's in your export, a trip: how many old conversations about this one trip the row stands for, always two or more. A count of conversations; followed by what was noticed in them.")
        return [conversations, noticed(suggestion)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// What was noticed about one suggestion, in plain words, joined as a list.
    static func noticed(_ suggestion: ExportSurvey.Suggestion) -> String {
        let pieces: [String] = suggestion.signals.compactMap { signal in
            switch signal {
            case .dayHeadings(let days):
                return String(localized: "A plan for \(days) days",
                              comment: "What's in your export, a trip: the old assistant's reply set out a plan day by day. The number is how many days or dates it set out.")
            case .places(let places):
                return String(localized: "\(places) places",
                              comment: "What's in your export, a trip: how many place names the conversation mentioned. A count of places.")
            case .travelWords:
                return String(localized: "travel details",
                              comment: "What's in your export, a trip: the conversation talks about flights, hotels, tickets, trains or similar. Lower case: it follows other items in a list (\"A plan for 3 days, 4 places and travel details\").")
            case .returnVisits(let days):
                return String(localized: "Came back to it on \(days) days",
                              comment: "What's in your export, a project: the wearer wrote in this conversation on this many separate days. A count of days.")
            case .sharedTitle(let conversations):
                return String(localized: "\(conversations) conversations with this title",
                              comment: "What's in your export, a project: how many old conversations share this title. A count of conversations.")
            case .long, .upcoming, .recent:
                return nil
            }
        }
        return ListFormatter.localizedString(byJoining: pieces)
    }

    /// A trip's timing, when it is not old.
    static func timing(_ suggestion: ExportSurvey.Suggestion) -> String? {
        if suggestion.signals.contains(.upcoming) {
            return String(localized: "Coming up",
                          comment: "What's in your export, a trip: its date is today or later. Shown after the date.")
        }
        if suggestion.signals.contains(.recent) {
            return String(localized: "Recent",
                          comment: "What's in your export, a trip: its date is within the last three months. Shown after the date.")
        }
        return nil
    }

    /// A row's date line: the date, then the timing when there is one.
    static func dateLine(_ date: Date?, timing: String?) -> String? {
        let pieces = [date?.formatted(.dateTime.day().month(.abbreviated).year()), timing].compactMap { $0 }
        return pieces.isEmpty ? nil : pieces.joined(separator: " · ")
    }

    /// A conversation's title, or a stand-in when the export gave it none.
    static func title(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            ? String(localized: "Untitled conversation",
                     comment: "What's in your export: stands in for an old conversation that has no title.")
            : trimmed
    }

    /// Why there is no about-you row: the export had conversations and no memory to bring.
    static func memoryNote(_ problem: AssistantImportProblem) -> String {
        if case .nothingFoundInExport(.chatGPT) = problem {
            return String(localized: "This export has no custom instructions to bring, and ChatGPT's export has no list of what it remembers. To bring that, go back and paste its answer to the request.",
                          comment: "What's in your export: a ChatGPT export with conversations but no custom instructions. 'ChatGPT' is a product name. 'The request' is the text the wearer copies into their old assistant on the previous screen.")
        }
        return problem.sentence
    }

    static var conversationsUnreadable: String {
        String(localized: "The conversations in this export couldn't be read, so nothing is suggested from them.",
               comment: "What's in your export: the export's memory was read but its conversations could not be (too large or damaged).")
    }

    /// The about-you row's count.
    static func linesToReview(_ count: Int) -> String {
        String(localized: "\(count) lines to review",
               comment: "What's in your export: how many lines about the wearer open in the review. A count of lines.")
    }

    /// Below the first results of a title search, when there are more.
    static func moreResults(_ count: Int) -> String {
        String(localized: "\(count) more. Add a word to narrow the search.",
               comment: "What's in your export: a title search found more old conversations than are listed. The number is how many more.")
    }

    /// The most results a title search lists.
    static let resultLimit = 50
}
