import XCTest
@testable import OpenGlasses

/// Plan OI — our unfinished features: one list, and off means off.
final class ExperimentalFeatureTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suite = "ExperimentalFeatureTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        ExperimentalFeaturePolicy.includedForTesting = nil
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var ours: [ExperimentalFeature] { ExperimentalFeature.allCases.filter { $0.metaFeature == nil } }
    private var switches: [ExperimentalFeature] { ExperimentalFeature.allCases.filter { $0.storage != nil } }

    // MARK: - Off means off

    func testEverySwitchReadsOffInABuildWithoutThemWhateverIsSaved() {
        XCTAssertGreaterThan(switches.count, 8)
        for feature in switches {
            ExperimentalFeaturePolicy.setOn(feature, true, defaults: defaults)
            XCTAssertFalse(ExperimentalFeaturePolicy.isOn(feature, included: false, defaults: defaults), feature.rawValue)
            // The choice is left alone, so the next build with them has it back.
            XCTAssertTrue(ExperimentalFeaturePolicy.isOn(feature, included: true, defaults: defaults), feature.rawValue)
        }
        for feature in ExperimentalFeature.allCases {
            XCTAssertFalse(ExperimentalFeaturePolicy.isOn(feature, included: false, defaults: defaults), feature.rawValue)
        }
    }

    /// Which start on is the owner's choice (2026-12-27), so the list is written down. Untouched,
    /// each reads as it starts; turned off, it stays off; and a build without them has none on.
    func testTheOnesThatStartOnAreTheListedOnesAndEveryOneGoesOff() {
        let startOn: Set<ExperimentalFeature> = [
            .manualQueryVariants, .manualQueryRewrite, .ownCharacter, .openAIGPTLive,
            .unaskedOnOpenAIRealtime, .unaskedOnGeminiLive, .ownAgents,
        ]
        XCTAssertEqual(Set(ExperimentalFeature.allCases.filter(\.startsOn)), startOn)
        for feature in switches {
            XCTAssertEqual(ExperimentalFeaturePolicy.isOn(feature, included: true, defaults: defaults),
                           startOn.contains(feature), feature.rawValue)
            XCTAssertFalse(ExperimentalFeaturePolicy.isOn(feature, included: false, defaults: defaults), feature.rawValue)
            ExperimentalFeaturePolicy.setOn(feature, true, defaults: defaults)
            XCTAssertTrue(ExperimentalFeaturePolicy.isOn(feature, included: true, defaults: defaults), feature.rawValue)
            ExperimentalFeaturePolicy.setOn(feature, false, defaults: defaults)
            XCTAssertFalse(ExperimentalFeaturePolicy.isOn(feature, included: true, defaults: defaults), feature.rawValue)
        }
    }

    /// The app's own readers, in the standard defaults.
    func testTheSettingsTheAppReadsFollowTheBuild() {
        let standard = UserDefaults.standard
        let keys = switches.compactMap { $0.storage?.key }
        let saved = keys.map { ($0, standard.object(forKey: $0)) }
        defer { for (key, value) in saved { standard.set(value, forKey: key) } }
        for feature in switches { ExperimentalFeaturePolicy.setOn(feature, true) }

        func read() -> [Bool] {
            [Config.mediaTriggerEnabled, Config.standbyClaimMode == .pauseThenResume, Config.wakeSpeechGateEnabled,
             Config.acousticEndOfTurnEnabled, Config.dictationVoiceProcessingEnabled,
             Config.talkOverLoudspeakerEnabled, Config.geminiLiveStartSensitivity == .low, Config.manualQueryVariantsEnabled,
             Config.manualQueryRewriteEnabled, Config.ownCharacterEnabled,
             GPTLiveConnection.isOffered, Config.watchRouteSwitches.isOn(.openAIRealtimeAsk),
             Config.watchRouteSwitches.isOn(.geminiProactiveVideo), Config.agentAddressesEnabled]
        }
        XCTAssertEqual(read().count, switches.count, "a switch was added: read it here too")
        ExperimentalFeaturePolicy.includedForTesting = false
        XCTAssertEqual(read(), Array(repeating: false, count: switches.count))
        ExperimentalFeaturePolicy.includedForTesting = true
        XCTAssertEqual(read(), Array(repeating: true, count: switches.count))
    }

    /// The saved names are the app's own, so a choice from an earlier build still reads.
    func testTheSavedChoicesAreTheOnesTheFeaturesUse() {
        XCTAssertEqual(ExperimentalFeature.templePauseAfterTap.storage,
                       .choice(key: "standbyClaimMode", on: StandbyClaimPolicy.Mode.pauseThenResume.rawValue,
                               off: StandbyClaimPolicy.Mode.keepPlaying.rawValue))
        XCTAssertEqual(ExperimentalFeature.geminiLessSensitiveStart.storage,
                       .choice(key: "geminiLiveStartSensitivity", on: GeminiLiveStartSensitivity.low.rawValue,
                               off: GeminiLiveStartSensitivity.high.rawValue))
        XCTAssertEqual(ExperimentalFeature.templeTaps.storage?.key, TempleGestureSettingsMigration.legacyEnabledKey)
    }

    // MARK: - The list

    func testEveryFeatureIsInOneAreaWithANameAndAUniqueSearchEntry() {
        let byArea = ExperimentalArea.allCases.flatMap(ExperimentalFeature.features(in:))
        XCTAssertEqual(byArea.count, ExperimentalFeature.allCases.count)
        XCTAssertEqual(Set(byArea), Set(ExperimentalFeature.allCases))
        XCTAssertEqual(Set(ExperimentalFeature.allCases.map(\.indexID)).count, ExperimentalFeature.allCases.count)
        for feature in ExperimentalFeature.allCases {
            XCTAssertFalse(feature.title.isEmpty, feature.rawValue)
            XCTAssertFalse(feature.title.lowercased().contains("experimental"), "the section's header says it")
            XCTAssertEqual(SettingsIndex.entry(feature.indexID)?.title, feature.title)
        }
        // A switch says what it does; Temple Taps has a screen for that.
        for feature in switches where feature != .templeTaps { XCTAssertFalse(feature.info.isEmpty, feature.rawValue) }
        for area in ExperimentalArea.allCases { XCTAssertFalse(area.title.isEmpty) }
    }

    /// The text says what a feature does, never how finished it is (owner, 2026-12-20). The header is
    /// the only word on that.
    func testTheWordsSayWhatEachFeatureDoes() throws {
        let hedges = ["until tuned", "until it is tuned", "being worked on", "stop working", "untested", "not yet tested"]
        let views = try XCTUnwrap(SourceTree.appSource("App/Views/ExperimentalFeatureViews.swift"))
        for hedge in hedges {
            for feature in ExperimentalFeature.allCases {
                XCTAssertFalse(feature.info.lowercased().contains(hedge), "\(feature.rawValue): \(hedge)")
            }
            XCTAssertFalse(views.mentions(hedge), hedge)
        }
    }

    func testEveryMetaFeatureIsInTheListUnderTheNameItsSwitchHas() throws {
        XCTAssertEqual(Set(ExperimentalFeature.allCases.compactMap(\.metaFeature)),
                       Set(DATExperimentalPolicy.Feature.allCases))
        let rows = try XCTUnwrap(SourceTree.appSource("Glasses/Experimental/DATExperimentalSettingsRows.swift")).text
        for feature in ExperimentalFeature.allCases where feature.metaFeature != nil {
            XCTAssertEqual(feature.area, .glasses, feature.rawValue)
            XCTAssertNil(feature.storage, "Meta's are saved by DATExperimentalPolicy")
            XCTAssertTrue(rows.contains("Toggle(\"\(feature.title)\""), feature.title)
        }
    }

    // MARK: - Who sees them

    func testTheSectionsAreDrawnOnlyInABuildThatHasThemAndOnlyWhereAdvancedIs() {
        let phone = SettingsHubPhone(glassesSupported: true)
        func shown(_ included: Bool, simple: Bool = false, _ context: ManagedSettingsContext = .unmanaged) -> Bool {
            ExperimentalFeaturePolicy.sectionsShown(included: included, simpleMode: simple, in: context, on: phone)
        }
        XCTAssertTrue(shown(true))
        XCTAssertFalse(shown(false))
        XCTAssertFalse(shown(true, simple: true))
        XCTAssertFalse(shown(true, SettingsIndexTests.technician()))
        XCTAssertTrue(shown(true, SettingsIndexTests.technician(
            ManagedLockdown(opening: [.advanced], locking: [], closedTools: []))))
        XCTAssertTrue(shown(true, SettingsIndexTests.administrator()))
    }

    func testSearchFindsThemOnlyWhereTheirSectionsAre() {
        func found(_ conditions: SettingsSearchConditions) -> Set<String> {
            Set(SettingsSearch.results(for: "experimental", in: conditions).map(\.id))
        }
        let ourIDs = Set(ours.map(\.indexID)).union(["experimental-features"])
        let metaIDs = Set(ExperimentalFeature.allCases.filter { $0.metaFeature != nil }.map(\.indexID))
        let with = found(SettingsSearchConditions(agentMode: true, experimental: true, agentRelayPresent: true))
        XCTAssertTrue(with.isSuperset(of: ourIDs), "\(ourIDs.subtracting(with))")
        let agents = ExperimentalFeature.ownAgents.indexID
        XCTAssertFalse(found(SettingsSearchConditions(agentMode: true, experimental: true)).contains(agents), "no relay")
        XCTAssertFalse(found(SettingsSearchConditions(experimental: true, agentRelayPresent: true)).contains(agents),
                       "Agent Mode is off")
        XCTAssertTrue(with.isDisjoint(with: metaIDs), "ours never bring Meta's in")
        XCTAssertTrue(found(SettingsSearchConditions(experimental: true, metaExperimental: true)).isSuperset(of: metaIDs))
        for without in [SettingsSearchConditions(),
                        SettingsSearchConditions(simpleMode: true, experimental: true, metaExperimental: true),
                        SettingsSearchConditions(context: SettingsIndexTests.technician(), experimental: true,
                                                 metaExperimental: true)] {
            XCTAssertTrue(found(without).isDisjoint(with: ourIDs.union(metaIDs)))
        }
    }

    // MARK: - Support report

    func testTheReportLineSaysWhatIsInAndOn() {
        typealias Policy = ExperimentalFeaturePolicy
        XCTAssertEqual(Policy.reportLine(included: false, stamped: false, on: []),
                       "Experimental features: not in this build")
        XCTAssertEqual(Policy.reportLine(included: true, stamped: true, on: []),
                       "Experimental features: in this build · on: none")
        XCTAssertEqual(Policy.reportLine(included: true, stamped: true, on: [.templeTaps, .wakeSpeechGate]),
                       "Experimental features: in this build · on: templeTaps, wakeSpeechGate")
        XCTAssertEqual(Policy.reportLine(included: false, stamped: true, on: []),
                       "Experimental features: not in this build · stamp disagrees (Info.plist says YES)")
    }

    func testTheBuildLineSaysWhichExperimentalFeaturesAreIn() {
        var identity = AppBuildIdentity(version: "1", build: "2", commit: nil, channel: .testFlight, bundleID: "b")
        XCTAssertFalse(identity.summary.contains("experimental"))
        identity.experimental = true
        XCTAssertTrue(identity.summary.contains("TestFlight · experimental features · "))
        identity.datExperimental = true
        XCTAssertTrue(identity.summary.contains("TestFlight · DAT experimental · "))
    }
}

/// Keeps our unfinished features out of a build that leaves them out (Plan OI P0).
final class ExperimentalFeatureGuardTests: XCTestCase {

    private static let laneSpec = "project.avenkin-experimental.yml"
    private static let policyFile = "Services/ExperimentalFeatures/ExperimentalFeaturePolicy.swift"
    private static let listFile = "Services/ExperimentalFeatures/ExperimentalFeature.swift"

    private func text(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    /// Where a saved key may be written out besides the list, and why.
    private static let keyExemptions: [String: String] = [
        "Services/Triggers/TempleAction.swift": "the one-time carry-over of the old switch's taps",
    ]

    /// A saved switch read anywhere but through the policy would keep running in a build without it.
    func testNoExperimentalKeyIsNamedOutsideTheList() {
        let keys = ExperimentalFeature.allCases.compactMap { $0.storage?.key }
        XCTAssertGreaterThan(keys.count, 8)
        for file in SourceTree.appSources() where file.path != Self.listFile && Self.keyExemptions[file.path] == nil {
            for key in keys where file.mentions("\"\(key)\"") {
                XCTFail("\(file.path) names \"\(key)\": read it through ExperimentalFeaturePolicy")
            }
        }
    }

    func testTheConditionAndTheTestSeamAreOnlyInThePolicy() {
        for file in SourceTree.appSources() where file.path != Self.policyFile {
            XCTAssertFalse(file.mentions("#if AVENKIN_EXPERIMENTAL"), file.path)
            XCTAssertFalse(file.mentions("includedForTesting"), "\(file.path): tests only")
        }
    }

    func testOnlyTheLaneSpecTurnsThemOn() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: SourceTree.repoRoot.path)
            .filter { $0.hasPrefix("project.") && ($0.hasSuffix(".yml") || $0.hasSuffix(".yml.example")) }
        XCTAssertTrue(names.contains(Self.laneSpec))
        for name in names {
            let spec = try text(name)
            let isLane = name == Self.laneSpec
            XCTAssertEqual(spec.contains("-D AVENKIN_EXPERIMENTAL"), isLane, name)
            XCTAssertEqual(spec.contains(#" AVENKIN_EXPERIMENTAL: "YES""#), isLane, name)
        }
        let base = try text("project.base.yml")
        XCTAssertTrue(base.contains(#" AVENKIN_EXPERIMENTAL: "NO""#))
        XCTAssertTrue(base.contains("$(AVENKIN_EXPERIMENTAL_FLAGS)\""), "the condition reaches the compiler")
    }

    func testTheGeneratorAddsThemUnlessToldNotToAndNeverToThePhoneOnlyProduct() throws {
        let script = try text("Scripts/generate-xcodeproj.sh")
        XCTAssertTrue(script.contains("""
            if [[ "$phone_only" == "1" ]]; then
              experimental="${AVENKIN_EXPERIMENTAL:-0}"
            else
              experimental="${AVENKIN_EXPERIMENTAL:-1}"
            fi
            """), "in unless left out, and out of the store product")
        XCTAssertTrue(script.contains(#"if [[ "$dat_experimental" == "1" && "$experimental" == "0" ]]; then"#))
        XCTAssertTrue(script.contains("if [[ \"$experimental\" == \"1\" ]]; then\n    echo \"  - \(Self.laneSpec)\""))
        XCTAssertEqual(script.components(separatedBy: Self.laneSpec).count - 1, 1)
        XCTAssertTrue(script.contains("if [[ \"$experimental\" == \"1\" && \"$phone_only\" == \"1\" ]]; then"))
        XCTAssertFalse(script.contains(#"dat_experimental="${AVENKIN_EXPERIMENTAL"#), "ours never bring Meta's in")
    }

    func testTheStampIsCarriedByTheInfoPlistAndAgreesWithThisBuild() throws {
        let data = try Data(contentsOf: SourceTree.repoRoot.appendingPathComponent("OpenGlasses/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist[AppBuildIdentity.experimentalKey] as? String, "$(AVENKIN_EXPERIMENTAL)")
        XCTAssertEqual(AppBuildIdentity.current.experimental, ExperimentalFeaturePolicy.isCompiledIn)
    }

    /// Meta's lane always has ours, so a build with Meta's compiled in has ours compiled in too.
    func testMetasLaneIncludesOurs() {
        if DATExperimentalPolicy.isCompiledIn { XCTAssertTrue(ExperimentalFeaturePolicy.isCompiledIn) }
    }

    /// Each area's screen ends with its section.
    func testEveryAreaScreenDrawsItsSection() throws {
        let screens: [(area: String, file: String)] = [
            (".glasses", "App/Views/SettingsView.swift"), (".voice", "App/Views/SettingsScreens.swift"),
            (".myManuals", "App/Views/MyManualsView.swift"), (".lookAndFeel", "App/Views/SettingsScreens.swift"),
            (".models", "App/Views/SettingsScreens.swift"),
            (".agentMode", "App/Views/AgenticFeaturesView.swift"),
        ]
        for (area, file) in screens {
            let source = try XCTUnwrap(SourceTree.appSource(file))
            XCTAssertTrue(source.mentions("ExperimentalSection(appState: appState, area: \(area))"), file)
        }
        XCTAssertTrue(try XCTUnwrap(SourceTree.appSource("App/Views/ModelFormView.swift"))
            .mentions("ExperimentalOnly { localNetworkScan }"))
    }
}
