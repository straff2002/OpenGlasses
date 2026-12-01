import XCTest
@testable import OpenGlasses

/// Plan MV P0: what a heading says, read whole or not at all, and which units a fact is for.
final class FactScopeTests: XCTestCase {

    private var reader: FactHeadingReader!
    private var index: VaultModelIndex!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let set = try ManualFactSupport.lennox()
        reader = FactHeadingReader(vocabulary: set.vocabulary, models: set.models)
        index = try ManualFactSupport.lennoxIndex()
    }

    override func tearDown() {
        reader = nil
        index = nil
        super.tearDown()
    }

    private func names(_ models: [FactModelList.Model]) -> [String] { models.map(\.name) }

    private func read(_ text: String, under label: String? = "Firing rate") -> FactHeadingReader.Result {
        reader.read(text, at: .row(label: label))
    }

    // MARK: - Headings read in full

    func testTheManifoldRows() {
        let expected: [(String, String, FactScope.Reading)] = [
            ("Low, all models except 090XV60C", "low fire", .allExcept(["090XV60C"])),
            ("Low, 090XV60C natural gas", "low fire natural gas", .only(["090XV60C"])),
            ("Low, 090XV60C LP", "low fire LP", .only(["090XV60C"])),
            ("High, all models", "high fire", .all),
        ]
        for (row, conditions, scope) in expected {
            let result = read(row)
            XCTAssertTrue(result.isRead, row)
            XCTAssertEqual(result.conditions.map(\.value).joined(separator: " "), conditions, row)
            XCTAssertEqual(result.scope.reading, scope, row)
        }
        XCTAssertEqual(names(read("Low, all models except 090XV60C").scope.excluded), ["SLP99UH090XV60CK"])
        XCTAssertEqual(read("Low, all models except 090XV60C").scope.covered.count, 5)
        XCTAssertEqual(names(read("Low, 090XV60C LP").scope.covered), ["SLP99UH090XV60CK"])
        XCTAssertEqual(read("Low, 090XV60C LP").scope.excluded.count, 5)
    }

    func testTheUnitRows() {
        let group = read("-090", under: "Unit")
        XCTAssertEqual(group.scope.reading, .only(["090"]))
        XCTAssertEqual(names(group.scope.covered), ["SLP99UH090XV36CK", "SLP99UH090XV48CK", "SLP99UH090XV60CK"])
        let list = read("-070, -090XV36C/48C, -110, -135", under: "Unit")
        XCTAssertEqual(list.scope.reading, .only(["070", "090XV36C", "090XV48C", "110", "135"]))
        XCTAssertEqual(names(list.scope.excluded), ["SLP99UH090XV60CK"])
        XCTAssertEqual(names(read("-090XV36C/48C", under: "Unit").scope.covered), ["SLP99UH090XV36CK", "SLP99UH090XV48CK"])
        XCTAssertEqual(names(read("SLP99UHXV-070-36B", under: "Model").scope.covered), ["SLP99UH070XV36BK"])
    }

    func testTheFitsCells() {
        XCTAssertEqual(reader.read("All models", at: .models).scope.reading, .all)
        XCTAssertEqual(reader.read("070, 110, 135", at: .models).scope.reading, .only(["070", "110", "135"]))
        XCTAssertFalse(reader.read("070 (B width)", at: .models).isRead)
    }

    func testTheColumns() {
        let column = FactHeadingReader.Place.column(unit: nil)
        let expected: [(String, String, String, String?)] = [
            ("Line pressure, in. w.c.", "line pressure", "", "in. w.c."),
            ("Manifold, natural gas", "manifold pressure", "natural gas", nil),
            ("Manifold, LP/propane", "manifold pressure", "LP", nil),
            ("Operating pressure signal (Delta P)", "operating pressure signal", "", nil),
            ("LP, 2 cu ft dial", "", "LP 2 cubic foot dial", nil),
            ("High fire CO2 % natural", "carbon dioxide", "high fire natural gas", "%"),
        ]
        for (heading, quantity, conditions, unit) in expected {
            let result = reader.read(heading, at: column)
            XCTAssertTrue(result.isRead, heading)
            XCTAssertEqual(result.quantities.joined(), quantity, heading)
            XCTAssertEqual(result.conditions.map(\.value).joined(separator: " "), conditions, heading)
            XCTAssertEqual(result.unit, unit, heading)
        }
        let unknown = reader.read("Expected VAC", at: column)
        XCTAssertFalse(unknown.isRead)
        XCTAssertEqual(unknown.unit, "VAC")
        XCTAssertTrue(reader.read("Code", at: column).isPlain)
    }

    // MARK: - Near misses

    /// Each is one word, sign or marker away from a heading that reads. None may limit anything,
    /// and none may be taken for all models.
    func testAHeadingWithAnythingLeftOverIsUnread() {
        let rows = [
            "Low, all other models", "Not all models", "All", "Almost all models", "All models above 4,500 ft",
            "Low, all models*", "Low, 090XV60C with kit 20A88", "Low, 090XV60C and larger", "except 090XV60C",
            "Low, 090XV60C, all models", "All models except the kit", "All models except",
            // A range of models isn't a list of its ends.
            "090XV36C \u{2013} 090XV60C", "090XV36C - 090XV60C", "090XV36C to 090XV60C",
            // The condition may go with the exception, or with one of the models.
            "Low, all models except 090XV60C natural gas", "090XV36C, 090XV60C natural gas",
            "090XV36C low fire, 090XV60C",
            // Both values of one condition, and a range of them.
            "Natural gas and LP", "Low to high", "High altitude", "Low, medium",
            // Models the vault doesn't list.
            "Low, 090XV60D", "Low, 1090XV60C", "Low, 090XV60CX", "Low, XV60C", "Low, 090XV6", "Low, 060C",
            "090XV36C/61C", "090XV36C/8C", "090XV36C/B",
            // Digits alone are a group only under a heading for models.
            "-090", "090", "-40",
        ]
        for row in rows {
            let result = read(row)
            XCTAssertFalse(result.isRead, row)
            XCTAssertEqual(result.scope, .unread, row)
            XCTAssertEqual(result.conditions, [], row)
        }
        for row in ["-045", "-060", "36", "-99", "090 and up", "-070 to -135", "-070\u{2013}-135"] {
            XCTAssertEqual(read(row, under: "Unit").scope, .unread, row)
        }
    }

    func testLowSideIsNotLowFire() {
        XCTAssertEqual(read("Low side").conditions, [])
        XCTAssertFalse(read("Low side").isRead)
        XCTAssertFalse(read("Low", under: "Pressure").isRead, "low means low fire only under its own heading")
        XCTAssertTrue(read("Low").isRead)
        XCTAssertFalse(read("Natural draft", under: "Vent").isRead)
    }

    // MARK: - Titles

    func testTitles() {
        let expected: [(String, FactScope.Reading, String, Bool)] = [
            ("Manifold pressure and operating pressure signal (Delta P) \u{2014} TABLE 39 SM p.67", .unstated, "", true),
            ("Low GWP refrigerant detection, R-454B (E150\u{2013}E164, E390)", .unstated, "", true),
            ("Models \u{2014} SLP99UHVK series (Dave Lennox Signature Collection, R-454B units)", .unstated, "", true),
            ("Unit size codes (integrated control, II p.70)", .unstated, "", true),
            ("Manifold pressure, 090XV60C only", .only(["090XV60C"]), "", true),
            ("Manifold pressure \u{2014} all models except 090XV60C", .allExcept(["090XV60C"]), "", true),
            ("Manifold pressure, LP", .unstated, "LP", true),
            ("Units other than 090XV60C", .unread, "", false),
            ("LP conversion", .unread, "", false),
            ("Not for, 090XV60C", .unread, "", false),
            // A part read in full accounts for its own "only"; one beside it doesn't.
            ("Pressures, 090XV60C only", .only(["090XV60C"]), "", true),
            ("Pressures, all models except 090XV60C", .allExcept(["090XV60C"]), "", true),
            ("Pressures other than for, 090XV60C only", .unread, "", false),
            ("Pressures, only, 090XV60C", .unread, "", false),
            ("Pressures and settings, LP", .unread, "", false),
            ("Pressures for 090XV60C", .unread, "", false),
            ("Pressures, 090XV60D", .unread, "", false),
            ("Pressures for the 090 models", .unread, "", false),
            ("Pressures, 090XV36C \u{2013} 090XV60C", .unread, "", false),
            ("Horizontal installations only", .unread, "", false),
            ("Natural gas, LP", .unread, "", false),
        ]
        for (heading, scope, conditions, isRead) in expected {
            let title = reader.readTitle(heading)
            XCTAssertEqual(title.scope.reading, scope, heading)
            XCTAssertEqual(title.conditions.map(\.value).joined(separator: " "), conditions, heading)
            XCTAssertEqual(title.isRead, isRead, heading)
        }
    }

    func testAModelsOwnSectionIsForThatModel() throws {
        let heading = try XCTUnwrap(index.models.first { $0.name == "SLP99UH090XV60CK" }?.heading)
        XCTAssertEqual(names(reader.readTitle(heading).scope.covered), ["SLP99UH090XV60CK"])
    }

    private let invented = VaultModelIndex(vaultName: "Invented",
                                           files: [("models.md", ManualFactSupport.inventedModels)])

    /// A heading that names a model beside other words is a topic. It isn't another model, so the
    /// model it names can still be told for certain and gets its own values.
    func testATopicThatNamesAModelIsNotAnotherModel() throws {
        let set = try ManualFactSupport.invented(
            "## Pressures, QX4100A only\n| Firing rate | Manifold pressure, psi |\n|---|---|\n| High | 0.1 |\n")
        XCTAssertEqual(set.models.models.map(\.name), ["QX4100A", "ZT5200B"])
        XCTAssertEqual(set.models.model(spelled: "QX-4100A")?.name, "QX4100A")
        let fact = try XCTUnwrap(set.facts.first)
        XCTAssertEqual(fact.scope.applies(to: ManualFactSupport.identity("QX4100A", in: invented)), .applies)
        XCTAssertEqual(fact.scope.applies(to: ManualFactSupport.identity("ZT5200B", in: invented)), .excluded)
    }

    /// A kit's section names no unit, so its values are never hidden from one: the standard value
    /// must not be given alone to a unit that may have the kit.
    func testAKitsSectionHidesNothing() throws {
        for heading in ["Conversion kit KT2088A", "KT2088A, high altitude kit", "Manifold pressure, kit KT2088A"] {
            try checkNothingIsHidden(by: heading)
        }
    }

    private func checkNothingIsHidden(by heading: String) throws {
        func table(_ value: String) -> String {
            "| Firing rate | Manifold pressure, psi |\n|---|---|\n| High | \(value) |\n"
        }
        let set = try ManualFactSupport.invented(
            "## Manifold pressure\n" + table("0.1") + "\n## \(heading)\n" + table("0.2"))
        XCTAssertEqual(set.models.models.map(\.name), ["QX4100A", "ZT5200B"], heading)
        XCTAssertEqual(set.facts.map(\.printed), ["0.1", "0.2"], heading)
        let unit = ManualFactSupport.identity("QX4100A", in: invented)
        XCTAssertEqual(set.facts.map { $0.scope.applies(to: unit) }, [.applies, .unread], heading)
        let outcome = set.resolver.resolve(.init(turn: "What's the manifold pressure on high fire?", equipment: unit))
        if case .fact(let fact, _) = outcome { XCTFail("\(heading): gave \(fact.printed) alone") }
    }

    /// Two topics that share a spelling leave the model uncertain, and neither limits its tables.
    func testTopicsThatShareAModelLimitNothing() {
        func section(_ heading: String, _ value: String) -> String {
            "## \(heading)\n| Firing rate | Manifold pressure, psi |\n|---|---|\n| High | \(value) |\n"
        }
        let files: [(filename: String, contents: String)] = [
            ("values.md", section("QX4100A furnace", "0.1") + "\n" + section("QX4100A settings", "0.2")),
        ]
        let set = ManualFactSet(vaultName: "Invented", files: files, template: .hvacR)
        XCTAssertEqual(set.facts.count, 2)
        let unit = ManualFactSupport.identity("QX4100A", in: VaultModelIndex(vaultName: "Invented", files: files))
        for fact in set.facts { XCTAssertEqual(fact.scope.applies(to: unit), .unread, fact.printed) }
        // The vault still names machines, so one it doesn't name isn't covered by it.
        let other = EquipmentRecognition.identity(stated: "58MVB080", resolution: .unmatched, source: .spoken)
        XCTAssertTrue(set.models.isEmpty)
        XCTAssertTrue(set.models.isUncovered(other))
        XCTAssertEqual(set.resolver.resolve(.init(turn: "What's the manifold pressure?", equipment: other)),
                       .nothing(.unitNotCovered))
    }

    // MARK: - The model list

    func testGroupsAreTheDigitsAfterTheSeries() {
        XCTAssertEqual(reader.models.stem, "SLP99UH")
        XCTAssertEqual(reader.models.group("070").map(\.name), ["SLP99UH070XV36BK"])
        for digits in ["36", "60", "060", "99", "90", "09", "0"] { XCTAssertEqual(reader.models.group(digits), [], digits) }
        XCTAssertTrue(reader.models.namesSeries("SLP99UHVK"))
        XCTAssertTrue(reader.models.namesSeries("SLP99UHXV"), "every model's heading lists it")
        XCTAssertFalse(reader.models.namesSeries("SLP99UH090"))
        XCTAssertNil(reader.models.model(spelled: "SLP99UHXV"))
    }

    // MARK: - applies(to:)

    private func scope(_ part: FactScope.Part) -> FactScope { FactScope(parts: [part], list: reader.models) }

    /// Every spelling that belongs to one model gives that model's answer, in both directions, said
    /// aloud or read off a nameplate.
    func testAnExclusionHoldsForEverySpelling() throws {
        let except = scope(read("Low, all models except 090XV60C").scope)
        let only = scope(read("Low, 090XV60C natural gas").scope)
        var spellings = 0
        for model in index.models {
            let is60C = model.name == "SLP99UH090XV60CK"
            for token in model.tokens where reader.models.model(spelled: token) != nil {
                spellings += 1
                for spelling in [token, token.lowercased(), token.replacingOccurrences(of: "-", with: "")] {
                    let stated = ManualFactSupport.identity(spelling, in: index)
                    XCTAssertEqual(except.applies(to: stated), is60C ? .excluded : .applies, spelling)
                    XCTAssertEqual(only.applies(to: stated), is60C ? .applies : .excluded, spelling)
                    let read = EquipmentIdentity(model: model, token: spelling, source: .nameplate)
                    XCTAssertEqual(except.applies(to: read), is60C ? .excluded : .applies, spelling)
                    XCTAssertEqual(only.applies(to: read), is60C ? .applies : .excluded, spelling)
                }
            }
        }
        // Four spellings for each of six models, and one more for the 090XV60C. Each heading also
        // lists part of a spelling they all share, which is no model's.
        XCTAssertGreaterThanOrEqual(spellings, 25)
    }

    func testAModelSaidShortIsThatModel() throws {
        let only = scope(read("Low, 090XV60C natural gas").scope)
        XCTAssertEqual(only.applies(to: try ManualFactSupport.lennoxUnit("SLP99UH090XV60C")), .applies)
        XCTAssertEqual(only.applies(to: try ManualFactSupport.lennoxUnit("SLP99UH090XV48C")), .excluded)
    }

    /// A look-alike, a member of the series no size claims, the series' own name, and a record
    /// whose model and heading disagree are none of them certainly a listed model.
    func testAUnitThatIsNotCertainlyAListedModelIsUnread() throws {
        let except = scope(read("Low, all models except 090XV60C").scope)
        let only = scope(read("Low, 090XV60C natural gas").scope)
        var units: [EquipmentIdentity] = []
        for stated in ["SLP99UH090XV60DK", "SLP99UH090XB60CK", "SLP99UH090XV36BK", "SLP99UHXV"] {
            units.append(try ManualFactSupport.lennoxUnit(stated))
        }
        let other = try XCTUnwrap(index.models.first { $0.name == "SLP99UH070XV36BK" })
        units.append(EquipmentIdentity(modelToken: "090XV60C", heading: other.heading, file: other.file, source: .manual))
        for unit in units {
            XCTAssertEqual(except.applies(to: unit), .unread, unit.stated)
            XCTAssertEqual(only.applies(to: unit), .unread, unit.stated)
        }
    }

    func testNoUnitAndUnreadHeadings() throws {
        let limited = scope(read("Low, 090XV60C LP").scope)
        XCTAssertEqual(limited.applies(to: nil), .unread)
        XCTAssertEqual(scope(.all).applies(to: nil), .applies)
        XCTAssertEqual(scope(.unstated).applies(to: nil), .applies)
        let unit = try ManualFactSupport.lennoxUnit("090XV60C")
        XCTAssertEqual(scope(.unread).applies(to: unit), .unread)
        XCTAssertEqual(scope(.unread).applies(to: nil), .unread)
        XCTAssertNil(scope(.unread).coveredModels)
    }

    /// Two headings are read apart: an unread one hides nothing, and doesn't undo what the other
    /// says in full.
    func testAnUnreadHeadingDoesNotUndoAnExclusion() throws {
        let row = read("-070", under: "Unit").scope
        let both = FactScope(parts: [row, .unread], list: reader.models)
        XCTAssertEqual(both.applies(to: try ManualFactSupport.lennoxUnit("090XV60C")), .excluded)
        XCTAssertEqual(both.applies(to: try ManualFactSupport.lennoxUnit("070XV36B")), .unread)
    }

    func testAMachineTheVaultDoesNotCoverIsUnreadEvenForAllModels() {
        let unit = EquipmentRecognition.identity(stated: "58MVB080", resolution: .unmatched, source: .spoken)
        XCTAssertTrue(reader.models.isUncovered(unit))
        XCTAssertEqual(scope(.all).applies(to: unit), .unread)
        XCTAssertFalse(FactModelList(index: VaultModelIndex(vaultName: "None", files: [])).isUncovered(unit))
    }
}
