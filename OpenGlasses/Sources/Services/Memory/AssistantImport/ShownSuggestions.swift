import Foundation

/// The survey as "What's in your export" shows it: its suggestions, less the ones the wearer has
/// taken off the list, and the counts that follow from that.
///
/// Held by the screen and gone with it. Taking one off deletes nothing: the conversations stay in
/// the export, are counted among the others, and a search by title still finds them.
struct ShownSuggestions: Equatable, Sendable {
    let survey: ExportSurvey
    /// The suggestions taken off, by `ExportSurvey.Suggestion.id`.
    private var removed: Set<Int> = []

    init(_ survey: ExportSurvey) {
        self.survey = survey
    }

    var trips: [ExportSurvey.Suggestion] { survey.trips.filter { !removed.contains($0.id) } }
    var projects: [ExportSurvey.Suggestion] { survey.projects.filter { !removed.contains($0.id) } }

    /// How many suggestions were taken off.
    var removedCount: Int { removed.count }

    /// Conversations in no suggestion shown.
    var otherConversations: Int {
        survey.otherConversations + survey.suggestions.filter { removed.contains($0.id) }
            .reduce(0) { $0 + $1.conversationIDs.count }
    }

    /// Takes a suggestion off the list. One the survey does not have changes nothing.
    mutating func remove(_ suggestion: ExportSurvey.Suggestion) {
        guard survey.suggestions.contains(where: { $0.id == suggestion.id }) else { return }
        removed.insert(suggestion.id)
    }

    /// Puts every suggestion back where it was.
    mutating func restoreAll() {
        removed = []
    }
}
