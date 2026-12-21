import XCTest
import CryptoKit
@testable import OpenGlasses

/// Plan NV P1: the edits the setup screens make, a new tour, and when the Home card shows. Pure.
final class TourSetupTests: XCTestCase {

    private func plan(_ titles: String...) -> TourPlan {
        var plan = TourPlan()
        for title in titles { plan.addStop(title: title) }
        return plan
    }

    // MARK: - Stops

    func testTheFirstStopAddedIsCurrentAndLaterOnesAreNot() {
        var plan = TourPlan()
        let first = plan.addStop(title: "Vatican")
        let second = plan.addStop(title: "Forum")
        XCTAssertEqual(plan.currentStop?.id, first)
        XCTAssertNotEqual(plan.currentStop?.id, second)
        XCTAssertEqual(plan.stops.map(\.title), ["Vatican", "Forum"])
    }

    func testABlankNewStopGetsADefaultNameByPosition() {
        var plan = plan("Vatican")
        plan.addStop(title: "   ")
        XCTAssertEqual(plan.stops[1].title, TourPlan.defaultStopTitle(position: 2))
    }

    func testRenamingRefusesABlankName() {
        var plan = plan("Vatican")
        let id = plan.stops[0].id
        plan.renameStop(id: id, to: "  ")
        XCTAssertEqual(plan.stops[0].title, "Vatican")
        plan.renameStop(id: id, to: " Vatican Museums ")
        XCTAssertEqual(plan.stops[0].title, "Vatican Museums")
    }

    func testRemovingTheCurrentStopHandsOverToTheNextThenThePrevious() {
        var plan = plan("A", "B", "C")
        plan.setCurrent(id: plan.stops[1].id)
        plan.removeStop(id: plan.stops[1].id)
        XCTAssertEqual(plan.currentStop?.title, "C")
        plan.removeStop(id: plan.stops[1].id)
        XCTAssertEqual(plan.currentStop?.title, "A")
        plan.removeStop(id: plan.stops[0].id)
        XCTAssertNil(plan.currentStopId)
        XCTAssertNil(plan.currentStop)
    }

    func testRemovingAnotherStopLeavesTheCurrentOne() {
        var plan = plan("A", "B", "C")
        plan.setCurrent(id: plan.stops[2].id)
        plan.removeStop(id: plan.stops[0].id)
        XCTAssertEqual(plan.currentStop?.title, "C")
    }

    func testAnUnknownIdChangesNothing() {
        var plan = plan("A", "B")
        let before = plan
        plan.setCurrent(id: "nope")
        plan.removeStop(id: "nope")
        plan.renameStop(id: "nope", to: "X")
        plan.attach(documentId: "d", toStop: "nope")
        plan.setDate(Date(), forStop: "nope")
        XCTAssertEqual(plan, before)
    }

    func testADayCanBeSetAndCleared() {
        var plan = plan("A")
        let id = plan.stops[0].id
        let day = Date(timeIntervalSince1970: 1_767_398_400)
        plan.setDate(day, forStop: id)
        XCTAssertEqual(plan.stops[0].date, day)
        plan.setDate(nil, forStop: id)
        XCTAssertNil(plan.stops[0].date)
    }

    // MARK: - Documents

    func testADocumentIsAttachedOnceAndCanBelongToTwoStops() {
        var plan = plan("A", "B")
        let a = plan.stops[0].id, b = plan.stops[1].id
        plan.attach(documentId: "doc", toStop: a)
        plan.attach(documentId: "doc", toStop: a)
        plan.attach(documentId: "doc", toStop: b)
        XCTAssertEqual(plan.stops[0].documentIds, ["doc"])
        XCTAssertEqual(plan.stops[1].documentIds, ["doc"])
    }

    func testDetachingTakesItOutOfOneStopOnly() {
        var plan = plan("A", "B")
        let a = plan.stops[0].id, b = plan.stops[1].id
        plan.attach(documentId: "doc", toStop: a)
        plan.attach(documentId: "doc", toStop: b)
        plan.detach(documentId: "doc", fromStop: a)
        XCTAssertEqual(plan.stops.map(\.documentIds), [[], ["doc"]])
        plan.detachEverywhere(documentId: "doc")
        XCTAssertEqual(plan.stops.map(\.documentIds), [[], []])
    }

    // MARK: - Moving between stops

    func testNextAndBackMoveOneStopAndStopAtTheEnds() {
        let plan = plan("A", "B", "C")
        XCTAssertEqual(plan.stepped(by: 1).currentStop?.title, "B")
        XCTAssertEqual(plan.stepped(by: 1).stepped(by: 1).currentStop?.title, "C")
        XCTAssertEqual(plan.stepped(by: -1).currentStop?.title, "A", "back from the first stays on it")
        let last = plan.stepped(by: 5)
        XCTAssertEqual(last.currentStop?.title, "C")
        XCTAssertEqual(last.stepped(by: 1).currentStop?.title, "C", "next from the last never wraps")
    }

    func testTheButtonsKnowTheEnds() {
        let plan = plan("A", "B", "C")
        XCTAssertFalse(plan.canStepBack)
        XCTAssertTrue(plan.canStepForward)
        XCTAssertTrue(plan.stepped(by: 1).canStepBack)
        XCTAssertFalse(plan.stepped(by: 2).canStepForward)
        XCTAssertFalse(TourPlan().canStepBack)
        XCTAssertFalse(TourPlan().canStepForward)
    }

    func testSteppingAnEmptyTourChangesNothing() {
        XCTAssertEqual(TourPlan().stepped(by: 1), TourPlan())
    }

    // MARK: - A new tour

    func testANewTourIsATravelGuideWithOneStop() {
        let tour = Persona.makeTour(named: "  Rome in January ", modelId: "model-1", id: "t1")
        XCTAssertEqual(tour.id, "t1")
        XCTAssertEqual(tour.name, "Rome in January")
        XCTAssertEqual(tour.wakePhrase, "hey rome in january")
        XCTAssertEqual(tour.presetId, "preset-travel-guide")
        XCTAssertEqual(tour.modelId, "model-1")
        XCTAssertTrue(tour.enabled)
        XCTAssertEqual(tour.tour?.stops.count, 1)
        XCTAssertEqual(tour.tour?.currentStop?.title, TourPlan.defaultStopTitle(position: 1))
    }

    func testANewTourWithNoNameStillHasOne() {
        XCTAssertFalse(Persona.makeTour(named: "   ", modelId: "m").name.isEmpty)
    }

    func testTheTravelGuidePresetTheTourPointsAtExists() {
        XCTAssertTrue(Config.builtInPresets(device: .phone).contains { $0.id == "preset-travel-guide" })
    }

    // MARK: - The Home card

    func testTheCardShowsForATourWithAStopWhenTheZoneIsFree() {
        let plan = plan("A")
        XCTAssertTrue(TourHomeCardRule.shows(tour: plan, surfaceFree: true))
        XCTAssertFalse(TourHomeCardRule.shows(tour: plan, surfaceFree: false))
        XCTAssertFalse(TourHomeCardRule.shows(tour: TourPlan(), surfaceFree: true), "no stops, no card")
        XCTAssertFalse(TourHomeCardRule.shows(tour: nil, surfaceFree: true), "an ordinary persona has none")
    }
}

final class TourListRuleTests: XCTestCase {
    private func persona(_ id: String, tour: TourPlan?, enabled: Bool = true) -> Persona {
        var p = Persona.makeTour(named: id, modelId: "m", id: id)
        p.tour = tour
        p.enabled = enabled
        return p
    }

    func testOnlyEnabledPersonasWithAStopAreListed() {
        var one = TourPlan(); one.addStop(title: "A")
        let list = TourListRule.usable(in: [
            persona("rome", tour: one),
            persona("off", tour: one, enabled: false),
            persona("empty", tour: TourPlan()),
            persona("plain", tour: nil)
        ])
        XCTAssertEqual(list.map(\.id), ["rome"])
    }
}

final class TourDocumentUseTests: XCTestCase {
    func testADocumentNamesTheStopsThatUseIt() {
        var plan = TourPlan()
        plan.addStop(title: "Vatican")
        plan.addStop(title: "Forum")
        plan.attach(documentId: "d", toStop: plan.stops[0].id)
        plan.attach(documentId: "d", toStop: plan.stops[1].id)
        XCTAssertEqual(TourDocumentUse.line(for: "d", in: plan), "In: Vatican, Forum")
    }

    func testADocumentInNoStopSaysSo() {
        var plan = TourPlan()
        plan.addStop(title: "Vatican")
        XCTAssertTrue(TourDocumentUse.line(for: "x", in: plan).hasPrefix("For the whole trip"))
    }

    func testADocumentIsForTheWholeTripUntilAStopHasItAndAgainWhenNoneDoes() {
        var plan = TourPlan()
        plan.addStop(title: "Vatican")
        plan.addStop(title: "Forum")
        XCTAssertTrue(plan.isForWholeTrip(documentId: "d"))
        plan.attach(documentId: "d", toStop: plan.stops[0].id)
        plan.attach(documentId: "d", toStop: plan.stops[1].id)
        XCTAssertFalse(plan.isForWholeTrip(documentId: "d"))
        plan.detach(documentId: "d", fromStop: plan.stops[0].id)
        XCTAssertFalse(plan.isForWholeTrip(documentId: "d"))
        plan.detachEverywhere(documentId: "d")
        XCTAssertTrue(plan.isForWholeTrip(documentId: "d"))
    }
}

final class TourLockTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func signed(validFor: TimeInterval?, activated: Date? = nil, seen: Date? = nil) -> TourPlan {
        var plan = TourPlan()
        plan.addStop(title: "A")
        let at = activated ?? t0
        plan.provenance = TourProvenance(issuer: "Guide", tourId: "t", revision: 1, validForSeconds: validFor,
                                         activatedAt: at, lastSeenAt: seen ?? at)
        return plan
    }

    func testAnOwnTourIsEditableSendableAndNeverExpires() {
        var plan = TourPlan(); plan.addStop(title: "A")
        XCTAssertTrue(TourLock.canEdit(plan))
        XCTAssertTrue(TourLock.canExport(plan))
        XCTAssertTrue(TourLock.isUsable(plan, now: t0.addingTimeInterval(1000 * day)))
        XCTAssertEqual(TourLock.state(of: plan), .own)
    }

    func testASignedTourCannotBeEditedOrSent() {
        let plan = signed(validFor: 7 * day)
        XCTAssertFalse(TourLock.canEdit(plan))
        XCTAssertFalse(TourLock.canExport(plan))
        XCTAssertTrue(TourLock.isSigned(plan))
    }

    func testTheTermCountsFromTheDayItArrived() {
        let plan = signed(validFor: 7 * day, activated: t0)
        XCTAssertTrue(TourLock.isUsable(plan, now: t0.addingTimeInterval(6 * day)))
        XCTAssertFalse(TourLock.isUsable(plan, now: t0.addingTimeInterval(7 * day)))
        // Downloaded three days later, the same seven days run from then.
        let late = signed(validFor: 7 * day, activated: t0.addingTimeInterval(3 * day))
        XCTAssertTrue(TourLock.isUsable(late, now: t0.addingTimeInterval(9 * day)))
    }

    func testATourWithNoTermNeverExpires() {
        XCTAssertTrue(TourLock.isUsable(signed(validFor: nil), now: t0.addingTimeInterval(5000 * day)))
        XCTAssertNil(TourLock.summary(of: signed(validFor: nil)))
    }

    func testSettingTheClockBackDoesNotReviveAnExpiredTour() {
        // The phone saw a time after the term; the clock now says it is earlier.
        let plan = signed(validFor: day, activated: t0, seen: t0.addingTimeInterval(3 * day))
        XCTAssertFalse(TourLock.isUsable(plan, now: t0.addingTimeInterval(hoursInSeconds(1))))
    }

    private func hoursInSeconds(_ h: Double) -> TimeInterval { h * 3600 }

    func testTheClockIsNotedAtMostOncePerHour() {
        let plan = signed(validFor: 7 * day)
        XCTAssertEqual(plan.advancingClock(to: t0.addingTimeInterval(60)), plan)
        XCTAssertEqual(plan.advancingClock(to: t0.addingTimeInterval(7_200)).provenance?.lastSeenAt,
                       t0.addingTimeInterval(7_200))
        var own = TourPlan(); own.addStop(title: "A")
        XCTAssertEqual(own.advancingClock(to: t0.addingTimeInterval(7_200)), own)
    }

    func testOnlyTheCurrentStopMayChangeOnASignedTour() {
        var plan = signed(validFor: 7 * day)
        plan.addStop(title: "B")
        var moved = plan
        moved.currentStopId = plan.stops[1].id
        XCTAssertTrue(moved.sameContent(as: plan))
        var edited = plan
        edited.stops[0].title = "Changed"
        XCTAssertFalse(edited.sameContent(as: plan))
        var extended = plan
        extended.provenance?.validForSeconds = 999 * day
        XCTAssertFalse(extended.sameContent(as: plan))
    }

    func testAReissueReplacesOnlyAHigherRevisionOfTheSameTour() {
        let have = TourProvenance(issuer: "G", tourId: "t", revision: 2, validForSeconds: nil, activatedAt: t0, lastSeenAt: t0)
        var newer = have; newer.revision = 3
        var older = have; older.revision = 1
        var other = have; other.tourId = "u"; other.revision = 9
        XCTAssertTrue(SignedTourVerification.replaces(have, with: newer))
        XCTAssertFalse(SignedTourVerification.replaces(have, with: older))
        XCTAssertFalse(SignedTourVerification.replaces(have, with: have))
        XCTAssertFalse(SignedTourVerification.replaces(have, with: other))
        XCTAssertTrue(SignedTourVerification.replaces(nil, with: other))
    }
}

@MainActor
final class SignedTourVerificationTests: XCTestCase {
    private func tempStore() -> DocumentStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return DocumentStore(directory: dir)
    }

    private func makeDocument(tamper: Bool = false, domainPrefix: Data = SignedTourVerification.signingDomain)
        throws -> (text: String, keys: [String: String]) {
        let key = Curve25519.Signing.PrivateKey()
        var plan = TourPlan(); plan.addStop(title: "A")
        let persona = Persona.makeTour(named: "Rome", modelId: "m", id: "p")
        var bundlePersona = persona; bundlePersona.tour = plan
        let payload = SignedTourVerification.Payload(
            schema: 1, keyId: "k1", issuer: "Guide", tourId: "t", revision: 1, validForSeconds: 86_400,
            bundle: ProjectBundle(persona: bundlePersona, documents: []))
        var data = try JSONEncoder().encode(payload)
        let signature = try key.signature(for: domainPrefix + data)
        if tamper { data[data.startIndex + 3] ^= 0x01 }
        let text = data.base64EncodedString() + "." + signature.base64EncodedString()
        return (text, ["k1": key.publicKey.rawRepresentation.base64EncodedString()])
    }

    func testAValidTourVerifiesAndGetsItsTermFromTheDayItArrived() throws {
        let (text, keys) = try makeDocument()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let verified = try SignedTourVerification.verify(text, keys: keys, now: now)
        XCTAssertEqual(verified.provenance.issuer, "Guide")
        XCTAssertEqual(verified.provenance.activatedAt, now)
        XCTAssertEqual(verified.provenance.validForSeconds, 86_400)
    }

    func testNothingVerifiesWithNoRegisteredKey() throws {
        let (text, _) = try makeDocument()
        XCTAssertThrowsError(try SignedTourVerification.verify(text)) {
            XCTAssertEqual($0 as? SignedTourVerification.Failure, .unknownKey("k1"))
        }
    }

    func testAnAlteredTourIsRefused() throws {
        let (text, keys) = try makeDocument(tamper: true)
        XCTAssertThrowsError(try SignedTourVerification.verify(text, keys: keys))
    }

    func testASignatureMadeForAnotherPurposeIsRefused() throws {
        let (text, keys) = try makeDocument(domainPrefix: Data("openglasses.org-profile.v1\n".utf8))
        XCTAssertThrowsError(try SignedTourVerification.verify(text, keys: keys)) {
            XCTAssertEqual($0 as? SignedTourVerification.Failure, .badSignature)
        }
    }

    func testAPlainBundleCannotClaimToBeSigned() async {
        var plan = TourPlan(); plan.addStop(title: "A")
        plan.provenance = TourProvenance(issuer: "Fake", tourId: "t", revision: 9, validForSeconds: nil,
                                         activatedAt: Date(), lastSeenAt: Date())
        var persona = Persona.makeTour(named: "Rome", modelId: "m", id: "p")
        persona.tour = plan
        let imported = await ProjectExporter.importBundle(ProjectBundle(persona: persona, documents: []),
                                                          into: tempStore(), newId: "n", addPersona: { _ in })
        XCTAssertNil(imported.tour?.provenance)
    }

    func testASignedTourIsNeverWrittenOut() {
        var persona = Persona.makeTour(named: "Rome", modelId: "m", id: "p")
        persona.tour?.provenance = TourProvenance(issuer: "G", tourId: "t", revision: 1, validForSeconds: nil,
                                                  activatedAt: Date(), lastSeenAt: Date())
        XCTAssertThrowsError(try ProjectExporter.exportFile(persona: persona, store: tempStore())) {
            XCTAssertEqual($0 as? ProjectExporter.ExportError, .locked)
        }
    }
}
