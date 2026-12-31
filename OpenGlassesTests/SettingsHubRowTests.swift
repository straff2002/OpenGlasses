import XCTest
@testable import OpenGlasses

/// Plan KH P2, Plan PL — the nine rows of the hub. A drawing layer: what a person can reach is decided per
/// category, exactly as before, and these tests hold the rows to that. Pure — no `.shared`.
final class SettingsHubRowTests: XCTestCase {

    private typealias Hub = SettingsHub

    private let personal = SettingsHubPhone(glassesSupported: true)
    private let noGlasses = SettingsHubPhone(glassesSupported: false)
    private var phones: [SettingsHubPhone] { [personal, noGlasses] }

    private func technician(_ lockdown: ManagedLockdown = .standard) -> ManagedSettingsContext {
        ManagedSettingsContext(managed: true, lockdown: lockdown, restricted: true, lockedKeys: [])
    }

    private func administrator(_ lockdown: ManagedLockdown = .standard) -> ManagedSettingsContext {
        ManagedSettingsContext(managed: true, lockdown: lockdown, restricted: false, lockedKeys: [])
    }

    private let ceilingsOnly = ManagedSettingsContext(managed: true, lockdown: nil, restricted: false,
                                                      lockedKeys: [.agentModeEnabled])

    private func visible(simpleMode: Bool = false, in context: ManagedSettingsContext = .unmanaged,
                         on phone: SettingsHubPhone) -> [SettingsCategory] {
        Hub.visibleCategories(simpleMode: simpleMode, in: context, on: phone)
    }

    private func rowIDs(simpleMode: Bool = false, in context: ManagedSettingsContext = .unmanaged,
                        on phone: SettingsHubPhone) -> [SettingsHubRowID] {
        Hub.visibleRows(simpleMode: simpleMode, in: context, on: phone).map(\.id)
    }

    private func row(_ id: SettingsHubRowID, simpleMode: Bool = false,
                     in context: ManagedSettingsContext = .unmanaged,
                     on phone: SettingsHubPhone) throws -> SettingsHub.VisibleRow {
        try XCTUnwrap(Hub.visibleRows(simpleMode: simpleMode, in: context, on: phone).first { $0.id == id })
    }

    // MARK: - The nine rows

    func testTheHubHasNineRowsInTheAgreedOrder() {
        for phone in phones {
            // Plan KW: Assisting is a tenth, drawn only on an expert's phone (see below).
            XCTAssertEqual(Hub.rows(on: phone).map(\.title), [
                "Assistant", "Everyday", "Automation & Agents", "Devices & Privacy", "Tools & Skills", "Accessibility",
                "Field Assist", "Assisting", "Look & Feel", "Advanced & Support",
            ])
            XCTAssertEqual(Hub.visibleRows(simpleMode: false, in: .unmanaged, on: phone).count, 9)
            XCTAssertEqual(Hub.visibleRows(simpleMode: false, in: .unmanaged, on: phone, assistingPresent: true).count, 10)
            XCTAssertEqual(rowIDs(on: phone), SettingsHubRowID.allCases.filter { $0 != .assisting })
        }
    }

    func testEveryCategoryBelongsToExactlyOneRow() {
        for phone in phones {
            let held = Hub.rows(on: phone).flatMap(\.children)
            XCTAssertEqual(held.count, Set(held).count, "a category is in two rows")
            XCTAssertEqual(Set(held), Set(SettingsCategoryID.allCases), "a category is in no row")
            for id in SettingsCategoryID.allCases {
                XCTAssertTrue(Hub.row(Hub.home(of: id, on: phone), on: phone).children.contains(id), id.rawValue)
            }
        }
    }

    func testEachRowHoldsWhatTheOwnerAskedFor() {
        func children(_ id: SettingsHubRowID) -> Set<SettingsCategoryID> { Set(Hub.row(id, on: personal).children) }
        XCTAssertEqual(children(.assistant), [.intelligence, .voice])
        XCTAssertEqual(children(.everyday), [.everyday, .myManuals])
        XCTAssertEqual(children(.automation), [.automation])
        XCTAssertEqual(children(.devicesPrivacy), [.devices, .display, .capture])
        XCTAssertEqual(children(.connections), [.connections, .tools])
        XCTAssertEqual(children(.accessibility), [.accessibility])
        XCTAssertEqual(children(.fieldAssist), [.fieldAssist])
        XCTAssertEqual(children(.assisting), [.assisting])
        XCTAssertEqual(children(.lookAndFeel), [.lookAndFeel])
        XCTAssertEqual(children(.advancedSupport), [.advanced, .diagnostics])
    }

    func testEveryRowHasWordsAndAnIcon() {
        for phone in phones {
            for row in Hub.rows(on: phone) {
                XCTAssertFalse(row.title.isEmpty)
                XCTAssertFalse(row.subtitle.isEmpty, row.title)
                XCTAssertFalse(row.icon.isEmpty, row.title)
            }
        }
    }

    // MARK: - A drawing change only

    /// Everything a profile names. The rows are not in this list on purpose.
    func testEveryRawValueIsPinned() {
        XCTAssertEqual(SettingsCategoryID.allCases.map(\.rawValue), [
            "intelligence", "voice", "everyday", "automation", "devices", "accessibility", "field-assist", "assisting",
            "my-manuals",
            "look-and-feel", "tools", "connections", "capture", "display", "advanced", "diagnostics",
        ])
        XCTAssertEqual(ProfileContract.settingsCategoryIds, SettingsCategoryID.allCases.map(\.rawValue))
        XCTAssertEqual(ManagedLockdown.pinnedOpen, [.accessibility, .lookAndFeel, .diagnostics, .assisting])
        XCTAssertEqual(ManagedLockdown.openByDefault, [.fieldAssist])
    }

    func testTheCatalogStillListsEveryCategoryInItsOwnOrder() {
        XCTAssertEqual(SettingsCatalog.all.map(\.id), SettingsCategoryID.allCases)
        XCTAssertEqual(SettingsCatalog.visible(simpleMode: true).map(\.id),
                       [.voice, .devices, .accessibility, .assisting, .myManuals, .lookAndFeel, .diagnostics])
    }

    // MARK: - The same categories as before

    /// The sets the hub drew as fourteen rows, written out so they cannot follow a change here.
    func testSimpleModeShowsTheSameCategories() {
        for phone in phones {
            XCTAssertEqual(Set(visible(simpleMode: true, on: phone).map(\.id)),
                           [.voice, .devices, .accessibility, .myManuals, .lookAndFeel, .diagnostics])
        }
        // Plan KW: Assisting is the one category drawn only where it is the owner's.
        XCTAssertEqual(Set(visible(on: personal).map(\.id)), Set(SettingsCategoryID.allCases).subtracting([.assisting]))
    }

    func testTheStandardLockdownShowsTheSameCategories() {
        for phone in phones {
            XCTAssertEqual(Set(visible(in: technician(), on: phone).map(\.id)),
                           [.devices, .accessibility, .fieldAssist, .lookAndFeel, .diagnostics])
            XCTAssertEqual(Set(visible(simpleMode: true, in: technician(), on: phone).map(\.id)),
                           [.devices, .accessibility, .lookAndFeel, .diagnostics])
        }
    }

    func testAnOpenedOrLockedCategoryFollowsTheProfile() {
        let opened = ManagedLockdown(opening: [.voice, .capture, .everyday], locking: [.fieldAssist], closedTools: [])
        XCTAssertEqual(Set(visible(in: technician(opened), on: personal).map(\.id)),
                       [.voice, .everyday, .devices, .accessibility, .capture, .lookAndFeel, .diagnostics])
    }

    func testAnAdministratorAndACeilingsOnlyProfileLoseNothing() {
        for context in [administrator(), ceilingsOnly] {
            XCTAssertEqual(Set(visible(in: context, on: personal).map(\.id)),
                           Set(SettingsCategoryID.allCases).subtracting([.assisting]))
            XCTAssertEqual(rowIDs(in: context, on: personal), SettingsHubRowID.allCases.filter { $0 != .assisting })
        }
    }

    func testACopyWithoutGlassesHasNoDisplaySettings() {
        XCTAssertFalse(visible(on: noGlasses).contains { $0.id == .display })
    }

    func testTheRowsDrawExactlyTheVisibleCategories() throws {
        let contexts: [ManagedSettingsContext] = [
            .unmanaged, technician(), administrator(), ceilingsOnly,
            technician(ManagedLockdown(opening: [.voice, .tools], locking: [.fieldAssist], closedTools: [])),
        ]
        for phone in phones {
            for context in contexts {
                for simpleMode in [false, true] {
                    let drawn = Hub.visibleRows(simpleMode: simpleMode, in: context, on: phone)
                        .flatMap(\.children).map(\.id)
                    XCTAssertEqual(drawn.count, Set(drawn).count)
                    XCTAssertEqual(Set(drawn), Set(visible(simpleMode: simpleMode, in: context, on: phone).map(\.id)))
                }
            }
        }
    }

    // MARK: - Accessibility

    func testAccessibilityIsAlwaysOnTheHub() {
        let lockEverything = ManagedLockdown(opening: [], locking: Set(SettingsCategoryID.allCases), closedTools: [])
        for phone in phones {
            for context in [ManagedSettingsContext.unmanaged, technician(), technician(lockEverything), administrator(), ceilingsOnly] {
                for simpleMode in [false, true] {
                    XCTAssertTrue(rowIDs(simpleMode: simpleMode, in: context, on: phone).contains(.accessibility))
                }
            }
        }
    }

    // MARK: - A row with nothing behind it

    func testARowWithNoVisibleCategoryDisappears() {
        XCTAssertEqual(rowIDs(in: technician(), on: personal),
                       [.devicesPrivacy, .accessibility, .fieldAssist, .lookAndFeel, .advancedSupport],
                       "no Assistant, Everyday, Automation & Agents or Tools & Skills on the standard lockdown")
    }

    func testSimpleModeDrawsOnlyTheRowsWithSomethingInThem() {
        XCTAssertEqual(rowIDs(simpleMode: true, on: personal),
                       [.assistant, .everyday, .devicesPrivacy, .accessibility, .lookAndFeel, .advancedSupport])
    }

    // MARK: - One visible category

    func testSimpleModeRowsGoStraightToTheOneCategory() throws {
        XCTAssertEqual(try row(.assistant, simpleMode: true, on: personal).page, .category(.voice))
        XCTAssertEqual(try row(.everyday, simpleMode: true, on: personal).page, .category(.myManuals))
        XCTAssertEqual(try row(.devicesPrivacy, simpleMode: true, on: personal).page, .category(.devices))
        XCTAssertEqual(try row(.advancedSupport, simpleMode: true, on: personal).page, .category(.diagnostics))
    }

    func testATechnicianGetsDiagnosticsAndDevicesWithNoExtraPage() throws {
        XCTAssertEqual(try row(.advancedSupport, in: technician(), on: personal).page, .category(.diagnostics))
        XCTAssertEqual(try row(.devicesPrivacy, in: technician(), on: personal).page, .category(.devices))
    }

    func testAOneCategoryRowUsesThatCategorysWords() throws {
        let voice = try row(.assistant, simpleMode: true, on: personal)
        XCTAssertEqual(voice.title, "Assistant")
        XCTAssertEqual(voice.subtitle, SettingsCatalog.category(.voice).subtitle)
        XCTAssertEqual(voice.summaryCategory, .voice)
        let full = try row(.assistant, on: personal)
        XCTAssertEqual(full.subtitle, SettingsHub.row(.assistant, on: personal).subtitle)
        XCTAssertEqual(full.summaryCategory, .intelligence)
    }

    func testAMergedRowShowsOnlyWhatIsVisibleInItsOwnOrder() throws {
        XCTAssertEqual(try row(.devicesPrivacy, on: personal).page, .merged([.devices, .capture, .display]))
        XCTAssertEqual(try row(.devicesPrivacy, on: noGlasses).page, .merged([.devices, .capture]))
        let captureOpen = technician(ManagedLockdown(opening: [.capture], locking: [], closedTools: []))
        XCTAssertEqual(try row(.devicesPrivacy, in: captureOpen, on: personal).page, .merged([.devices, .capture]))
        XCTAssertEqual(try row(.connections, on: personal).page, .merged([.tools, .connections]))
        XCTAssertEqual(try row(.assistant, on: personal).page, .merged([.intelligence, .voice]))
        XCTAssertEqual(try row(.advancedSupport, on: personal).page, .merged([.diagnostics, .advanced]))
    }

    func testEverydayAndFieldAssistOpenTheirOwnScreen() throws {
        XCTAssertEqual(try row(.everyday, on: personal).page, .category(.everyday))
        XCTAssertEqual(try row(.fieldAssist, on: personal).page, .category(.fieldAssist))
        XCTAssertEqual(try row(.automation, on: personal).page, .category(.automation))
    }

    // MARK: - Automation & Agents (Plan PL P1)

    func testAutomationIsTheThirdRowAndNotInSimpleMode() {
        for phone in phones {
            XCTAssertEqual(Array(rowIDs(on: phone).prefix(3)), [.assistant, .everyday, .automation])
            XCTAssertFalse(rowIDs(simpleMode: true, on: phone).contains(.automation))
            XCTAssertFalse(rowIDs(in: technician(), on: phone).contains(.automation), "locked unless opened")
        }
        let carried = technician(ManagedLockdown(opening: [.intelligence], locking: [], closedTools: []))
        XCTAssertTrue(rowIDs(in: carried, on: personal).contains(.automation), "it was a page of AI & Personality")
        XCTAssertEqual(Hub.path(to: .automation), "Automation & Agents")
    }

    // MARK: - My Manuals

    /// The person's own library, never part of Field Assist, on any phone.
    func testMyManualsIsAlwaysInEveryday() {
        for phone in phones {
            XCTAssertEqual(Hub.home(of: .myManuals, on: phone), .everyday)
            XCTAssertEqual(Hub.row(.fieldAssist, on: phone).children, [.fieldAssist])
            XCTAssertTrue(Hub.showsMyManuals(on: .everyday, visible: visible(on: phone), phone: phone))
            XCTAssertFalse(Hub.showsMyManuals(on: .fieldAssist, visible: visible(on: phone), phone: phone))
        }
    }

    func testATechnicianIsNotOfferedMyManuals() {
        let opened = technician(ManagedLockdown(opening: [.myManuals, .everyday], locking: [], closedTools: []))
        for phone in phones {
            XCTAssertFalse(visible(in: opened, on: phone).contains { $0.id == .myManuals })
            for host in [SettingsHubRowID.everyday, .fieldAssist] {
                XCTAssertFalse(Hub.showsMyManuals(on: host, visible: visible(in: opened, on: phone), phone: phone))
            }
        }
    }

    /// The Voice tab's "Add your first manual", which only a personal phone shows.
    func testTheVoiceTabsManualRouteStillLands() {
        XCTAssertEqual(Hub.route(.myManuals, visible: visible(on: personal)), .category(.myManuals))
        XCTAssertEqual(Hub.route(.myManuals, visible: visible(simpleMode: true, on: personal)), .category(.myManuals))
    }

    // MARK: - Things to Try

    func testThingsToTryIsTheFirstRowOfEveryday() {
        XCTAssertEqual(Hub.thingsToTryPlace(visible: visible(on: personal)), .everyday)
        XCTAssertEqual(Hub.thingsToTryPlace(visible: visible(in: administrator(), on: personal)), .everyday)
    }

    func testThingsToTryStaysReachableWhereEverydayIsNot() {
        XCTAssertEqual(Hub.thingsToTryPlace(visible: visible(simpleMode: true, on: personal)), .besideAbout,
                       "the Everyday row can be drawn in Simple Mode, with only My Manuals behind it")
        XCTAssertEqual(Hub.thingsToTryPlace(visible: visible(in: technician(), on: personal)), .besideAbout)
    }

    // MARK: - Opening a category from elsewhere

    func testEveryCategoryOpensAsItselfWhereItIsVisible() {
        let expert = Hub.visibleCategories(simpleMode: false, in: .unmanaged, on: personal, assistingPresent: true)
        for id in SettingsCategoryID.allCases {
            XCTAssertEqual(Hub.route(id, visible: expert), .category(id), id.rawValue)
        }
    }

    // MARK: - Assisting (Plan KW)

    func testAssistingIsDrawnOnlyWhereItIsTheOwners() {
        for phone in phones {
            XCTAssertFalse(rowIDs(on: phone).contains(.assisting))
            let expert = Hub.visibleRows(simpleMode: false, in: .unmanaged, on: phone, assistingPresent: true)
            XCTAssertEqual(expert.map(\.id).filter { $0 == .assisting }, [.assisting])
            XCTAssertEqual(expert.first { $0.id == .assisting }?.page, .category(.assisting))
            XCTAssertEqual(Hub.route(.assisting, visible: visible(on: phone)), .hub,
                           "a shortcut to Assisting on a phone that isn't an expert's lands on the hub")
        }
    }

    func testAssistingStaysInSimpleModeAndUnderEveryLockdown() {
        let contexts: [ManagedSettingsContext] = [
            .unmanaged, technician(), administrator(), ceilingsOnly,
            technician(ManagedLockdown(opening: [], locking: Set(SettingsCategoryID.allCases), closedTools: [])),
        ]
        for context in contexts {
            for simpleMode in [false, true] {
                let ids = Hub.visibleRows(simpleMode: simpleMode, in: context, on: personal, assistingPresent: true)
                    .map(\.id)
                XCTAssertTrue(ids.contains(.assisting), "simpleMode=\(simpleMode) \(context)")
            }
        }
    }

    func testAProfileCantLockAssisting() {
        let lockdown = ManagedLockdown(opening: [], locking: [.assisting], closedTools: [])
        XCTAssertFalse(lockdown.lockedCategories.contains(.assisting))
    }

    func testAShortcutDoesNotGetRoundSimpleModeOrALockdown() {
        let simple = visible(simpleMode: true, on: personal)
        for id in SettingsCategoryID.allCases {
            let expected: SettingsHub.Route = simple.contains { $0.id == id } ? .category(id) : .hub
            XCTAssertEqual(Hub.route(id, visible: simple), expected, id.rawValue)
        }
        XCTAssertEqual(Hub.route(.capture, visible: simple), .hub)
        XCTAssertEqual(Hub.route(.capture, visible: visible(in: technician(), on: personal)), .hub)
        XCTAssertEqual(Hub.route(.fieldAssist, visible: visible(in: technician(), on: personal)), .category(.fieldAssist))
    }

    // MARK: - The paths the app states

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: SettingsHubTests.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    /// No path may start at a row the hub no longer has.
    func testNoStatedPathStartsAtARowThatIsGone() {
        let gone = ["Connections", "Agentic Features", "AI & Personality", "Tools & Actions", "Voice & Triggers", "Capture & Streaming",
                    "Display & HUD", "Diagnostics & Support", "Camera, Recording & Streaming",
                    "AI Models", "Personas", "Services & Integrations", "Custom Vaults", "My Manuals"]
        let arrows = ["→", "›", ">"]
        for file in SourceTree.appFiles {
            // Every path searched for starts "Settings <arrow> ": a file without that has none of them.
            for arrow in arrows where file.mentions("Settings \(arrow) ") {
                for row in gone {
                    XCTAssertFalse(file.text.contains("Settings \(arrow) \(row)"),
                                   "\(file.name) says the path starts at \(row)")
                }
                XCTAssertFalse(file.text.contains("Settings \(arrow) Advanced \(arrow)"), file.name)
                XCTAssertFalse(file.text.contains("Assistant \(arrow) Agentic Features"), file.name)
            }
        }
    }

    func testAPathNamesTheRowThenALinkRow() {
        XCTAssertEqual(Hub.path(to: .voice), "Assistant > Voice & Triggers")
        XCTAssertEqual(Hub.path(to: .advanced), "Advanced & Support > Advanced")
        XCTAssertEqual(Hub.path(to: .intelligence), "Assistant")
        XCTAssertEqual(Hub.path(to: .tools), "Tools & Skills")
        XCTAssertEqual(Hub.path(to: .connections), "Tools & Skills")
        XCTAssertEqual(Hub.path(to: .capture), "Devices & Privacy")
        XCTAssertEqual(Hub.path(to: .diagnostics), "Advanced & Support")
        XCTAssertEqual(Hub.path(to: .myManuals), "Everyday > My Manuals")
    }

    /// Interpolated paths are not caught by the search above.
    func testNoPathIsBuiltFromACategoryTitle() {
        // Both searches end `\\(SettingsCatalog`; a file without it has neither.
        for file in SourceTree.appFiles where file.name != "SettingsHubRow.swift" && file.mentions("\\(SettingsCatalog") {
            XCTAssertFalse(file.text.contains("Settings > \\(SettingsCatalog"), file.name)
            XCTAssertFalse(file.text.contains("under \\(SettingsCatalog"), file.name)
        }
    }

    /// Traced by hand and then pinned: each step of the streaming path is a row on the step before.
    func testTheStreamingPathIsRealStepByStep() throws {
        let path = "Settings → Devices & Privacy → Camera, Recording & Streaming → Live Streaming"
        XCTAssertTrue(try Self.source("OpenGlasses/Sources/Services/BroadcastDestination.swift").contains(path))
        XCTAssertEqual(Hub.home(of: .capture, on: personal), .devicesPrivacy)
        XCTAssertEqual(Hub.row(.devicesPrivacy, on: personal).title, "Devices & Privacy")
        let capture = try Self.source("OpenGlasses/Sources/App/Views/SettingsCategoryScreens.swift")
        XCTAssertTrue(capture.contains("Label(\"Camera, Recording & Streaming\""))
        let services = try Self.source("OpenGlasses/Sources/App/Views/ServicesSettingsView.swift")
        XCTAssertTrue(services.contains("Text(\"Live Streaming\")"))
        XCTAssertTrue(services.contains("DisclosureGroup(\"How to go live\")"))
        XCTAssertTrue(services.contains("BystanderBlurSwitch(appState: appState)"))
    }

    func testTheOpenSetupAlertNamesTheSamePath() throws {
        let preview = try Self.source("OpenGlasses/Sources/App/Views/LivePreviewView.swift")
        XCTAssertTrue(preview.contains("In Settings, open Devices & Privacy, then Camera, Recording & Streaming, to find Live Streaming."))
        let voiceTab = try Self.source("OpenGlasses/Sources/App/Views/VoiceTab.swift")
        XCTAssertTrue(voiceTab.contains("appState.openSettings(.capture)"), "Open Setup lands on the page with that row")
        XCTAssertTrue(voiceTab.contains("appState.openSettings(.myManuals)"), "Add your first manual still goes there")
    }

    func testTheBlurAndToolPathsAreReal() throws {
        XCTAssertEqual(Hub.home(of: .devices, on: personal), .devicesPrivacy)
        XCTAssertEqual(Hub.home(of: .tools, on: personal), .connections)
        XCTAssertEqual(Hub.home(of: .voice, on: personal), .assistant)
        XCTAssertEqual(Hub.home(of: .advanced, on: personal), .advancedSupport)
        let hardware = try Self.source("OpenGlasses/Sources/App/Views/SettingsView.swift")
        XCTAssertTrue(hardware.contains("BystanderBlurSwitch(appState: appState)"), "in Hardware & Privacy")
        XCTAssertTrue(ScenarioSetupStep.turnOnTool.instruction.contains("under Tools & Skills, then Tools"))
    }
}
