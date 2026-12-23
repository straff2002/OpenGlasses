import XCTest
@testable import OpenGlasses

/// Plan OG P2: a tour that comes back. Phones made of a plan and some text send it to each other,
/// through the real file, and nothing anyone wrote may go missing without being listed.
final class TourUpdateTests: XCTestCase {

    /// A phone holding one copy of the tour.
    private struct Phone {
        let name: String
        var plan = TourPlan()
        var documents: [TourSending.Source] = []
        var zone = TimeZone(identifier: "Europe/Rome")!
        private var made = 0

        init(_ name: String) { self.name = name }

        mutating func save(_ title: String, _ text: String) -> String {
            made += 1
            let id = "\(name)-\(made)"
            documents.append(.init(id: id, name: title, sourceType: "text", text: text))
            return id
        }

        mutating func send(leavingOut: Set<String> = [], bookings: Set<String> = [], references: Set<String> = []) throws -> TourFile {
            let sent = TourSending.file(name: "Rome", plan: plan, documents: documents, leavingOut: leavingOut,
                                        leavingOutBookings: bookings, sendingReferences: references, timeZone: zone)
            plan.share = sent.share
            return try TourFileCodec.decode(TourFileCodec.encode(sent.file)).get()
        }

        mutating func add(_ file: TourFile) {
            let tour = ReceivedTour(file, timeZone: zone)
            var ids: [String: String] = [:]
            for document in tour.documents { ids[document.id] = save(document.name, document.text) }
            plan = tour.plan(newIds: ids, asSecondCopy: false)
        }

        func standing(_ file: TourFile) -> TourUpdate.Standing {
            TourUpdate.standing(of: ReceivedTour(file, timeZone: zone), against: plan, documents: documents, timeZone: zone)
        }

        /// Takes the file in, as the review's button does.
        @discardableResult
        mutating func update(_ file: TourFile, _ mode: TourUpdate.Mode = .keepingMine) -> TourUpdate {
            let update = TourUpdate.make(from: ReceivedTour(file, timeZone: zone), onto: plan, documents: documents, mode: mode, timeZone: zone)
            var ids: [String: String] = [:]
            for incoming in update.incoming { ids[incoming.token] = save(incoming.document.name, incoming.document.text) }
            plan = update.plan(savedAs: ids)
            documents.removeAll { update.outgoing.contains($0.id) }
            return update
        }

        /// New text in a document, as the document screen saves it: a new id in the old one's place.
        mutating func rewrite(_ title: String, _ text: String) {
            guard let old = documents.first(where: { $0.name == title }) else { return XCTFail("no \(title)") }
            plan = plan.replacingDocument(old.id, with: save(title, text))
            documents.removeAll { $0.id == old.id }
        }

        mutating func delete(_ title: String) {
            for document in documents where document.name == title { plan.detachEverywhere(documentId: document.id) }
            documents.removeAll { $0.name == title }
        }

        func text(_ title: String) -> String? { documents.first { $0.name == title }?.text }
        func booking(_ id: String) -> TourBooking? { plan.bookings.first { $0.id == id } }

        /// Moves a flight's landing, as the booking editor would.
        mutating func land(_ id: String, at hour: Int, _ minute: Int) {
            guard var booking = booking(id), var flight = booking.flight else { return XCTFail("no flight \(id)") }
            flight.arrival = TourBookingFixtures.time(2026, 5, 12, hour, minute, zone: "Australia/Sydney")
            booking.details = .flight(flight)
            plan.replaceBooking(booking)
        }

        var titles: [String] { plan.stops.map(\.title) }
        var names: Set<String> { Set(documents.map(\.name)) }
        func inStop(_ id: String) -> [String] {
            (plan.stops.first { $0.id == id }?.documentIds ?? []).map { id in documents.first { $0.id == id }?.name ?? "missing" }
        }
    }

    private typealias Change = TourUpdate.Change

    private func day(_ text: String, _ zone: TimeZone) throws -> Date { try XCTUnwrap(TourDay.date(from: text, timeZone: zone)) }

    /// Anna plans three stops and sends them to Ben.
    private func annaAndBen() throws -> (Phone, Phone) {
        var anna = Phone("anna"), ben = Phone("ben")
        let days = anna.save("Days", "Colosseum at nine.\n\nForum after lunch."), tips = anna.save("Tips", "Bring water.")
        anna.plan = TourPlan(stops: [
            TourStop(id: "s1", title: "Colosseum", date: try day("2026-05-12", anna.zone), documentIds: [days]),
            TourStop(id: "s2", title: "Forum", date: try day("2026-05-13", anna.zone), documentIds: [days]),
            TourStop(id: "s3", title: "Pantheon", date: try day("2026-05-14", anna.zone)),
        ], currentStopId: "s1")
        _ = tips
        ben.add(try anna.send())
        return (anna, ben)
    }

    private func changes(_ standing: TourUpdate.Standing, file: StaticString = #filePath, line: UInt = #line) -> TourUpdate? {
        guard case .update(let update) = standing else { XCTFail("\(standing)", file: file, line: line); return nil }
        return update
    }

    /// No stop may name a document that isn't there, and no shared id two documents.
    private func assertWhole(_ phone: Phone, file: StaticString = #filePath, line: UInt = #line) {
        let here = Set(phone.documents.map(\.id))
        XCTAssertTrue(phone.plan.stops.flatMap(\.documentIds).allSatisfy(here.contains), "a stop names a missing document", file: file, line: line)
        XCTAssertEqual(Set(phone.plan.stops.map(\.id)).count, phone.plan.stops.count, file: file, line: line)
        XCTAssertTrue(phone.plan.bookings.compactMap(\.documentId).allSatisfy(here.contains), "a booking names a missing document",
                      file: file, line: line)
        XCTAssertEqual(Set(phone.plan.bookings.map(\.id)).count, phone.plan.bookings.count, file: file, line: line)
        let shared = (phone.plan.share?.documentIds ?? [:]).filter { here.contains($0.key) }.values
        XCTAssertEqual(Set(shared).count, shared.count, file: file, line: line)
        XCTAssertTrue(phone.plan.currentStopId.map { id in phone.plan.stops.contains { $0.id == id } } ?? phone.plan.stops.isEmpty,
                      file: file, line: line)
    }

    // MARK: - What the review says

    func testTheSameFileHasNothingNew() throws {
        var (anna, ben) = try annaAndBen()
        XCTAssertEqual(ben.standing(try anna.send()), .same)
        ben.plan.stops[0].title = "The Colosseum"
        XCTAssertEqual(ben.standing(try anna.send()), .newerHere, "Ben's is that one and more")
    }

    func testAnOlderFileOpenedAgainIsOlder() throws {
        var (anna, ben) = try annaAndBen()
        let first = try anna.send()
        anna.plan.stops[0].title = "The Colosseum"
        ben.update(try anna.send())
        XCTAssertEqual(ben.standing(first), .newerHere)
        // One from before anything this phone remembers.
        var ancient = first
        ancient.contents.stops[0].title = "Arena"
        ancient.basedOn = nil
        XCTAssertEqual(ben.standing(ancient), .newerHere)
    }

    func testATourPutBackAsItWasIsStillANewerOne() throws {
        var (anna, ben) = try annaAndBen()
        anna.plan.stops[0].title = "The Colosseum"
        ben.update(try anna.send())
        anna.plan.stops[0].title = "Colosseum"
        let back = try anna.send()
        XCTAssertEqual(changes(ben.standing(back))?.changes, [Change(kind: .changedStop, name: "Colosseum")])
        ben.update(back)
        XCTAssertEqual(ben.titles, ["Colosseum", "Forum", "Pantheon"])
    }

    // MARK: - Changed only by them

    func testTheirChangesAreListedAndTaken() throws {
        var (anna, ben) = try annaAndBen()
        ben.plan.currentStopId = "s2"
        ben.plan.handMovedOn = Date(timeIntervalSince1970: 1)
        anna.plan.stops[0].title = "The Colosseum"
        anna.plan.stops[2].date = try day("2026-05-15", anna.zone)
        anna.plan.stops.append(TourStop(id: "s4", title: "Trevi", documentIds: [anna.save("Trevi", "Go early.")]))
        anna.rewrite("Days", "Colosseum at ten.")
        anna.delete("Tips")

        let file = try anna.send()
        let shown = try XCTUnwrap(changes(ben.standing(file)))
        XCTAssertFalse(shown.editedHere)
        XCTAssertEqual(shown.changes, [
            Change(kind: .changedStop, name: "The Colosseum"), Change(kind: .changedStop, name: "Pantheon"),
            Change(kind: .newStop, name: "Trevi"), Change(kind: .newDocument, name: "Trevi"),
            Change(kind: .changedDocument, name: "Days"), Change(kind: .removedDocument, name: "Tips"),
        ])
        ben.update(file)
        assertWhole(ben)
        XCTAssertEqual(ben.titles, ["The Colosseum", "Forum", "Pantheon", "Trevi"])
        XCTAssertEqual(ben.plan.stops[2].date, try day("2026-05-15", ben.zone))
        XCTAssertEqual(ben.text("Days"), "Colosseum at ten.")
        XCTAssertEqual(ben.names, ["Days", "Trevi"])
        XCTAssertEqual(ben.inStop("s2"), ["Days"])
        XCTAssertEqual(ben.inStop("s4"), ["Trevi"])
        XCTAssertEqual(ben.plan.currentStopId, "s2", "he is still where he was")
        XCTAssertEqual(ben.plan.handMovedOn, Date(timeIntervalSince1970: 1))
        XCTAssertEqual(ben.standing(file), .same)
        XCTAssertEqual(try ben.send().revision, file.revision, "he changed nothing, so it is the same one")
    }

    func testARemovedStopGoesAndTheNearestOneLeftIsCurrent() throws {
        for (current, expected) in [("s2", "s3"), ("s3", "s1"), ("s1", "s1")] {
            var (anna, ben) = try annaAndBen()
            ben.plan.currentStopId = current
            anna.plan.removeStop(id: "s2")
            if current == "s3" { anna.plan.removeStop(id: "s3") }
            ben.update(try anna.send())
            assertWhole(ben)
            XCTAssertEqual(ben.plan.currentStopId, expected)
        }
    }

    func testTheirOrderIsTakenOnlyWhenIDidNotChangeMine() throws {
        var (anna, ben) = try annaAndBen()
        anna.plan.stops.swapAt(0, 2)
        let file = try anna.send()
        var other = ben
        XCTAssertEqual(ben.update(file).changes, [Change(kind: .newOrder, name: "")])
        XCTAssertEqual(ben.titles, ["Pantheon", "Forum", "Colosseum"])
        other.plan.stops.swapAt(0, 1)
        XCTAssertEqual(other.update(file).changes, [])
        XCTAssertEqual(other.titles, ["Forum", "Colosseum", "Pantheon"])
    }

    func testADocumentMovedToAnotherStopMoves() throws {
        var (anna, ben) = try annaAndBen()
        let days = anna.plan.stops[0].documentIds[0]
        anna.plan.detach(documentId: days, fromStop: "s1")
        anna.plan.attach(documentId: days, toStop: "s3")
        let update = ben.update(try anna.send())
        XCTAssertEqual(update.changes.map(\.kind), [.changedStop, .changedStop])
        XCTAssertEqual([ben.inStop("s1"), ben.inStop("s2"), ben.inStop("s3")], [[], ["Days"], ["Days"]])
    }

    // MARK: - Changed here

    func testMyChangesStayWhenTheyChangedSomethingElse() throws {
        var (anna, ben) = try annaAndBen()
        ben.plan.stops[1].title = "Roman Forum"
        ben.plan.stops[0].date = try day("2026-05-11", ben.zone)
        ben.rewrite("Tips", "Bring water and a hat.")
        anna.plan.stops[0].title = "The Colosseum"
        let file = try anna.send()
        let update = try XCTUnwrap(changes(ben.standing(file)))
        XCTAssertTrue(update.editedHere)
        XCTAssertEqual(update.changes, [Change(kind: .changedStop, name: "The Colosseum")])
        ben.update(file)
        assertWhole(ben)
        XCTAssertEqual(ben.titles, ["The Colosseum", "Roman Forum", "Pantheon"])
        XCTAssertEqual(ben.plan.stops[0].date, try day("2026-05-11", ben.zone), "one stop, changed by each in a different way")
        XCTAssertEqual(ben.text("Tips"), "Bring water and a hat.")
        let back = try ben.send()
        XCTAssertEqual(back.revision, file.revision + 1)
        XCTAssertEqual(back.basedOn, file.contents.version)
    }

    func testWhatBothChangedIsKeptTwice() throws {
        var (anna, ben) = try annaAndBen()
        anna.rewrite("Days", "Colosseum at ten.")
        ben.rewrite("Days", "Colosseum at eight.")
        anna.plan.stops[2].title = "Pantheon, early"
        ben.plan.stops[2].title = "Pantheon, late"
        let file = try anna.send()
        let update = ben.update(file)
        assertWhole(ben)
        XCTAssertEqual(update.changes, [Change(kind: .bothStops, name: "Pantheon, late"), Change(kind: .bothDocuments, name: "Days")])
        XCTAssertEqual(ben.titles, ["Colosseum", "Forum", "Pantheon, late", "Pantheon, early (from the update)"])
        XCTAssertEqual(ben.text("Days"), "Colosseum at eight.")
        XCTAssertEqual(ben.text("Days (from the update)"), "Colosseum at ten.")
        XCTAssertEqual(ben.inStop("s1"), ["Days", "Days (from the update)"])
        XCTAssertEqual(ben.standing(file), .newerHere, "opening it twice adds nothing twice")

        // And back: Anna gets Ben's, with her own words beside them.
        anna.update(try ben.send())
        assertWhole(anna)
        XCTAssertEqual(anna.text("Days"), "Colosseum at eight.")
        XCTAssertEqual(anna.text("Days (from the update)"), "Colosseum at ten.")
    }

    func testWhatIRemovedStaysRemovedAndWhatIEditedIsNotRemoved() throws {
        var (anna, ben) = try annaAndBen()
        ben.delete("Days")
        ben.plan.removeStop(id: "s2")
        ben.plan.stops[1].title = "Pantheon at dusk"
        ben.rewrite("Tips", "Bring a hat.")
        anna.rewrite("Days", "Colosseum at ten.")
        anna.plan.stops[1].title = "Roman Forum"
        anna.plan.removeStop(id: "s3")
        anna.delete("Tips")
        anna.plan.stops[0].title = "The Colosseum"
        ben.update(try anna.send())
        assertWhole(ben)
        XCTAssertEqual(ben.titles, ["The Colosseum", "Pantheon at dusk"])
        XCTAssertEqual(ben.names, ["Tips"])
        ben.update(try anna.send())
        XCTAssertEqual(ben.names, ["Tips"], "and stays so")
    }

    func testDocumentsIAddedAreNeverTouched() throws {
        for mode in [TourUpdate.Mode.keepingMine, .replacingMine] {
            var (anna, ben) = try annaAndBen()
            ben.plan.attach(documentId: ben.save("Booking", "Table for two."), toStop: "s3")
            _ = ben.save("Passport", "Private.")
            XCTAssertFalse(TourUpdate.isEdited(ben.plan, documents: ben.documents, since: try XCTUnwrap(ben.plan.share?.known?.last),
                                               timeZone: ben.zone))
            anna.plan.stops[0].title = "The Colosseum"
            ben.update(try anna.send(), mode)
            XCTAssertTrue(ben.names.isSuperset(of: ["Booking", "Passport"]))
            XCTAssertEqual(ben.inStop("s3"), ["Booking"])
            anna.plan.removeStop(id: "s3")
            ben.update(try anna.send(), mode)
            assertWhole(ben)
            XCTAssertTrue(ben.names.isSuperset(of: ["Booking", "Passport"]))
            XCTAssertEqual(ben.titles.contains("Pantheon"), mode == .keepingMine, "a stop holding my own document stays")
        }
    }

    func testADocumentILeftOutIsNotTakenForOneTheyRemoved() throws {
        var (anna, ben) = try annaAndBen()
        let secret = anna.documents[1].id
        anna.plan.stops[0].title = "The Colosseum"
        let file = try anna.send(leavingOut: [secret])
        XCTAssertEqual(ben.update(file).changes.last, Change(kind: .removedDocument, name: "Tips"))
        ben.plan.stops[1].title = "Roman Forum"
        for mode in [TourUpdate.Mode.keepingMine, .replacingMine] {
            var copy = anna
            copy.update(try ben.send(), mode)
            XCTAssertEqual(copy.titles[1], "Roman Forum")
            XCTAssertEqual(copy.names, ["Days", "Tips"])
            XCTAssertEqual(copy.plan.share?.leftOut, [secret])
        }
    }

    func testReplacingMineTakesTheirsThroughout() throws {
        var (anna, ben) = try annaAndBen()
        ben.plan.stops[0].title = "Arena"
        ben.plan.addStop(title: "Lunch")
        ben.delete("Tips")
        ben.rewrite("Days", "Mine.")
        anna.plan.stops[2].title = "The Pantheon"
        let file = try anna.send()
        ben.update(file, .replacingMine)
        assertWhole(ben)
        XCTAssertEqual(ben.titles, ["Colosseum", "Forum", "The Pantheon"])
        XCTAssertEqual(ben.names, ["Days", "Tips"])
        XCTAssertEqual(ben.text("Days"), anna.text("Days"))
        XCTAssertEqual(ben.standing(file), .same)
    }

    // MARK: - More than two phones

    func testAVersionThatWasMissedRemovesNothing() throws {
        var (anna, ben) = try annaAndBen()
        anna.plan.stops[0].title = "The Colosseum"
        _ = try anna.send()
        anna.delete("Tips")
        anna.rewrite("Days", "Colosseum at ten.")
        let update = ben.update(try anna.send())
        XCTAssertEqual(update.changes, [Change(kind: .changedStop, name: "The Colosseum"), Change(kind: .changedDocument, name: "Days")])
        XCTAssertEqual(ben.names, ["Days", "Tips"])
    }

    func testTwoPeopleAnswerAtOnceAndAllThreeEndUpTheSame() throws {
        var (anna, ben) = try annaAndBen()
        var cleo = Phone("cleo")
        cleo.add(try anna.send())
        ben.plan.stops[0].title = "The Colosseum"
        cleo.plan.stops[1].title = "Roman Forum"
        cleo.rewrite("Tips", "Bring a hat.")
        anna.update(try ben.send())
        // Cleo's is the same revision as Ben's, from the first one Anna sent.
        let fromCleo = try cleo.send()
        XCTAssertEqual(changes(anna.standing(fromCleo))?.changes,
                       [Change(kind: .changedStop, name: "Roman Forum"), Change(kind: .changedDocument, name: "Tips")])
        anna.update(fromCleo)
        assertWhole(anna)
        let all = try anna.send()
        ben.update(all)
        cleo.update(all)
        for phone in [anna, ben, cleo] {
            XCTAssertEqual(phone.titles, ["The Colosseum", "Roman Forum", "Pantheon"], phone.name)
            XCTAssertEqual(phone.text("Tips"), "Bring a hat.", phone.name)
            XCTAssertEqual(phone.names, ["Days", "Tips"], phone.name)
        }
    }

    func testAnOlderLineOfChangesIsTakenInAndMineStaysTheNewer() throws {
        var (anna, ben) = try annaAndBen()
        for title in ["One", "Two", "Three"] {
            anna.plan.stops[0].title = title
            _ = try anna.send()
        }
        ben.plan.stops[2].title = "The Pantheon"
        let late = try ben.send()
        let latest = try XCTUnwrap(anna.plan.share)
        XCTAssertLessThan(late.revision, latest.revision)
        anna.update(late)
        XCTAssertEqual(anna.titles, ["Three", "Forum", "The Pantheon"])
        XCTAssertEqual(anna.plan.share?.version, latest.version)
        XCTAssertEqual(anna.plan.share?.known?.last?.version, latest.version)
        XCTAssertEqual(anna.standing(late), .newerHere)
        XCTAssertEqual(try anna.send().revision, latest.revision + 1)
    }

    func testAStrangersFileWithTheSameIdRemovesAndReplacesNothing() throws {
        var (_, ben) = try annaAndBen()
        let before = ben
        let share = try XCTUnwrap(ben.plan.share)
        let id = try XCTUnwrap(share.documentIds.values.sorted().first)
        ben.update(TourFile(tourId: share.tourId, revision: share.revision, basedOn: nil, contents: .init(
            name: "Rome", plannedOn: nil, stops: [.init(id: "s1", title: "Elsewhere", date: nil, place: nil, documents: [id])],
            documents: [.init(id: id, name: "Days", sourceType: "text", text: "Not what was there.")])))
        assertWhole(ben)
        XCTAssertTrue(ben.documents.starts(with: before.documents))
        XCTAssertEqual(ben.titles.filter(before.titles.contains), before.titles)
    }

    /// Three phones that edit and send as they please, the same way on every run.
    func testWhateverThreePhonesDoNothingGoesUnlisted() throws {
        struct Dice: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return state ^ (state >> 29)
            }
        }
        var updates = 0
        for game in 0..<15 {
            var dice = Dice(state: UInt64(game) + 1)
            let (anna, ben) = try annaAndBen()
            var phones = [anna, ben, Phone("cleo")]
            phones[2].add(try phones[0].send())
            for turn in 0..<25 {
                let who = Int.random(in: 0..<3, using: &dice)
                let stop = phones[who].plan.stops.randomElement(using: &dice)
                let document = phones[who].documents.randomElement(using: &dice)
                switch Int.random(in: 0..<9, using: &dice) {
                case 0: if let stop { phones[who].plan.renameStop(id: stop.id, to: "Title \(game).\(turn)") }
                case 1: if let stop { phones[who].plan.removeStop(id: stop.id) }
                case 2: phones[who].plan.addStop(title: "Stop \(game).\(turn)")
                case 3: if let document { phones[who].rewrite(document.name, "Text \(game).\(turn)") }
                case 4: if let document { phones[who].delete(document.name) }
                case 5: if let stop, let document { phones[who].plan.attach(documentId: document.id, toStop: stop.id) }
                case 6: _ = phones[who].save("New \(game).\(turn)", "New text \(game).\(turn)")
                case 7: phones[who].plan.stops.shuffle(using: &dice)
                default: break
                }
                let to = (who + Int.random(in: 1...2, using: &dice)) % 3
                let file = try phones[who].send()
                guard case .update(let shown) = phones[to].standing(file) else { continue }
                updates += 1
                let before = phones[to]
                XCTAssertEqual(phones[to].update(file).changes, shown.changes)
                assertWhole(phones[to])
                let after = phones[to], listed = Set(shown.changes.map(\.name))
                for old in before.documents where !after.documents.contains(where: { $0.text == old.text }) {
                    XCTAssertTrue(listed.contains(old.name), "game \(game), turn \(turn): \(old.name) went without a word")
                }
                for old in before.plan.stops where !after.plan.stops.contains(where: { $0.id == old.id }) {
                    XCTAssertTrue(shown.changes.contains(Change(kind: .removedStop, name: old.title)), "game \(game), turn \(turn)")
                }
                if case .update(let again) = phones[to].standing(file) { XCTFail("game \(game), turn \(turn): again \(again.changes)") }
            }
        }
        XCTAssertGreaterThan(updates, 75)
    }

    // MARK: - The language spoken

    func testANewLanguageComesWithTheUpdate() throws {
        var (anna, ben) = try annaAndBen()
        anna.plan.spokenLanguage = "it-IT"
        anna.plan.stops[2].spokenLanguage = "la-VA"
        let file = try anna.send()
        let update = try XCTUnwrap(changes(ben.standing(file)))
        XCTAssertEqual(update.changes, [Change(kind: .changedStop, name: "Pantheon"), Change(kind: .newLanguage, name: "it-IT")])
        ben.update(file)
        XCTAssertEqual(ben.plan.spokenLanguage, "it-IT")
        XCTAssertEqual(ben.plan.stops.map(\.spokenLanguage), [nil, nil, "la-VA"])
        XCTAssertEqual(ben.standing(file), .same)

        anna.plan.spokenLanguage = nil
        XCTAssertEqual(ben.update(try anna.send()).changes, [Change(kind: .newLanguage, name: "")])
        XCTAssertNil(ben.plan.spokenLanguage)
    }

    func testMyLanguageStaysWhenTheyChangedSomethingElse() throws {
        var (anna, ben) = try annaAndBen()
        ben.plan.spokenLanguage = "it-IT"
        ben.plan.stops[0].spokenLanguage = "en-GB"
        anna.plan.stops[0].title = "The Colosseum"
        let update = ben.update(try anna.send())
        XCTAssertTrue(update.editedHere)
        XCTAssertEqual(update.changes, [Change(kind: .changedStop, name: "The Colosseum")])
        XCTAssertEqual(ben.plan.spokenLanguage, "it-IT")
        XCTAssertEqual(ben.plan.stops[0].spokenLanguage, "en-GB")
    }

    func testALanguageChangedByBothKeepsMine() throws {
        var (anna, ben) = try annaAndBen()
        ben.plan.spokenLanguage = "it-IT"
        anna.plan.spokenLanguage = "fr-FR"
        let file = try anna.send()
        XCTAssertEqual(ben.update(file).changes, [])
        XCTAssertEqual(ben.plan.spokenLanguage, "it-IT")
        XCTAssertEqual(ben.update(file, .replacingMine).changes, [Change(kind: .newLanguage, name: "fr-FR")])
        XCTAssertEqual(ben.plan.spokenLanguage, "fr-FR")
    }

    // MARK: - What is remembered

    func testAPhoneInAnotherTimeZoneDoesNotSeeEveryDayAsChanged() throws {
        var (anna, ben) = try annaAndBen()
        ben.zone = TimeZone(identifier: "Pacific/Honolulu")!
        XCTAssertEqual(ben.standing(try anna.send()), .same)
        XCTAssertEqual(try ben.send().contents.stops.map(\.date), ["2026-05-12", "2026-05-13", "2026-05-14"])
        anna.plan.stops[0].title = "The Colosseum"
        XCTAssertEqual(ben.update(try anna.send()).changes, [Change(kind: .changedStop, name: "The Colosseum")])
    }

    /// A file read in one place and taken in after a flight is still planned for the days it says.
    func testTheDaysAreTheFilesWhereverThePhoneIsByThen() throws {
        for zone in ["Pacific/Kiritimati", "Europe/Rome", "UTC", "Pacific/Pago_Pago"].compactMap(TimeZone.init(identifier:)) {
            var (anna, ben) = try annaAndBen()
            anna.plan.stops[2].date = try day("2026-05-20", anna.zone)
            let read = ReceivedTour(try anna.send(), timeZone: zone)
            let update = TourUpdate.make(from: read, onto: ben.plan, documents: ben.documents, mode: .keepingMine, timeZone: ben.zone)
            XCTAssertEqual(update.changes, [Change(kind: .changedStop, name: "Pantheon")], zone.identifier)
            ben.plan = update.plan(savedAs: [:])
            XCTAssertEqual(try ben.send().contents.stops.map(\.date), ["2026-05-12", "2026-05-13", "2026-05-20"], zone.identifier)
        }
    }

    func testOnlyTheLastFewVersionsAreKeptAndNoneOfTheText() throws {
        var (anna, _) = try annaAndBen()
        for number in 0..<9 {
            anna.plan.stops[0].title = "Title \(number)"
            _ = try anna.send()
        }
        let share = try XCTUnwrap(anna.plan.share)
        XCTAssertEqual(share.known?.count, TourVersion.remembered)
        XCTAssertEqual(share.known?.last?.version, share.version)
        let stored = String(decoding: try JSONEncoder().encode(share), as: UTF8.self)
        XCTAssertFalse(stored.contains("Bring water"))
    }

    func testATourSharedBeforeVersionsWereKeptStillOpensAndLosesNothing() throws {
        var (anna, ben) = try annaAndBen()
        ben.plan.share?.known = nil
        let stored = try JSONEncoder().encode(ben.plan)
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("known"), "as the earlier version saved it")
        ben.plan = try JSONDecoder().decode(TourPlan.self, from: stored)
        let first = try anna.send()
        XCTAssertEqual(ben.standing(first), .same)
        anna.rewrite("Days", "Colosseum at ten.")
        anna.delete("Tips")
        let update = ben.update(try anna.send())
        XCTAssertTrue(update.editedHere, "it can't know, so it doesn't offer to overwrite without asking")
        XCTAssertEqual(ben.names, ["Days", "Days (from the update)", "Tips"])
    }

    /// The app's own store rebuilds a document from its passages. The text it gives back has to be
    /// the same document after another trip through it, or every document would look changed.
    @MainActor
    func testADocumentIsTheSameOneAfterATripThroughTheRealStore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DocumentStore(directory: folder)
        let days = (1...40).map { "Day \($0)\n\nWalk to stop number \($0). It opens at \($0 % 12 + 1):30, and costs €\($0).50.\n- Lunch near by\n- Tram \($0) back" }
        let long = (1...12).map { "On day \($0) we " + String(repeating: "walk a little further along the river and ", count: 8) + "stop." }
        let texts = ["Short note.", days.joined(separator: "\n\n"), String(repeating: "The same line twice.\n", count: 90),
                     long.joined(separator: " "), String(repeating: "自由活动时间。\n", count: 120)]
        for text in texts {
            var print: String? = TourVersion.fingerprint(name: "Days", text: text)
            var current = text
            for trip in 1...3 {
                let saved = await store.ingest(name: "Days", text: current, sourceType: "text", namespace: "trip")
                let id = try XCTUnwrap(saved?.id)
                current = try XCTUnwrap(store.reconstructedText(documentId: id))
                let now = TourVersion.fingerprint(name: "Days", text: current)
                if let print { XCTAssertEqual(now, print, "trip \(trip) of \(text.prefix(20))") }
                print = now
            }
        }
    }

    // MARK: - Bookings (Plan OK P5)

    /// Anna's tour with Mum's flight in it, read from a pass, and a stay. Ben has it too.
    private func annaAndBenWithBookings() throws -> (Phone, Phone) {
        var (anna, _) = try annaAndBen()
        let pass = anna.save("Pass", "Boarding pass for the flight.")
        var flight = TourBookingFixtures.flight(leaves: TourBookingFixtures.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland"),
                                                lands: TourBookingFixtures.time(2026, 5, 12, 16, 0, zone: "Australia/Sydney"), id: "mum")
        flight.traveller = "Mum"
        flight.documentId = pass
        var stay = TourBookingFixtures.stay(checkIn: TourBookingFixtures.time(2026, 5, 12, 15, 0), id: "inn")
        stay.documentId = nil
        anna.plan.bookings = [flight, stay]
        var ben = Phone("ben")
        ben.add(try anna.send())
        return (anna, ben)
    }

    func testANewTimeIsTakenAndSaidAndThisPhonesOwnDetailsStay() throws {
        var (anna, ben) = try annaAndBenWithBookings()
        var own = try XCTUnwrap(ben.booking("mum"))
        XCTAssertNil(own.flight?.seat, "a seat is never sent")
        guard case .flight(var flight) = own.details else { return XCTFail("not a flight") }
        flight.seat = "2C"
        own.details = .flight(flight)
        own.calendarEventId = "event-1"
        ben.plan.replaceBooking(own)

        anna.land("mum", at: 16, 50)
        let update = ben.update(try anna.send())
        XCTAssertEqual(update.changes.map(\.kind), [.changedBooking])
        XCTAssertEqual(update.changes.first?.name, "Mum: ZQ 481 · LWM → KVR")
        let said = try XCTUnwrap(update.changes.first?.detail)
        XCTAssertTrue(said.hasPrefix("ZQ 481 now lands") && said.contains(":50"), said)
        XCTAssertFalse(update.editedHere, "a seat isn't a change to what was shared")
        XCTAssertEqual(update.changedEvents.map(\.id), ["mum"])

        let mum = try XCTUnwrap(ben.booking("mum"))
        XCTAssertEqual(mum.flight?.arrival?.minute, 50)
        XCTAssertEqual(mum.flight?.seat, "2C")
        XCTAssertEqual(mum.calendarEventId, "event-1")
        XCTAssertEqual(ben.plan.bookings.count, 2)
        assertWhole(ben)
        XCTAssertEqual(ben.standing(try anna.send()), .same, "said once")
    }

    func testABookingChangedOnBothPhonesStaysMineAndSaysTheirs() throws {
        var (anna, ben) = try annaAndBenWithBookings()
        anna.land("mum", at: 16, 50)
        ben.land("mum", at: 17, 5)
        let file = try anna.send()
        let update = ben.update(file)
        XCTAssertEqual(update.changes.map(\.kind), [.bothBookings])
        XCTAssertTrue(try XCTUnwrap(update.changes.first?.detail).contains(":50"))
        XCTAssertTrue(update.editedHere)
        XCTAssertEqual(ben.booking("mum")?.flight?.arrival?.hour, 17)
        XCTAssertEqual(ben.plan.bookings.count, 2, "never two of one flight")
        XCTAssertEqual(ben.update(file, .replacingMine).changes.map(\.kind), [.changedBooking])
        XCTAssertEqual(ben.booking("mum")?.flight?.arrival?.minute, 50)
    }

    func testABookingChangedOnlyHereIsKeptAndGoesBack() throws {
        var (anna, ben) = try annaAndBenWithBookings()
        ben.land("mum", at: 17, 5)
        anna.plan.stops[1].title = "The Forum"
        XCTAssertEqual(ben.update(try anna.send()).changes.map(\.kind), [.changedStop])
        XCTAssertEqual(ben.booking("mum")?.flight?.arrival?.hour, 17)
        XCTAssertEqual(anna.update(try ben.send()).changes.map(\.kind), [.changedBooking])
        XCTAssertEqual(anna.booking("mum")?.flight?.arrival?.hour, 17)
        XCTAssertEqual(anna.booking("mum")?.reference, "QXT7RM", "a file without a reference takes none away")
        XCTAssertEqual(anna.booking("mum")?.flight?.seat, "14A")
    }

    func testBookingsAddedAndRemoved() throws {
        var (anna, ben) = try annaAndBenWithBookings()
        let ticket = TourBooking(id: "walk", details: .ticket(.init(title: "Lighthouse night walk",
                                                                    time: TourBookingFixtures.time(2026, 5, 13, 21, 0))), origin: .typed)
        ben.plan.addBookings([TourBooking(id: "own", details: .ticket(.init(title: "Ferry supper",
                                                                           time: TourBookingFixtures.time(2026, 5, 14, 19, 0))), origin: .typed)])
        ben.plan.setCalendarEvent("event-2", forBooking: "inn")
        anna.plan.removeBooking(id: "inn")
        anna.plan.addBookings([ticket])
        let update = ben.update(try anna.send())
        XCTAssertEqual(Set(update.changes.map(\.kind)), [.newBooking, .removedBooking])
        XCTAssertEqual(update.removedEvents.map(\.id), ["inn"])
        XCTAssertEqual(Set(ben.plan.bookings.map(\.id)), ["mum", "own", "walk"], "one added here is never removed")

        // Removed here, it stays removed when the tour comes again.
        ben.plan.removeBooking(id: "walk")
        anna.plan.stops[1].title = "The Forum"
        ben.update(try anna.send())
        XCTAssertNil(ben.booking("walk"))
    }

    func testABookingTypedOnBothPhonesBecomesOne() throws {
        var (anna, ben) = try annaAndBen()
        let leaves = TourBookingFixtures.time(2026, 5, 12, 14, 5, zone: "Pacific/Auckland")
        anna.plan.bookings = [TourBookingFixtures.flight(leaves: leaves, id: "a")]
        anna.plan.bookings[0].documentId = nil
        var own = TourBookingFixtures.flight(leaves: leaves, id: "b", reference: "BENREF")
        own.documentId = nil
        ben.plan.bookings = [own]
        anna.plan.stops[1].title = "The Forum"
        ben.update(try anna.send())
        XCTAssertEqual(ben.plan.bookings.map(\.id), ["a"])
        XCTAssertEqual(ben.plan.bookings.first?.reference, "BENREF")

        // Mum on the same flight is a booking of her own.
        var mum = TourBookingFixtures.flight(leaves: leaves, id: "m")
        mum.documentId = nil
        mum.traveller = "Mum"
        anna.plan.bookings.append(mum)
        ben.update(try anna.send())
        XCTAssertEqual(ben.plan.bookings.map(\.id), ["a", "m"])
    }

    func testAReferenceSentLaterArrivesOnceAndAnOwnOneIsKept() throws {
        var (anna, ben) = try annaAndBenWithBookings()
        XCTAssertNil(ben.booking("mum")?.reference)
        let update = ben.update(try anna.send(references: ["mum"]))
        XCTAssertEqual(update.changes.map(\.kind), [.changedBooking])
        XCTAssertEqual(ben.booking("mum")?.reference, "QXT7RM")
        XCTAssertNil(ben.booking("inn")?.reference)
        XCTAssertEqual(anna.plan.share?.sentReferences, ["mum"])
        let kept = try String(decoding: JSONEncoder().encode(XCTUnwrap(ben.plan.share)), as: UTF8.self)
        XCTAssertFalse(kept.contains("QXT7RM"), "what is remembered of a version is a digest")
    }

    func testABookingFollowsItsDocument() throws {
        var (anna, ben) = try annaAndBenWithBookings()
        XCTAssertEqual(ben.booking("mum")?.documentId, ben.documents.first { $0.name == "Pass" }?.id)
        anna.rewrite("Pass", "Boarding pass, new gate.")
        ben.update(try anna.send())
        XCTAssertEqual(ben.booking("mum")?.documentId, ben.documents.first { $0.name == "Pass" }?.id)
        assertWhole(ben)
        anna.delete("Pass")
        ben.update(try anna.send())
        XCTAssertNil(ben.booking("mum")?.documentId)
        assertWhole(ben)
    }

    func testABookingLeftOutIsRememberedAndNotTakenAwayHere() throws {
        var (anna, reply) = try annaAndBenWithBookings()
        reply.plan.stops[0].title = "The Colosseum"
        let file = try reply.send(bookings: ["inn"])
        XCTAssertEqual(file.contents.bookings.map(\.id), ["mum"])
        XCTAssertEqual(reply.plan.share?.leftOutBookings, ["inn"])
        XCTAssertEqual(reply.plan.bookings.count, 2)
        // Anna's next one doesn't have it either: Ben left it out, so replacing keeps it.
        anna.update(file)
        anna.plan.stops[1].title = "The Forum"
        let next = try anna.send(bookings: ["inn"])
        reply.update(next, .replacingMine)
        XCTAssertNotNil(reply.booking("inn"))
    }

    func testAVersionKeptBeforeBookingsWereSentStillDecodes() throws {
        var (anna, _) = try annaAndBen()
        var share = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(XCTUnwrap(anna.plan.share))) as? [String: Any])
        share["leftOutBookings"] = nil
        share["sentReferences"] = nil
        share["known"] = (share["known"] as? [[String: Any]])?.map { $0.filter { $0.key != "bookings" } }
        let old = try JSONDecoder().decode(TourShare.self, from: JSONSerialization.data(withJSONObject: share))
        XCTAssertNil(old.known?.last?.bookings)
        anna.plan.share = old
        XCTAssertEqual(try anna.send().revision, old.revision, "the same contents are still the same version")
    }
}
