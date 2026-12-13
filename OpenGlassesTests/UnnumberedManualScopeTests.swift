import XCTest
@testable import OpenGlasses

/// Plan NY: with a job's unit set, a manual whose title carries no document number is not ranked
/// down for not being assigned, since no unit can be assigned it. On invented models and manuals.
final class UnnumberedManualScopeTests: XCTestCase {

    private func scope(sparing: Set<String> = []) -> VaultRetriever.ModelScope {
        var scope = VaultRetriever.ModelScope(activeTokens: ["QX100"], otherTokens: ["QX200"], assignedDocumentIds: ["own"])
        scope.unassignableDocumentIds = sparing
        return scope
    }

    private let generic = "Purge the condensate line before restarting."

    func testWithoutTheSetAnUnassignedManualIsRankedDownAsBefore() {
        XCTAssertEqual(scope().penalty(for: generic, documentId: "shared"), 0.5)
    }

    func testAnUnnumberedManualIsSpared() {
        XCTAssertEqual(scope(sparing: ["shared"]).penalty(for: generic, documentId: "shared"), 0)
    }

    func testAnotherUnitsNumberedManualIsStillRankedDown() {
        XCTAssertEqual(scope(sparing: ["shared"]).penalty(for: generic, documentId: "theirs"), 0.5)
    }

    func testAPassageNamingAnotherModelIsRankedDownEvenInAnUnnumberedManual() {
        XCTAssertEqual(scope(sparing: ["shared"]).penalty(for: "The QX200 purge differs.", documentId: "shared"), 0.5)
    }

    func testAnAssignedManualStaysUnpenalised() {
        XCTAssertEqual(scope(sparing: ["shared"]).penalty(for: generic, documentId: "own"), 0)
    }

    func testUnnumberedDocumentsAreThoseWhoseTitlesCarryNoDocumentNumber() {
        let documents = [(id: "a", title: "Service Manual 600012345678"),
                         (id: "b", title: "A02 Installation Guide"),
                         (id: "c", title: "Fault Codes Quick Reference"),
                         (id: "d", title: "Service Manual 2019")]
        XCTAssertEqual(VaultModelIndex.unnumberedDocumentIds(among: documents), ["c", "d"],
                       "a year is not a document number")
    }

    func testTheFlagIsOffByDefault() {
        let key = "manualSpareUnnumbered"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(Config.manualSpareUnnumbered)
    }
}
