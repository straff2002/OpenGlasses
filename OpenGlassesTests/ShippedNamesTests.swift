import XCTest
@testable import OpenGlasses

/// The modes and prompts the app ships are shown in the app's language, and what is stored never
/// changes with it (`ShippedNames`).
final class ShippedNamesTests: XCTestCase {

    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// The app's compiled strings for one language, whatever language the test runs in.
    private func strings(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
        return try XCTUnwrap(Bundle(path: path), language)
    }

    private func persona(id: String, name: String, isBuiltIn: Bool? = nil) -> Persona {
        Persona(id: id, name: name, wakePhrase: "hey test", alternativeWakePhrases: [],
                modelId: "", presetId: "", enabled: true, isBuiltIn: isBuiltIn)
    }

    // MARK: - Every shipped name goes through the catalog

    /// A mode added to `Config` without a line in `ShippedNames` would be drawn in English.
    func testEveryShippedModeHasItsNameInTheTable() {
        for mode in Config.builtInPersonaTemplates() {
            XCTAssertEqual(ShippedNames.modes[mode.id]?.key, mode.name,
                           "\(mode.name) is missing from ShippedNames.modes, or was renamed in one place only")
        }
        XCTAssertEqual(ShippedNames.modes.count, Config.builtInPersonaTemplates().count)
    }

    func testEveryLiveModeHasItsNameInTheTable() {
        let all = LiveAIMode.builtIn + LiveAIMode.watchModes
        for mode in all {
            XCTAssertEqual(ShippedNames.liveModes[mode.id]?.key, mode.name,
                           "\(mode.name) is missing from ShippedNames.liveModes, or was renamed in one place only")
        }
        XCTAssertEqual(ShippedNames.liveModes.count, all.count)
    }

    func testEveryShippedPromptHasItsNameInTheTable() {
        for preset in Config.builtInPresets() + Config.chineseBuiltInPresets() {
            XCTAssertNotNil(ShippedNames.presets[preset.id], "\(preset.name) is missing from ShippedNames.presets")
        }
    }

    func testEveryHomeActionHasItsNameInTheTable() {
        for action in HomeGridAction.builtIns {
            XCTAssertEqual(ShippedNames.homeActions[action.id].map(ShippedNames.english), action.label,
                           "\(action.label) is missing from ShippedNames.homeActions, or was renamed in one place only")
        }
        XCTAssertEqual(ShippedNames.homeActions.count, HomeGridAction.builtIns.count)
    }

    /// Every quick action the app ships: the first speed dial, travel, recording, My Manuals, Field
    /// Assist, each trade's tiles, and the ready-made ones to add.
    @MainActor
    private var shippedQuickActions: [QuickAction] {
        var actions: [QuickAction] = QuickAction.defaults
        actions += QuickAction.travelTemplates
        actions += [QuickAction.recordMeeting, QuickAction.myManuals]
        actions += QuickAction.fieldAssistActions
        for trade in FieldTrade.allCases { actions += QuickAction.tradeActions(for: trade) }
        actions += AdvancedQuickActionsView.templates
        return actions
    }

    @MainActor
    func testEveryShippedQuickActionHasItsNameInTheTable() {
        let actions = shippedQuickActions
        for action in actions {
            XCTAssertEqual(ShippedNames.quickActions[action.id].map(ShippedNames.english), action.label,
                           "\(action.label) is missing from ShippedNames.quickActions, or was renamed in one place only")
        }
        XCTAssertEqual(Set(ShippedNames.quickActions.keys), Set(actions.map(\.id)))
    }

    @MainActor
    func testEveryShippedScheduledTaskHasItsNameInTheTable() {
        let tasks = AgentScheduler.ScheduledTask.defaults
        for task in tasks {
            XCTAssertEqual(ShippedNames.scheduledTasks[task.id]?.key, task.name,
                           "\(task.name) is missing from ShippedNames.scheduledTasks, or was renamed in one place only")
        }
        XCTAssertEqual(ShippedNames.scheduledTasks.count, tasks.count)
    }

    @MainActor
    func testEveryShippedPlaybooksWordsAreInTheTable() {
        let playbooks = PlaybookStore.defaults
        for playbook in playbooks {
            var texts: Set<String> = [playbook.name]
            for step in playbook.steps { texts.formUnion([step.title, step.detail]) }
            texts.remove("")
            XCTAssertEqual(Set((ShippedNames.playbooks[playbook.id] ?? []).map(ShippedNames.english)), texts,
                           "\(playbook.name) and ShippedNames.playbooks differ")
        }
        XCTAssertEqual(Set(ShippedNames.playbooks.keys), Set(playbooks.map(\.id)))
    }

    /// The catalog holds every shipped name, translated, in every complete language.
    func testEveryShippedNameIsTranslatedInEveryCompleteLanguage() throws {
        let file = Self.repo.appendingPathComponent("OpenGlasses/Sources/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let entries = try XCTUnwrap(root["strings"] as? [String: [String: Any]])
        let names = Set(ShippedNames.modes.values.map(\.key)).union(ShippedNames.presets.values.map(\.key))
            .union(ShippedNames.modeSummaries.values.map(\.key))
            .union(ShippedNames.homeActions.values.map(\.key)).union(ShippedNames.quickActions.values.map(\.key))
            .union(ShippedNames.scheduledTasks.values.map(\.key))
            .union(ShippedNames.playbooks.values.flatMap { $0 }.map(\.key))
        for name in names.sorted() {
            let localizations = entries[name]?["localizations"] as? [String: [String: Any]] ?? [:]
            for language in LocalizationCatalogGuardTests.completeLanguages.keys.sorted() {
                let unit = localizations[language]?["stringUnit"] as? [String: Any]
                XCTAssertEqual(unit?["state"] as? String, "translated", "\(name) has no \(language) translation")
            }
        }
    }

    /// The gallery says what each mode does, not which phrase to learn.
    func testEveryShippedModeSaysWhatItIsFor() throws {
        XCTAssertEqual(Set(ShippedNames.modeSummaries.keys), Set(Config.builtInPersonaTemplates().map(\.id)))
        let chinese = try strings("zh-Hant")
        for mode in Config.builtInPersonaTemplates() {
            let summary = try XCTUnwrap(ShippedNames.modeSummary(id: mode.id, bundle: chinese), mode.name)
            XCTAssertNil(summary.range(of: "[A-Za-z]", options: .regularExpression), "\(mode.name): \(summary)")
        }
        XCTAssertNil(ShippedNames.modeSummary(id: UUID().uuidString))
        let sheet = try String(contentsOf: Self.repo.appendingPathComponent(
            "OpenGlasses/Sources/App/Views/PersonaPickerSheet.swift"), encoding: .utf8)
        XCTAssertFalse(sheet.contains(#"Text("Say \"\(template.wakePhrase)"#), "the modes to add are listed by what they do")
    }

    /// The compiled app really returns them: every mode in a Chinese app has a Chinese name.
    func testModesAreShownInTheAppsLanguage() throws {
        for language in ["zh-Hant", "zh-Hans", "ja", "ko"] {
            let bundle = try strings(language)
            for mode in Config.builtInPersonaTemplates() {
                let shown = ShippedNames.mode(id: mode.id, name: mode.name, bundle: bundle)
                XCTAssertFalse(shown.isEmpty)
                XCTAssertNil(shown.range(of: "[A-Za-z]", options: .regularExpression),
                             "\(mode.name) is shown as \(shown) in \(language)")
            }
        }
        XCTAssertEqual(ShippedNames.mode(id: "mode-museum-guide", name: "Museum Guide", bundle: try strings("zh-Hant")),
                       "博物館導覽")
    }

    /// A Traditional Chinese phone stores the prompts under their Simplified names; what is shown
    /// comes from the catalog.
    func testAShippedPromptIsShownInTheAppsOwnScript() throws {
        let stored = try XCTUnwrap(Config.chineseBuiltInPresets().first { $0.id == "preset-default" })
        XCTAssertEqual(stored.name, "默认")
        XCTAssertEqual(ShippedNames.preset(stored, bundle: try strings("zh-Hant")), "預設")
    }

    // MARK: - What somebody typed is shown as typed

    func testNamesTheWearerTypedAreNeverTranslated() throws {
        let chinese = try strings("zh-Hant")
        // Their own persona, under the same words as a mode.
        XCTAssertEqual(ShippedNames.mode(id: UUID().uuidString, name: "Museum Guide", bundle: chinese), "Museum Guide")
        // A shipped mode they renamed: it keeps its id and its built-in mark.
        XCTAssertEqual(ShippedNames.mode(id: "mode-museum-guide", name: "Aunty May", bundle: chinese), "Aunty May")
        // A shipped prompt they edited.
        let edited = PromptPreset(id: "preset-concise", name: "Concise", prompt: "Short.", isBuiltIn: false)
        XCTAssertEqual(ShippedNames.preset(edited, bundle: chinese), "Concise")
    }

    @MainActor
    func testTilesTasksAndPlaybooksSomebodyRenamedAreShownAsTyped() throws {
        let chinese = try strings("zh-Hant")
        XCTAssertEqual(ShippedNames.homeAction(id: "weather", label: "Rain?", bundle: chinese), "Rain?")
        XCTAssertEqual(ShippedNames.quickAction(id: "describe", label: "Look", bundle: chinese), "Look")
        XCTAssertEqual(ShippedNames.quickAction(id: UUID().uuidString, label: "Describe", bundle: chinese), "Describe")
        XCTAssertEqual(ShippedNames.scheduledTask(id: "calendar-check", name: "Diary", bundle: chinese), "Diary")
        XCTAssertEqual(ShippedNames.playbookText(id: "site-visit", text: "Say hello", bundle: chinese), "Say hello")
        XCTAssertEqual(ShippedNames.playbookText(id: "mine", text: "Site Visit", bundle: chinese), "Site Visit")
    }

    /// The recording tile has a catalog key of its own; the key itself is never shown.
    func testTheRecordingTileNeverShowsItsKey() throws {
        for language in ["zh-Hant", "de", "fr"] {
            let shown = ShippedNames.quickAction(id: "record-meeting", label: "Record", bundle: try strings(language))
            XCTAssertNotEqual(shown, "Record (a meeting)", language)
        }
        XCTAssertEqual(QuickAction.recordMeeting.displayName, "Record")
    }

    /// A word with two meanings has a key for each, such as "Plan (of care)". The part in brackets is
    /// for the translator, so no language may show it.
    func testAWordWithTwoMeaningsNeverShowsItsKey() throws {
        let words = ["Type (on the keyboard)", "Open (not locked)", "Stop (on a tour)", "Plan (of care)",
                     "Branches (of a supplier)", "Scheduled (jobs)", "Home (smart home)",
                     "off (a day without work)", "Off (a day without work)",
                     "Sleep (the assistant)", "Time (of day)"]
        for language in Bundle.main.localizations where language != "Base" {
            let bundle = try strings(language)
            for word in words {
                let shown = bundle.localizedString(forKey: word, value: nil, table: nil)
                XCTAssertFalse(shown.contains("("), "\(language) shows “\(shown)”")
            }
        }
        XCTAssertEqual(ShippedNames.playbookText(id: "patient-encounter", text: "Plan", bundle: try strings("ja")), "計画")
    }

    // MARK: - Storage

    /// The editors start from the shown name, so saving one untouched is not a rename.
    @MainActor
    func testSavingAnUnchangedTileOrTaskKeepsTheStoredName() throws {
        let tile = QuickAction.recordMeeting
        XCTAssertEqual(tile.storedLabel(typed: tile.displayName), "Record")
        XCTAssertEqual(tile.storedLabel(typed: "Tape"), "Tape")
        var task = try XCTUnwrap(AgentScheduler.ScheduledTask.defaults.first)
        let stored = task.name
        task.rename(to: " \(task.displayName) ")
        XCTAssertEqual(task.name, stored)
        task.rename(to: " Diary ")
        XCTAssertEqual(task.name, "Diary")
        XCTAssertEqual(task.displayName, "Diary")
    }

    /// Opening a mode's settings and saving them without touching the name is not a rename.
    func testSavingAnUnchangedNameKeepsTheStoredOne() {
        var mode = persona(id: "mode-museum-guide", name: "Museum Guide", isBuiltIn: true)
        mode.rename(to: " \(mode.displayName) ")
        XCTAssertEqual(mode.name, "Museum Guide")
        mode.rename(to: " Aunty May ")
        XCTAssertEqual(mode.name, "Aunty May")
        XCTAssertEqual(mode.displayName, "Aunty May")
    }

    func testInstallingAModeStoresItsEnglishName() {
        let defaults = UserDefaults.standard
        let before = defaults.data(forKey: "savedPersonas")
        defer { defaults.set(before, forKey: "savedPersonas") }
        Config.setSavedPersonas([persona(id: "mine", name: "Mine")])
        for mode in Config.builtInPersonaTemplates() { Config.installPersonaMode(mode) }
        XCTAssertEqual(Config.savedPersonas.dropFirst().map(\.name), Config.builtInPersonaTemplates().map(\.name))
    }

    // MARK: - Both names work by voice

    /// Somebody says the name on the tile, or the English one they already used.
    @MainActor
    func testAShippedTileIsFoundByEitherName() {
        let actions = [
            QuickAction(id: "describe", label: "Describe", icon: "eye", type: .prompt, promptText: "a"),
            QuickAction(id: "mine", label: "Describe the garden", icon: "leaf", type: .prompt, promptText: "b"),
        ]
        let shown = { (action: QuickAction) in action.id == "describe" ? "Beschreiben" : action.label }
        XCTAssertEqual(QuickActionTool.match("beschreiben", in: actions, shown: shown)?.id, "describe")
        XCTAssertEqual(QuickActionTool.match("Describe", in: actions, shown: shown)?.id, "describe")
        XCTAssertEqual(QuickActionTool.match("describe the garden", in: actions, shown: shown)?.id, "mine",
                       "a whole name wins over part of another")
        XCTAssertNil(QuickActionTool.match("lights", in: actions, shown: shown))
    }

    @MainActor
    func testAShippedPlaybookIsFoundByEitherName() {
        let playbooks = [Playbook(id: "site-visit", name: "Site Visit")]
        let shown = { (_: Playbook) in "Vor-Ort-Termin" }
        XCTAssertEqual(PlaybookStore.match("vor-ort", in: playbooks, shown: shown)?.id, "site-visit")
        XCTAssertEqual(PlaybookStore.match("site visit", in: playbooks, shown: shown)?.id, "site-visit")
        XCTAssertNil(PlaybookStore.match("recipe", in: playbooks, shown: shown))
    }

    func testSiriStillKnowsTheEnglishNameOfATranslatedPlaybook() {
        let harvested = CapabilityHarvester.harvest(
            playbooks: [(id: "site-visit", name: "Vor-Ort-Termin"), (id: "mine", name: "Closing up")],
            storedPlaybookNames: ["site-visit": "Site Visit", "mine": "Closing up"])
        var config = SiriExposureConfig()
        config.enabledCapabilityIds = Set(harvested.map(\.id))
        let catalog = SiriActionCatalog(config: config, harvested: harvested)
        XCTAssertEqual(catalog.entries(matching: "site visit").map(\.displayName), ["Vor-Ort-Termin"])
        XCTAssertEqual(catalog.entries(matching: "vor-ort").map(\.displayName), ["Vor-Ort-Termin"])
        XCTAssertEqual(catalog.entry(id: "capability:playbook:mine")?.synonyms, [])
    }

    // MARK: - No screen goes back to the stored name

    /// `persona.name`, `template.name` and a prompt's `.name` are the stored names. A screen, a
    /// menu or a spoken line reading one of them shows English to everybody.
    func testNothingShowsTheStoredName() throws {
        let persona = #"\b[pP]ersonas?(\[\w+\])?\??\.name\b|\bactivePersona\.map \{[^}]*\$0\.name\b"#
        let preset = #"savedPresets\.first \{[^}]*\}\?\.name\b"#
        // Storage and files keep the stored name; a tour's name is always one somebody typed.
        let storage: Set<String> = ["ShippedNames.swift", "Config.swift", "ProjectBundle.swift", "ReceivedTour.swift",
                                    "TourFileService.swift", "TourDraftWording.swift", "UITestTourFile.swift"]
        // Screens where `template` is a mode or `preset` is a prompt.
        let more = ["PersonaPickerSheet.swift": #"|\btemplate\.name\b"#, "PersonasView.swift": #"|\bpreset\.name\b"#,
                    "PromptPresetsView.swift": #"|\bpreset\.name\b"#]
        let sources = Self.repo.appendingPathComponent("OpenGlasses/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0
        for case let file as URL in files
        where file.pathExtension == "swift" && !storage.contains(file.lastPathComponent) {
            scanned += 1
            let source = try String(contentsOf: file, encoding: .utf8)
            let pattern = try NSRegularExpression(pattern: persona + "|" + preset + (more[file.lastPathComponent] ?? ""))
            for match in pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                let found = (source as NSString).substring(with: match.range)
                XCTFail("\(file.lastPathComponent): “\(found)” is the stored name; show displayName")
            }
        }
        XCTAssertGreaterThan(scanned, 500)
    }
}
