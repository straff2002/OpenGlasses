import XCTest
@testable import OpenGlasses

/// Plan NZ, "Fewer, whole suggestions" — trips and projects swiped off "What's in your export": the
/// counts follow, nothing is deleted, and all of them come back where they were.
final class ShownSuggestionsTests: XCTestCase {

    private func suggestion(_ kind: ExportSurvey.Suggestion.Kind, _ ids: [Int]) -> ExportSurvey.Suggestion {
        .init(kind: kind, conversationIDs: ids, title: "Row \(ids[0])", date: nil, signals: [], score: 0)
    }

    private lazy var survey = ExportSurvey(trips: [suggestion(.trip, [1, 2, 3]), suggestion(.trip, [4])],
                                           projects: [suggestion(.project, [5, 6])],
                                           aboutYou: 0, howYouLikeAnswers: 0, otherConversations: 10, conversationCount: 16)

    func testNothingRemovedIsTheSurvey() {
        let shown = ShownSuggestions(survey)
        XCTAssertEqual(shown.trips, survey.trips)
        XCTAssertEqual(shown.projects, survey.projects)
        XCTAssertEqual(shown.otherConversations, 10)
        XCTAssertEqual(shown.removedCount, 0)
    }

    func testRemovedSuggestionsCountAmongTheOthers() {
        var shown = ShownSuggestions(survey)
        shown.remove(survey.trips[0])
        XCTAssertEqual(shown.trips.map(\.id), [4])
        XCTAssertEqual(shown.otherConversations, 13, "each of its three conversations")
        XCTAssertEqual(shown.removedCount, 1)
        shown.remove(survey.trips[0])
        XCTAssertEqual(shown.removedCount, 1, "once only")
        XCTAssertEqual(shown.otherConversations, 13)

        let summary = ExportSurveyWording.summary(shown)
        XCTAssertTrue(summary.contains("13 other conversations"), summary)

        shown.remove(survey.projects[0])
        XCTAssertEqual(shown.projects, [], "an emptied section has nothing to show")
        XCTAssertFalse(ExportSurveyWording.summary(shown).contains("projects"))
        XCTAssertEqual(shown.otherConversations, 15)
        XCTAssertEqual(shown.removedCount, 2)
        XCTAssertTrue(ExportSurveyWording.showRemoved(shown.removedCount).contains("2"))
        XCTAssertEqual(shown.survey, survey, "the survey itself is untouched")
    }

    func testAllComeBackInTheirPlaces() {
        var shown = ShownSuggestions(survey)
        survey.suggestions.forEach { shown.remove($0) }
        XCTAssertEqual(shown.trips + shown.projects, [])
        XCTAssertEqual(shown.otherConversations, 16)
        shown.restoreAll()
        XCTAssertEqual(shown, ShownSuggestions(survey))
    }

    func testASuggestionTheSurveyDoesNotHaveChangesNothing() {
        var shown = ShownSuggestions(survey)
        shown.remove(suggestion(.trip, [99]))
        XCTAssertEqual(shown, ShownSuggestions(survey))
    }
}
