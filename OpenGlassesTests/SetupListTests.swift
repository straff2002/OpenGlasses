import UIKit
import XCTest
@testable import OpenGlasses

/// Plan PW — setup by what you want it for: what each list holds, how its rows are drawn, and that
/// the first run leads into it.
final class SetupListTests: XCTestCase {

    private typealias RowState = SetupListState.RowState

    private func state(_ id: SetupRowID, _ reading: SetupReading) -> RowState {
        SetupListState(reading: reading).state(of: SetupListCatalog.row(id))
    }

    private func drawn(_ purpose: SetupPurpose, _ reading: SetupReading) -> [SetupRowID] {
        SetupListState(reading: reading).rows(for: purpose).map(\.row.id)
    }

    private var allRows: [SetupRow] { SetupRowID.allCases.map(SetupListCatalog.row) }

    // MARK: - The lists

    func testEveryListIsShortAndHasNoRowTwice() {
        for purpose in SetupPurpose.allCases {
            let rows = SetupListCatalog.rows(for: purpose).map(\.id)
            XCTAssertFalse(rows.isEmpty, purpose.rawValue)
            XCTAssertLessThanOrEqual(rows.count, SetupListCatalog.maximumRows, purpose.rawValue)
            XCTAssertEqual(rows.count, Set(rows).count, purpose.rawValue)
        }
        let used = Set(SetupPurpose.allCases.flatMap { SetupListCatalog.rows(for: $0).map(\.id) })
        XCTAssertEqual(used, Set(SetupRowID.allCases), "a row no list has")
    }

    func testEveryRowFollowsARealSettingAndHasWords() {
        for row in allRows {
            XCTAssertNotNil(SettingsIndex.entry(row.indexID), row.id.rawValue)
            XCTAssertFalse(row.title.isEmpty, row.id.rawValue)
            XCTAssertFalse(row.detail.isEmpty, row.id.rawValue)
            XCTAssertNotNil(UIImage(systemName: row.icon), "\(row.id.rawValue): \(row.icon)")
        }
        for purpose in SetupPurpose.allCases {
            XCTAssertNotNil(UIImage(systemName: purpose.icon), purpose.icon)
        }
    }

    /// Rule 2: what sends something new off the phone opens its own screen, with its own consent.
    /// A switch here needs adding to this list on purpose.
    func testOnlyTheseAreSwitches() {
        let switches = Set(allRows.filter { $0.kind == .toggle }.map(\.id))
        XCTAssertEqual(switches, [.myDay, .morningBriefing, .memorySuggestions, .readingAccessibility, .parking,
                                  .workOnItsOwn])
    }

    /// Rule 3.
    func testNoListOffersWhatMustBeFoundOnPurpose() {
        let experimental = Set(SettingsIndex.entries.filter {
            $0.gate.contains(.experimental) || $0.gate.contains(.metaExperimental)
        }.map(\.id))
        for row in allRows {
            XCTAssertFalse(["share-health", "memory-enrichment", "medical-compliance"].contains(row.indexID), row.indexID)
            XCTAssertFalse(experimental.contains(row.indexID), row.indexID)
        }
    }

    func testFourPurposesAreThingsToTryGroupsAndTheAdvancedOneIsLast() {
        XCTAssertEqual(SetupPurpose.allCases.compactMap(\.intent), ScenarioIntent.offeredOnReadyPage)
        XCTAssertEqual(SetupPurpose.allCases.last, .automation)
        XCTAssertNil(SetupPurpose.automation.intent)
    }

    // MARK: - How a row is drawn

    func testARowIsOffThenDone() {
        var reading = SetupReading()
        XCTAssertEqual(state(.myDay, reading), .off)
        reading.on = [.myDay]
        XCTAssertEqual(state(.myDay, reading), .done)
        XCTAssertTrue(drawn(.everyday, reading).contains(.myDay), "a row that is done stays")
    }

    func testTheBriefingWaitsForMyDay() {
        var reading = SetupReading()
        XCTAssertEqual(state(.morningBriefing, reading), .waiting(.myDay))
        reading.on = [.myDay]
        reading.conditions.myDayOn = true
        XCTAssertEqual(state(.morningBriefing, reading), .off)
    }

    func testYourComputerWaitsForTheSwitch() {
        var reading = SetupReading()
        XCTAssertEqual(state(.yourComputer, reading), .waiting(.workOnItsOwn))
        reading.on = [.workOnItsOwn]
        reading.conditions.agentMode = true
        XCTAssertEqual(state(.yourComputer, reading), .off)
    }

    /// Nothing waits for a switch this person cannot move.
    func testNothingWaitsForASwitchThatIsPinned() {
        var reading = SetupReading(conditions: .init(context: SettingsIndexTests.ceilingsOnly))
        reading.locked = [.workOnItsOwn]
        XCTAssertEqual(state(.workOnItsOwn, reading), .hidden)
        XCTAssertEqual(state(.yourComputer, reading), .hidden)
    }

    func testAPermissionIOSWillNotAskForAgainSaysSo() {
        var reading = SetupReading()
        XCTAssertEqual(state(.location, reading), .off)
        reading.blocked = [.location]
        XCTAssertEqual(state(.location, reading), .blocked)
        reading.on = [.location]
        XCTAssertEqual(state(.location, reading), .done)
    }

    func testAModelThatSeesIsOfferedOnlyToSomeoneWithout() {
        XCTAssertEqual(state(.visionModel, SetupReading()), .hidden)
        XCTAssertEqual(state(.visionModel, SetupReading(modelCanSee: false)), .off)
    }

    func testMyManualsIsOnlyForSomeoneWhoHasIt() {
        XCTAssertFalse(drawn(.work, SetupReading()).contains(.myManuals))
    }

    func testMedicalComplianceLeavesOutYourComputer() {
        XCTAssertEqual(state(.yourComputer, SetupReading(medicalMode: true)), .hidden)
        XCTAssertEqual(state(.yourComputer, SetupReading(on: [.workOnItsOwn], medicalMode: true)), .hidden)
    }

    /// Rule 4: whoever is looking, no list shows what settings search would not, once what a row waits
    /// for is switched on.
    func testNoListReachesBeyondTheIndex() {
        for (name, conditions) in SettingsIndexTests.everyCondition {
            var opened = conditions
            opened.myDayOn = true
            opened.agentMode = true
            let visible = Set(SettingsIndex.visible(in: opened).map(\.id))
            let list = SetupListState(reading: SetupReading(conditions: conditions, modelCanSee: false, hasMyManuals: true))
            for purpose in SetupPurpose.allCases {
                for item in list.rows(for: purpose) {
                    XCTAssertTrue(visible.contains(item.row.indexID), "\(item.row.id) — \(name)")
                }
            }
        }
    }

    /// Accessibility is out of any lock's reach (`ManagedLockdown.pinnedOpen`), so its rows are all
    /// that is left. Set up is not offered there: its way in is Everyday, which is locked.
    func testAPhoneWithEverythingLockedKeepsOnlyAccessibility() {
        let reading = SetupReading(conditions: .init(context: SettingsIndexTests.technician(SettingsIndexTests.lockEverything)))
        XCTAssertEqual(SetupListState(reading: reading).purposes, [.seeing])
        XCTAssertEqual(drawn(.seeing, reading), [.readingAccessibility, .describeScreenshots])
        XCTAssertFalse(SettingsIndex.opens(.screen(.setUp), in: reading.conditions))
        XCTAssertEqual(SetupListState(reading: SetupReading()).purposes, SetupPurpose.allCases)
    }

    // MARK: - The first run

    /// "Try it now" starts what the Ready page used to start for the same answer.
    func testTheFirstTurnIsTheSameForEachPurpose() {
        var context = ScenarioContext()
        context.hasUsableModel = true
        context.isOnline = true
        context.availableTools = ScenarioCatalog.namedTools
        for purpose in SetupPurpose.allCases {
            let expected = purpose.intent.flatMap {
                ScenarioFirstRun.firstTurn(for: $0, in: context, scenarios: ScenarioCatalog.all)
            }
            XCTAssertEqual(ScenarioFirstRun.firstTurn(settingUp: purpose, in: context, scenarios: ScenarioCatalog.all)?.id,
                           expected?.id, purpose.rawValue)
        }
        XCTAssertNotNil(ScenarioFirstRun.firstTurn(settingUp: .everyday, in: context, scenarios: ScenarioCatalog.all))
        XCTAssertNil(ScenarioFirstRun.firstTurn(settingUp: .automation, in: context, scenarios: ScenarioCatalog.all))
    }

    /// The Voice tab is alive under setup, so the list must not be stored before setup has finished.
    func testTheListIsStoredAfterOnboardingCompletes() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/Views/OnboardingView.swift")).text
        let body = try XCTUnwrap(source.components(separatedBy: "private func finishReadyPage").last)
        let complete = try XCTUnwrap(body.range(of: "completeOnboarding()"))
        let pending = try XCTUnwrap(body.range(of: "progress.setPendingSetUp"))
        XCTAssertLessThan(complete.lowerBound, pending.lowerBound)
    }

    /// Opening a list reads. Only a switch, or a permission row that was pressed, goes further.
    func testTheListWritesOnlyFromItsSwitches() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/Views/SetUpView.swift")).text
        XCTAssertEqual(source.components(separatedBy: "SetupListStore.set(").count - 1, 1)
        XCTAssertEqual(source.components(separatedBy: "SetupListStore.ask(").count - 1, 1)
        XCTAssertFalse(source.contains("Config.set"))
    }

    /// One writer for each switch that does more than store a value, called by both places.
    func testTheirOwnScreensAndTheListsUseTheSameWriters() throws {
        let store = try XCTUnwrap(SourceTree.appSource("Services/Setup/SetupListStore.swift")).text
        for (writer, screen) in [("appState.setWorksOnItsOwn(", "App/Views/AgenticFeaturesView.swift"),
                                 ("appState.setParkingAutoSave(", "App/Views/ParkingSettingsView.swift")] {
            XCTAssertTrue(store.contains(writer), writer)
            XCTAssertTrue(try XCTUnwrap(SourceTree.appSource(screen)).text.contains(writer), screen)
        }
    }

    func testSetUpIsTheFirstThingInThingsToTry() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/Views/ThingsToTryView.swift")).text
        XCTAssertTrue(source.contains("OGScrollPage {\n            setUp\n"))
        XCTAssertTrue(source.contains("if SetUpView.isOffered {"))
    }
}
