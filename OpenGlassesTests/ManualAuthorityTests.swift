import XCTest
@testable import OpenGlasses

/// Owner rule, 2026-12-03: someone holding both My Manuals and Field Assist can use both, but My
/// Manuals is for home and never reaches a job.
@MainActor
final class ManualAuthorityTests: XCTestCase {
    func testTheJobsManualsAnswerWheneverAJobIsOpenAndMyManualsOnlyOutsideOne() {
        // (Field Assist on, job open, My Manuals held) → the job's manuals answer.
        let table: [(Bool, Bool, Bool, Bool)] = [
            (true, true, true, true),     // both held, in a job: never My Manuals
            (true, false, true, false),   // both held, no job: My Manuals
            (true, true, false, true),    // Field Assist only, in a job
            (true, false, false, true),   // Field Assist only, no job: unchanged (start a session)
            (false, false, true, false),  // My Manuals only
            (false, false, false, false), // neither
        ]
        for (field, job, personal, work) in table {
            XCTAssertEqual(ManualAuthority.isWork(fieldAssistActive: field, jobOpen: job, personalHeld: personal), work,
                           "fieldAssist \(field), job \(job), My Manuals \(personal)")
        }
    }

    func testHoldingBothWithFieldAssistOnAndNoJobOpensMyManuals() {
        let previous = FieldAssistEntitlement.shared.provider
        let field = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        let answers = Config.myManualsEnabled
        defer {
            EntitlementTestScope.restore(previous)
            if let field { UserDefaults.standard.set(field, forKey: "fieldAssistEnabled") }
            else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
            Config.myManualsEnabled = answers
        }
        let later = Date().addingTimeInterval(86_400)
        let professional = FieldAssistEntitlementEvidence.verifiedStoreProduct(
            productID: StoreKitService.fieldAssistMonthlyId, expiration: later)
        let personal = FieldAssistEntitlementEvidence.verifiedStoreProduct(
            productID: StoreKitService.myManualsMonthlyId, expiration: later)
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider(.init(evidence: [professional, personal]))
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        Config.myManualsEnabled = true
        XCTAssertNil(FieldSessionService.shared.activeSession, "the test needs no job open")

        XCTAssertTrue(Config.fieldAssistActive)
        XCTAssertFalse(ManualAuthority.isWork)
        XCTAssertTrue(PersonalManualLibrary.permitted, "both held, Field Assist on, no job: My Manuals answers")

        // My Manuals switched off in Settings: Field Assist's manuals, as for a Field Assist-only holder.
        Config.myManualsEnabled = false
        XCTAssertTrue(ManualAuthority.isWork)
        XCTAssertFalse(PersonalManualLibrary.permitted)
    }

    func testOnDeviceModelIsNotToldItCannotReadTheManualsWhileMyManualsAnswer() {
        func built(personal: Bool) -> String {
            AppleOnDeviceInstructions.build(.init(
                persona: "", appGuide: "", safetyPolicy: "", dateTime: "", location: nil, memory: nil,
                weather: nil, job: nil, fieldAssistActive: true, personalLibraryInUse: personal,
                modelSettingsPath: "Settings > Assistant", speakerLine: "")).text
        }
        XCTAssertTrue(built(personal: false).contains("cannot read the equipment manuals"))
        XCTAssertFalse(built(personal: true).contains("cannot read the equipment manuals"))
        XCTAssertEqual(AppleOnDeviceToolSet.priorityNames(
            registered: ["field_session", "deliver_report", "table_lookup", "manual_figure", "show_source"],
            fieldAssistActive: true, offlineHandoff: false, libraryHasManuals: true),
            ["field_session", "deliver_report", "table_lookup", "manual_figure", "show_source"],
            "My Manuals' page tools join Field Assist's, each once")
    }
}
