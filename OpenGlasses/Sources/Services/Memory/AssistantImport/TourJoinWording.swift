import Foundation

/// The composed words of adding a trip to a tour that is already here (Plan NZ P6). Each count is
/// its own string, its number first, so each language can say its plural.
enum TourJoinWording {

    // MARK: - The survey's row

    static func rowStatus(_ status: TourJoin.RowStatus) -> String {
        switch status {
        case .adds(_, _, let count):
            return String(localized: "Already a tour: adds \(count) conversations",
                          comment: "What's in your export, a trip row: an import already made a tour of this trip; opening it adds this many conversations the tour doesn't have yet.")
        case .allIn:
            return String(localized: "Already in your tours",
                          comment: "What's in your export, a trip row: every conversation of this trip is already in one of the wearer's tours. Opening the row opens that tour.")
        }
    }

    // MARK: - The review's buttons

    static func addTo(_ name: String) -> String {
        String(localized: "Add to “\(name)”",
               comment: "Tour from old conversations, review: the button that adds this trip to a tour the wearer already has. The placeholder is the tour's name.")
    }

    static var addToAnother: String {
        String(localized: "Add to another tour",
               comment: "Tour from old conversations, review: opens the list of every tour the trip can be added to, when one is already suggested.")
    }

    static var addToATour: String {
        String(localized: "Add to a tour",
               comment: "Tour from old conversations, review: opens the list of every tour the trip can be added to, when none is suggested.")
    }

    static func makeNew(_ kind: TourDraft.Kind) -> String {
        switch kind {
        case .tour:
            return String(localized: "Make a new tour",
                          comment: "Tour from old conversations, review: makes a tour of its own rather than adding the trip to one the wearer already has.")
        case .project:
            return String(localized: "Make a new project",
                          comment: "Project from old conversations, review: makes a project of its own rather than adding the trip to a tour the wearer already has.")
        }
    }

    // MARK: - The list of tours

    /// Why a tour is near the top of the list; nil for the rest.
    static func match(_ match: TourJoin.Match) -> String? {
        switch match {
        case .importedForPlace:
            return String(localized: "Made from your old conversations about this trip",
                          comment: "Add a trip to a tour, the list of tours: this tour was made (or added to) from the wearer's old conversations about the same trip.")
        case .namesPlace:
            return String(localized: "Its name or a stop names this place",
                          comment: "Add a trip to a tour, the list of tours: the tour's name, or one of its stops' names, names the trip's destination.")
        case .datesOverlap:
            return String(localized: "Its dates overlap this trip's",
                          comment: "Add a trip to a tour, the list of tours: the tour's stops have dates that overlap the days of this trip's plan.")
        case .other:
            return nil
        }
    }

    static func stops(_ count: Int) -> String {
        String(localized: "\(count) stops",
               comment: "Add a trip to a tour: how many stops a tour has.")
    }

    // MARK: - The join

    /// What the join adds, above the button.
    static func adds(conversations: Int, to name: String) -> String {
        String(localized: "\(conversations) conversations go into “\(name)” as documents, oldest first, each starting with which assistant it came from and when.",
               comment: "Add a trip to a tour: what will be added. The number is how many old conversations; the placeholder is the tour's name.")
    }

    static func allIn(_ name: String) -> String {
        String(localized: "Everything here is already in “\(name)”.",
               comment: "Add a trip to a tour: every conversation of the trip is already in this tour, so nothing is added. The placeholder is the tour's name.")
    }

    /// The tour's own stops, beside the new plan.
    static func tourStops(_ count: Int, dates: ClosedRange<Date>?) -> String {
        guard let dates else {
            return String(localized: "\(count) stops in the tour now",
                          comment: "Add a trip to a tour, choosing which stops to keep: how many stops the tour has now (they have no dates).")
        }
        let range = dates.lowerBound.formatted(date: .abbreviated, time: .omitted)
            + " – " + dates.upperBound.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "\(count) stops in the tour now, \(range)",
                      comment: "Add a trip to a tour, choosing which stops to keep: how many stops the tour has now, and the first and last day they name.")
    }

    /// The new plan's days, beside the tour's stops: how many, from which assistant, and when.
    static func planDays(_ count: Int, source: ExportArchiveReader.Kind, writtenOn: Date?) -> String {
        let from = TourDraftMaker.planName(source, date: writtenOn)
        return String(localized: "\(count) days in this plan (\(from))",
                      comment: "Add a trip to a tour, choosing which stops to keep: how many days the new plan sets out, then in brackets where it came from and when, for example 'Plan from Claude, March 2026'.")
    }

    static func choice(_ choice: TourJoin.StopChoice) -> String {
        switch choice {
        case .keep:
            return String(localized: "Keep the tour's stops",
                          comment: "Add a trip to a tour that has stops: the default choice, the tour's stops stay as they are and the new plan is kept as a document.")
        case .replace:
            return String(localized: "Use this plan's days instead",
                          comment: "Add a trip to a tour that has stops: the new plan's days become the tour's stops in place of the ones it has.")
        case .add:
            return String(localized: "Add this plan's days to the tour's stops",
                          comment: "Add a trip to a tour that has stops: the new plan's days are added to the tour's stops, for one leg of a longer trip.")
        }
    }

    static func choiceFooter(_ choice: TourJoin.StopChoice) -> String {
        switch choice {
        case .keep:
            return String(localized: "The plan is kept as a document of the tour.",
                          comment: "Add a trip to a tour, under the choice of stops when the tour's stops are kept.")
        case .replace:
            return String(localized: "The tour's stops are set aside, and their documents stay in the tour. Removing what this adds brings them back.",
                          comment: "Add a trip to a tour, under the choice of stops when the new plan's days replace the tour's stops.")
        case .add:
            return String(localized: "The days go in date order when every stop has a date, otherwise after the last stop. Move them in the tour like any stop.",
                          comment: "Add a trip to a tour, under the choice of stops when the new plan's days are added to the tour's stops.")
        }
    }

    static var joinFooter: String {
        String(localized: "Nothing in the tour is deleted, and nothing is added to your memory. You can remove what this adds from the tour's screen.",
               comment: "Add a trip to a tour: the footer under the button that adds it.")
    }

    /// After the join: what it added. Each count is its own sentence, so each can say its plural.
    static func joined(_ joined: TourDraftFlow.Joined) -> String {
        let documents = String(localized: "Added \(joined.documents) documents to “\(joined.name)”.",
                               comment: "Add a trip to a tour: the result. The number is how many documents were added; the placeholder is the tour's name.")
        guard joined.stops > 0 else { return documents }
        return documents + " " + String(localized: "\(joined.stops) days became stops.",
                                        comment: "Add a trip to a tour: the result, after how many documents were added, when the plan's days became the tour's stops. The number is how many days.")
    }

    static func notSaved(_ count: Int) -> String {
        String(localized: "\(count) documents couldn't be saved and were left out.",
               comment: "Add a trip to a tour: some documents could not be saved (for example too short) and were not added.")
    }

    static var tourGone: String {
        String(localized: "That tour can't be added to now. Nothing was added.",
               comment: "Add a trip to a tour: the tour was removed, or became one somebody sent, while the screen was open.")
    }

    // MARK: - Taking a join back

    static var groupsHeader: String {
        String(localized: "Added from old conversations",
               comment: "A tour's screen: the header over each addition an import made to the tour, which can be removed as a group.")
    }

    /// One addition: when, from which assistant, and how much. The stops, when it added any,
    /// follow as their own count, so each number can say its plural.
    static func group(_ join: TourImportRecord.Join) -> String {
        let day = join.addedOn.formatted(date: .abbreviated, time: .omitted)
        let documents = join.documentIds.count
        let line: String
        switch ExportArchiveReader.Kind(rawValue: join.assistant) {
        case .claude:
            line = String(localized: "\(documents) documents from Claude, added \(day)",
                          comment: "A tour's screen: one addition made from an old Claude export. The number is how many documents; the placeholder is the day it was added. 'Claude' is a product name.")
        default:
            line = String(localized: "\(documents) documents from ChatGPT, added \(day)",
                          comment: "A tour's screen: one addition made from an old ChatGPT export. The number is how many documents; the placeholder is the day it was added. 'ChatGPT' is a product name.")
        }
        guard !join.stopIds.isEmpty else { return line }
        return line + " · " + TourJoinWording.stops(join.stopIds.count)
    }

    static var removeGroup: String {
        String(localized: "Remove what this added",
               comment: "A tour's screen, or the result of adding a trip to a tour: removes the documents and stops one addition made, as a group.")
    }

    static var removeQuestion: String {
        String(localized: "Remove what this added?",
               comment: "A tour's screen: the question before removing one addition's documents and stops.")
    }

    static var removeMessage: String {
        String(localized: "Its documents and stops leave the tour. Stops it replaced come back.",
               comment: "A tour's screen: what removing one addition does.")
    }

    static var removed: String {
        String(localized: "Removed what it added.",
               comment: "The result of adding a trip to a tour, after the wearer removed that addition again.")
    }
}
