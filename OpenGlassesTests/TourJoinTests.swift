import XCTest
@testable import OpenGlasses

/// Plan NZ P6 — a trip that is already a tour: each conversation's own id read from both exports;
/// which tours a trip may join and in what order; the conversations a tour already holds; the
/// stops kept, swapped or added only by the wearer's pick; a plan not used as stops kept as a
/// document; and one join taken back whole. Every tour, place and conversation is invented.
@MainActor
final class TourJoinTests: XCTestCase {

    private let calendar = AssistantImportFixtures.surveyCalendar

    private func date(_ iso: String) -> Date { ExportConversationReader.isoDate(iso) ?? .distantPast }

    private func chat(_ id: Int, _ title: String, on day: String, exportId: String?,
                      replies: [String]) -> ExportConversation {
        let start = date("\(day)T09:00:00Z")
        let turns = replies.enumerated().flatMap { index, reply -> [ExportConversation.Turn] in
            let time = start + Double(index) * 60
            return [.init(role: .wearer, text: "My own question \(index).", time: time, wasCut: false),
                    .init(role: .assistant, text: reply, time: time + 30, wasCut: false)]
        }
        return ExportConversation(id: id, title: title, created: start, updated: nil, turns: turns, exportId: exportId)
    }

    private var plan: ExportConversation {
        chat(0, "Fenmarrow trip plan", on: "2026-03-10", exportId: "invented-plan",
             replies: ["Here it is.\n\nDay 1: Lowmere\nDay 2: Brackwyn\nDay 3: Okerridge", "Pack light."])
    }
    private var food: ExportConversation {
        chat(1, "Where to eat in Fenmarrow", on: "2026-02-10", exportId: "invented-food",
             replies: ["The mill by the weir.", "The bakery on the river path."])
    }
    private var noId: ExportConversation {
        chat(2, "Fenmarrow weather", on: "2026-04-10", exportId: nil, replies: ["Mild, and windy by the weir."])
    }

    private func reference(_ id: String) -> TourImportRecord.Conversation {
        TourImportRecord.Conversation(assistant: "chatGPT", id: id)
    }

    private func tour(_ name: String, stops: [TourStop] = [TourStop(title: "Stop 1")], places: [String] = [],
                      holding: [String] = []) -> Persona {
        var persona = Persona.makeTour(named: name, modelId: "")
        persona.tour = TourPlan(stops: stops)
        if !places.isEmpty || !holding.isEmpty {
            persona.tour?.assistantImport = TourImportRecord(destinations: places, conversations: holding.map(reference))
        }
        return persona
    }

    // MARK: - Stable ids

    func testEachConversationKeepsItsOwnIdFromBothExports() throws {
        let chatGPT = try ExportConversationReader.read(data: try AssistantImportFixtures.chatGPTSurvey()).get()
        XCTAssertEqual(chatGPT.conversations.first?.exportId, "c-invented-1")
        XCTAssertEqual(chatGPT.conversations.first?.id, 0, "the place in the export is still the id the screens use")
        let claude = try ExportConversationReader.read(data: try AssistantImportFixtures.claudeSurveySingle()).get()
        XCTAssertEqual(claude.conversations.first?.exportId, "00000000-0000-4000-8000-000000000001")
        XCTAssertEqual(Set(claude.conversations.compactMap(\.exportId)).count, claude.conversations.count)
    }

    func testAnIdThatIsNotOneIsNone() {
        XCTAssertNil(ExportConversationReader.ownId(nil))
        XCTAssertNil(ExportConversationReader.ownId("  "))
        XCTAssertNil(ExportConversationReader.ownId(42))
        XCTAssertNil(ExportConversationReader.ownId("one\ntwo"))
        XCTAssertNil(ExportConversationReader.ownId(String(repeating: "x", count: 201)))
        XCTAssertEqual(ExportConversationReader.ownId(" abc-1 "), "abc-1")
    }

    // MARK: - The record

    func testATourFromBeforeDecodesWithoutARecordAndOneWithItRoundTrips() throws {
        let old = Data(#"{"stops":[{"id":"s1","title":"Lowmere","documentIds":[]}]}"#.utf8)
        let decoded = try JSONDecoder().decode(TourPlan.self, from: old)
        XCTAssertNil(decoded.assistantImport)
        XCTAssertNil(decoded.receivedOn)
        XCTAssertEqual(decoded.stops.map(\.title), ["Lowmere"])

        var plan = decoded
        plan.receivedOn = date("2026-05-01T00:00:00Z")
        plan.assistantImport = TourImportRecord(destinations: ["fenmarrow"], conversations: [reference("invented-plan")],
                                                joins: [.init(id: "j1", addedOn: date("2026-05-02T00:00:00Z"),
                                                              assistant: "claude", conversations: [], destinations: [],
                                                              documentIds: ["d1"], stopIds: [], replacedStops: nil)])
        let again = try JSONDecoder().decode(TourPlan.self, from: try JSONEncoder().encode(plan))
        XCTAssertEqual(again, plan)
    }

    // MARK: - Which tours

    func testOnlyATourFromASharedFileIsNeverJoined() {
        XCTAssertTrue(TourJoin.mayJoin(TourPlan()))
        var received = TourPlan()
        received.receivedOn = date("2026-05-01T00:00:00Z")
        XCTAssertFalse(TourJoin.mayJoin(received), "a tour somebody sent is theirs")
        var signed = TourPlan()
        signed.provenance = TourProvenance(issuer: "Invented Guides", tourId: "t", revision: 1, validForSeconds: nil,
                                           activatedAt: .distantPast, lastSeenAt: .distantPast)
        XCTAssertFalse(TourJoin.mayJoin(signed))
        XCTAssertFalse(TourJoin.mayJoin(nil))
    }

    func testTheOrderAndTheOneSuggestion() {
        var received = tour("Fenmarrow from a friend")
        received.tour?.receivedOn = date("2026-05-01T00:00:00Z")
        let personas = [
            tour("Okerridge loop"),                                          // the rest, older
            tour("Islands", stops: [TourStop(title: "Two days in Fenmarrow's harbour")]),  // a stop names it
            tour("Coast week", stops: [TourStop(title: "Lowmere", date: date("2027-03-02T00:00:00Z"))]),  // dates
            tour("Earlier import", places: ["fenmarrow"]),                    // imported for the place
            received,                                                        // never
            tour("Thistlewick"),                                             // the rest, newest
        ]
        let trip = date("2027-03-01T00:00:00Z")...date("2027-03-03T00:00:00Z")
        let choices = TourJoin.choices(in: personas, destinationKey: "Fenmarrow", tripDates: trip, calendar: calendar)
        XCTAssertEqual(choices.map(\.name), ["Earlier import", "Islands", "Coast week", "Thistlewick", "Okerridge loop"])
        XCTAssertEqual(choices.map(\.match), [.importedForPlace, .namesPlace, .datesOverlap, .other, .other])
        XCTAssertEqual(TourJoin.suggested(in: choices)?.name, "Earlier import")
    }

    func testWithNoMatchEveryTourIsListedNewestFirstAndNoneSuggested() {
        let personas = [tour("Okerridge loop"), tour("Islands"), tour("Thistlewick")]
        let choices = TourJoin.choices(in: personas, destinationKey: "fenmarrow", tripDates: nil, calendar: calendar)
        XCTAssertEqual(choices.map(\.name), ["Thistlewick", "Islands", "Okerridge loop"],
                       "a trip can be one leg of a tour that never names it")
        XCTAssertNil(TourJoin.suggested(in: choices))
        XCTAssertEqual(TourJoin.choices(in: personas, destinationKey: nil, tripDates: nil, calendar: calendar).count, 3)
    }

    func testATourHoldingOneOfTheTripsConversationsIsSuggested() {
        let personas = [tour("Islands", holding: ["invented-food"]), tour("Thistlewick")]
        let choices = TourJoin.choices(in: personas, destinationKey: nil, tripDates: nil,
                                       holding: [reference("invented-food")], calendar: calendar)
        XCTAssertEqual(TourJoin.suggested(in: choices)?.name, "Islands")
    }

    func testAPlaceIsNamedByWholeWords() {
        XCTAssertTrue(TourJoin.names("A weekend in Fenmarrow", place: "fenmarrow"))
        XCTAssertTrue(TourJoin.names("Fenmarrow's weir", place: "fenmarrow"))
        XCTAssertTrue(TourJoin.names("Fénmarrow", place: "fenmarrow"), "accents are folded")
        XCTAssertTrue(TourJoin.names("Two nights in New Lowmere", place: "new lowmere"))
        XCTAssertFalse(TourJoin.names("Lowmere", place: "new lowmere"))
        XCTAssertFalse(TourJoin.names("Fenmarrowside", place: "fenmarrow"), "four letters more is another word")
        XCTAssertFalse(TourJoin.names("Thistlewick", place: "fenmarrow"))
    }

    // MARK: - Conversations already in

    func testAConversationAlreadyInIsNotAddedTwice() {
        let joined = tour("Fenmarrow", places: ["fenmarrow"], holding: ["invented-plan"])
        XCTAssertEqual(TourJoin.newConversations([plan, food, noId], source: .chatGPT, joining: joined.tour!).map(\.id),
                       [1, 2], "the plan is in; one without an id is never taken for one already in")
        XCTAssertEqual(TourJoin.newConversations([plan], source: .claude, joining: joined.tour!).map(\.id), [0],
                       "the same id from the other assistant is another conversation")
    }

    func testTheSurveyRowSaysWhatJoiningAdds() {
        let holder = tour("Fenmarrow", places: ["fenmarrow"], holding: ["invented-plan"])
        XCTAssertEqual(TourJoin.status(of: [plan, food], source: .chatGPT, destinationKey: "fenmarrow", tours: [holder]),
                       .adds(personaId: holder.id, name: "Fenmarrow", conversations: 1))
        let full = tour("Fenmarrow", holding: ["invented-plan", "invented-food"])
        XCTAssertEqual(TourJoin.status(of: [plan, food], source: .chatGPT, destinationKey: nil, tours: [holder, full]),
                       .allIn(personaId: full.id, name: "Fenmarrow"))
        let forThePlace = tour("Earlier import", places: ["fenmarrow"])
        XCTAssertEqual(TourJoin.status(of: [food], source: .chatGPT, destinationKey: "fenmarrow", tours: [forThePlace]),
                       .adds(personaId: forThePlace.id, name: "Earlier import", conversations: 1))
        XCTAssertNil(TourJoin.status(of: [food], source: .chatGPT, destinationKey: "fenmarrow", tours: [tour("Islands")]),
                     "a tour that only might fit is not claimed on the row")
        var received = full
        received.tour?.receivedOn = date("2026-05-01T00:00:00Z")
        XCTAssertNil(TourJoin.status(of: [plan, food], source: .chatGPT, destinationKey: nil, tours: [received]))
    }

    // MARK: - Stops

    private func stop(_ title: String, _ day: String? = nil) -> TourStop {
        TourStop(id: title, title: title, date: day.map { date("\($0)T00:00:00Z") })
    }

    func testTheTourKeepsItsStopsUnlessThePickSaysOtherwise() {
        let mine = [stop("Lowmere"), stop("Brackwyn")]
        let new = [stop("Okerridge"), stop("Thistlewick")]
        XCTAssertEqual(TourJoin.stops(mine, adding: new, choice: .keep).map(\.title), ["Lowmere", "Brackwyn"])
        XCTAssertEqual(TourJoin.stops(mine, adding: new, choice: .replace).map(\.title), ["Okerridge", "Thistlewick"])
        XCTAssertEqual(TourJoin.stops(mine, adding: new, choice: .add).map(\.title),
                       ["Lowmere", "Brackwyn", "Okerridge", "Thistlewick"], "undated: after the last stop")
        XCTAssertEqual(TourJoin.stops([], adding: new, choice: .keep).map(\.title), ["Okerridge", "Thistlewick"],
                       "a tour with no stops takes the plan's days")
        XCTAssertEqual(TourJoin.StopChoice.allCases.first, .keep)
        XCTAssertTrue(TourJoin.asksForChoice(tour: TourPlan(stops: mine), newDays: 2))
        XCTAssertFalse(TourJoin.asksForChoice(tour: TourPlan(), newDays: 2))
        XCTAssertFalse(TourJoin.asksForChoice(tour: TourPlan(stops: mine), newDays: 0))
    }

    func testAddedDaysGoInDateOrderWhenEveryStopHasADate() {
        let mine = [stop("Lowmere", "2027-03-01"), stop("Brackwyn", "2027-03-05")]
        let new = [stop("Okerridge", "2027-03-02"), stop("Thistlewick", "2027-03-03"), stop("Vellastra", "2027-03-09")]
        XCTAssertEqual(TourJoin.stops(mine, adding: new, choice: .add).map(\.title),
                       ["Lowmere", "Okerridge", "Thistlewick", "Brackwyn", "Vellastra"])
        let oneUndated = new + [stop("Morrowdeep")]
        XCTAssertEqual(TourJoin.stops(mine, adding: oneUndated, choice: .add).map(\.title),
                       ["Lowmere", "Brackwyn", "Okerridge", "Thistlewick", "Vellastra", "Morrowdeep"])
        // The wearer's own order is never changed, even when it is not by date.
        let reordered = [stop("Brackwyn", "2027-03-05"), stop("Lowmere", "2027-03-01")]
        XCTAssertEqual(TourJoin.stops(reordered, adding: [stop("Okerridge", "2027-03-02")], choice: .add).map(\.title),
                       ["Okerridge", "Brackwyn", "Lowmere"])
    }

    // MARK: - What a join writes

    private func draft(_ conversations: [ExportConversation]) throws -> TourDraft {
        try XCTUnwrap(TourDraftFlow.draft(conversations, isTrip: true, tripTo: "Fenmarrow", source: .chatGPT,
                                          calendar: calendar))
    }

    func testAPlanNotUsedAsStopsIsKeptAsADocumentOldestFirst() throws {
        let draft = try draft([plan, food])
        XCTAssertEqual(draft.stops.count, 3)
        let kept = TourDraftMaker.addition(joining: draft, conversations: [plan, food], usesDays: false,
                                           calendar: calendar, locale: Locale(identifier: "en_NZ"))
        XCTAssertTrue(kept.stops.isEmpty)
        XCTAssertEqual(kept.documents.map(\.name), ["Where to eat in Fenmarrow", "Plan from ChatGPT, March 2026"],
                       "oldest first, the plan named for where it came from")
        XCTAssertTrue(kept.documents[0].text.hasPrefix("From a ChatGPT conversation, February 2026."))
        XCTAssertTrue(kept.documents[1].text.contains("Day 1: Lowmere"), "the plan is kept whole")

        let used = TourDraftMaker.addition(joining: draft, conversations: [plan, food], usesDays: true,
                                           calendar: calendar, locale: Locale(identifier: "en_NZ"))
        XCTAssertEqual(used.stops.map(\.title), ["Day 1: Lowmere", "Day 2: Brackwyn", "Day 3: Okerridge"])
        XCTAssertEqual(used.stops.flatMap(\.documentIds), ["join-stop-1", "join-stop-2", "join-stop-3"])
        XCTAssertTrue(used.documents.allSatisfy { $0.text.hasPrefix("From a ChatGPT conversation") })
        XCTAssertTrue(used.documents.contains { $0.name == "Where to eat in Fenmarrow" })
    }

    private func newIds(_ addition: TourJoin.Addition) -> [String: String] {
        Dictionary(uniqueKeysWithValues: addition.documents.compactMap(\.id).map { ($0, "saved-" + $0) })
    }

    func testJoiningRecordsWhatItAddedAndTakingItBackRestoresTheTour() throws {
        let draft = try draft([plan, food])
        let before = TourPlan(stops: [stop("Morrowdeep"), stop("Quillhaven")], currentStopId: "Quillhaven")
        let addition = TourDraftMaker.addition(joining: draft, conversations: [plan, food], usesDays: true,
                                               calendar: calendar)
        let ids = newIds(addition)
        let joined = TourJoin.joined(before, adding: addition, newIds: ids, choice: .replace,
                                     conversations: [reference("invented-plan"), reference("invented-food")],
                                     destinationKey: "Fenmarrow", source: .chatGPT, joinId: "j1",
                                     on: date("2026-05-01T00:00:00Z"))
        XCTAssertEqual(joined.stops.map(\.title), ["Day 1: Lowmere", "Day 2: Brackwyn", "Day 3: Okerridge"])
        XCTAssertEqual(joined.stops.first?.documentIds, ["saved-join-stop-1"])
        let record = try XCTUnwrap(joined.assistantImport)
        XCTAssertEqual(record.destinations, ["fenmarrow"])
        XCTAssertEqual(record.conversations, [reference("invented-plan"), reference("invented-food")])
        let join = try XCTUnwrap(record.joins.first)
        XCTAssertEqual(join.documentIds.count, addition.documents.count)
        XCTAssertEqual(join.replacedStops?.map(\.title), ["Morrowdeep", "Quillhaven"], "kept to bring back")

        let removal = try XCTUnwrap(TourJoin.removing("j1", from: joined))
        XCTAssertEqual(removal.plan.stops, before.stops)
        XCTAssertNil(removal.plan.assistantImport, "nothing of the join is left")
        XCTAssertEqual(Set(removal.documentIds), Set(ids.values))
        XCTAssertNil(TourJoin.removing("j1", from: removal.plan))
    }

    func testKeepingTheStopsChangesNoStopAndASecondJoinIsItsOwnGroup() throws {
        let draft = try draft([plan])
        var tour = TourPlan(stops: [stop("Morrowdeep")])
        tour.assistantImport = TourImportRecord(destinations: ["fenmarrow"], conversations: [reference("invented-earlier")])
        let first = TourDraftMaker.addition(joining: draft, conversations: [plan], usesDays: false, calendar: calendar)
        tour = TourJoin.joined(tour, adding: first, newIds: newIds(first), choice: .keep,
                               conversations: [reference("invented-plan")], destinationKey: "fenmarrow",
                               source: .chatGPT, joinId: "j1", on: date("2026-05-01T00:00:00Z"))
        XCTAssertEqual(tour.stops.map(\.title), ["Morrowdeep"])
        XCTAssertEqual(tour.assistantImport?.joins.first?.stopIds, [])
        XCTAssertEqual(tour.assistantImport?.joins.first?.destinations, [], "the place was the tour's already")

        let second = TourDraftMaker.addition(joining: try self.draft([food]), conversations: [food], usesDays: false,
                                             calendar: calendar)
        tour = TourJoin.joined(tour, adding: second, newIds: newIds(second), choice: .keep,
                               conversations: [reference("invented-food")], destinationKey: "fenmarrow",
                               source: .claude, joinId: "j2", on: date("2026-05-02T00:00:00Z"))
        XCTAssertEqual(tour.assistantImport?.joins.map(\.id), ["j1", "j2"])
        let afterFirstRemoved = try XCTUnwrap(TourJoin.removing("j1", from: tour)).plan
        XCTAssertEqual(afterFirstRemoved.assistantImport?.conversations,
                       [reference("invented-earlier"), reference("invented-food")])
        XCTAssertEqual(afterFirstRemoved.assistantImport?.destinations, ["fenmarrow"])
    }

    func testAddedDaysAreTakenBackLeavingTheWearersOwnStops() throws {
        let draft = try draft([plan])
        let before = TourPlan(stops: [stop("Morrowdeep")])
        let addition = TourDraftMaker.addition(joining: draft, conversations: [plan], usesDays: true, calendar: calendar)
        let joined = TourJoin.joined(before, adding: addition, newIds: newIds(addition), choice: .add,
                                     conversations: [reference("invented-plan")], destinationKey: nil,
                                     source: .chatGPT, joinId: "j1", on: date("2026-05-01T00:00:00Z"))
        XCTAssertEqual(joined.stops.map(\.title), ["Morrowdeep", "Day 1: Lowmere", "Day 2: Brackwyn", "Day 3: Okerridge"])
        XCTAssertNil(joined.assistantImport?.joins.first?.replacedStops)
        XCTAssertEqual(try XCTUnwrap(TourJoin.removing("j1", from: joined)).plan.stops.map(\.title), ["Morrowdeep"])
    }

    /// Editing a document's text, or replacing it, saves a new copy under a new id.
    func testAnEditedDocumentIsStillTakenBackWithTheJoinThatAddedIt() throws {
        let before = TourPlan(stops: [stop("Morrowdeep")])
        let addition = TourDraftMaker.addition(joining: try draft([food]), conversations: [food], usesDays: false,
                                               calendar: calendar)
        let ids = newIds(addition)
        let joined = TourJoin.joined(before, adding: addition, newIds: ids, choice: .keep,
                                     conversations: [reference("invented-food")], destinationKey: nil,
                                     source: .chatGPT, joinId: "j1", on: date("2026-05-01T00:00:00Z"))
        let old = try XCTUnwrap(ids.values.first)

        let edited = joined.replacingDocument(old, with: "edited")
        XCTAssertFalse(try XCTUnwrap(edited.assistantImport?.joins.first).documentIds.contains(old))
        let removal = try XCTUnwrap(TourJoin.removing("j1", from: edited))
        XCTAssertEqual(Set(removal.documentIds), Set(ids.values).subtracting([old]).union(["edited"]))
        XCTAssertEqual(removal.plan, before)
    }

    func testStopsBroughtBackHoldTheEditedCopyOfTheirDocument() throws {
        var own = stop("Morrowdeep")
        own.documentIds = ["mine", "other"]
        let addition = TourDraftMaker.addition(joining: try draft([plan]), conversations: [plan], usesDays: true,
                                               calendar: calendar)
        let joined = TourJoin.joined(TourPlan(stops: [own]), adding: addition, newIds: newIds(addition), choice: .replace,
                                     conversations: [reference("invented-plan")], destinationKey: nil,
                                     source: .chatGPT, joinId: "j1", on: date("2026-05-01T00:00:00Z"))

        let edited = joined.replacingDocument("mine", with: "edited")
        let removal = try XCTUnwrap(TourJoin.removing("j1", from: edited))
        XCTAssertEqual(removal.plan.stops.map(\.documentIds), [["edited", "other"]])
        XCTAssertFalse(removal.documentIds.contains("edited"), "the wearer's own document stays")
    }

    // MARK: - The flow, over stub stores

    private final class Stores {
        var personas: [Persona]
        var documents: [String: [ProjectBundle.BundledDocument]] = [:]
        var removed: [String] = []
        init(_ personas: [Persona]) { self.personas = personas }
    }

    private func maker(_ stores: Stores) -> AssistantImportProjectMaker {
        AssistantImportProjectMaker(
            make: { bundle in
                var persona = bundle.persona
                persona.id = "made"
                stores.personas.append(persona)
                return persona
            },
            modelId: { "" }, modelAvailability: { .refused(.noModel) }, askModel: nil,
            tours: TourJoinStore(
                personas: { stores.personas },
                addDocuments: { documents, personaId in
                    stores.documents[personaId, default: []] += documents
                    return Dictionary(uniqueKeysWithValues: documents.compactMap(\.id).map { ($0, personaId + "/" + $0) })
                },
                removeDocuments: { stores.removed += $0 },
                saveTour: { plan, personaId in
                    if let index = stores.personas.firstIndex(where: { $0.id == personaId }) { stores.personas[index].tour = plan }
                }))
    }

    func testAMadeTourRemembersItsConversationsAndTheSameTripThenJoinsIt() async throws {
        let stores = Stores([])
        let maker = maker(stores)
        let made = await TourDraftFlow.make(try draft([plan]), maker: maker, conversations: [plan],
                                            destinationKey: "Fenmarrow", calendar: calendar)
        XCTAssertEqual(made.tour?.assistantImport?.destinations, ["fenmarrow"])
        XCTAssertEqual(made.tour?.assistantImport?.conversations, [reference("invented-plan")])
        XCTAssertEqual(made.tour?.assistantImport?.joins, [])

        // The same trip, exported again with one more conversation: suggested, and only the new one goes in.
        let reviewed = try draft([plan, food])
        let choices = TourJoin.choices(in: stores.personas, destinationKey: "fenmarrow", tripDates: nil, calendar: calendar)
        let suggested = try XCTUnwrap(TourJoin.suggested(in: choices))
        XCTAssertEqual(suggested.personaId, "made")
        let join = try XCTUnwrap(TourDraftFlow.joinDraft(reviewed, conversations: [plan, food], joining: suggested.plan,
                                                         isTrip: true, tripTo: "Fenmarrow", calendar: calendar))
        XCTAssertEqual(join.conversations.map(\.id), [1])
        let result = await TourDraftFlow.join(join.draft, conversations: join.conversations, into: "made",
                                              choice: .keep, destinationKey: "fenmarrow", maker: maker,
                                              now: date("2026-05-01T00:00:00Z"), calendar: calendar)
        let joined = try XCTUnwrap(result)
        XCTAssertEqual(joined.documents, 1)
        XCTAssertEqual(joined.stops, 0)
        XCTAssertEqual(stores.documents["made"]?.map(\.name), ["Where to eat in Fenmarrow"])
        XCTAssertNil(TourDraftFlow.joinDraft(reviewed, conversations: [plan, food], joining: stores.personas[0].tour!,
                                             isTrip: true, tripTo: "Fenmarrow", calendar: calendar),
                     "everything is in now")

        XCTAssertTrue(TourDraftFlow.removeJoin(joined.joinId, from: "made", store: maker.tours!))
        XCTAssertEqual(stores.removed, ["made/join-document-1"])
        XCTAssertEqual(stores.personas[0].tour?.assistantImport?.conversations, [reference("invented-plan")])
    }

    func testATourThatMayNoLongerBeJoinedIsLeftAlone() async throws {
        var received = tour("Fenmarrow")
        received.tour?.receivedOn = date("2026-05-01T00:00:00Z")
        let stores = Stores([received])
        let joined = await TourDraftFlow.join(try draft([plan]), conversations: [plan], into: received.id, choice: .keep,
                                              destinationKey: nil, maker: maker(stores), calendar: calendar)
        XCTAssertNil(joined)
        XCTAssertTrue(stores.documents.isEmpty)
    }
}
