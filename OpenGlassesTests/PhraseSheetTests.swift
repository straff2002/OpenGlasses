import XCTest
@testable import OpenGlasses

/// The rows the app ships are the sheets in `docs/plans/OV-phrase-sheets`, which is where a native
/// reader corrects a phrase (Plan OV P2). A correction made in one place only fails here:
/// `write-rows.py` carries it from the sheet into Swift.
final class PhraseSheetTests: XCTestCase {

    private typealias Group = CommandPhrases.Group

    private struct Sheet: Decodable {
        struct Phrases: Decodable {
            let phrases: [String]
            var whole, around, joinedEndings, thanks, ambiguous, questionWords, questionOpenings, notBefore: [String]?
            var thanksMayFollowName, lastWordMayGoOn: Bool?
            var longestUtterance: Int?
            var articles, wordsBefore, wordsAfter: [String]?
        }
        let language: String
        let isUnspaced: Bool
        let questionLeadIns: [String]
        let wordsBefore, wordsAfter: [String]
        let groups: [String: Phrases]
        /// What is said to the lens, each word once. English has its own list for each command instead.
        var lens: [String: [String]]?
        var modes: [String: [String]]?
        /// What each live mode is called when it is started by name.
        let liveModes: [String: [String]]
        /// How an approval is answered: yes, no, always, for the whole home, and what may stand beside.
        let approval: [String: [String]]
    }

    private static let groups: [String: Group] = [
        "stop": .stop, "interrupt": .interrupt, "goodbye": .goodbye, "photo": .photo,
        "photoLandscape": .photoLandscape, "photoSave": .photoSave, "newTopic": .newTopic,
        "narrationStopNarrating": .narrationStopNarrating, "narrationStop": .narrationStop,
        "narrationStartNarrating": .narrationStartNarrating, "narrationStart": .narrationStart,
        "cameraQuestion": .cameraQuestion, "cameraPointing": .cameraPointing, "cameraShort": .cameraShort,
        "captionsStart": .captionsStart, "captionsStop": .captionsStop,
        "hintsStart": .hintsStart, "hintsStop": .hintsStop, "hintsShow": .hintsShow, "hintsAbout": .hintsAbout,
        "talkThroughStart": .talkThroughStart, "talkThroughStop": .talkThroughStop,
        "talkThroughJustGo": .talkThroughJustGo,
        "liveStart": .liveStart, "liveStartMode": .liveStartMode,
        "stepNext": .stepNext, "stepRepeat": .stepRepeat, "whatWasThat": .whatWasThat,
        "replyNod": .replyNod, "replyWait": .replyWait, "replyGoOn": .replyGoOn,
    ]

    /// The lens's groups by the name a sheet gives them: "page-zoom-in" is `pageZoomIn`.
    private static let lensGroups = Dictionary(uniqueKeysWithValues: CommandPhrases.lensRecipe.keys.map { group in
        let parts = group.name.split(separator: "-").map(String.init)
        return (parts[0] + parts.dropFirst().map(\.capitalized).joined(), group)
    })

    private struct LensCommands: Decodable {
        let words: [String: String]
        let optional, takesArticles: [String]
        let views: [String: [String: [String]]]
    }

    private func lensCommands() throws -> LensCommands {
        let file = SourceTree.repoRoot.appendingPathComponent("docs/plans/OV-phrase-sheets/lens/commands.json")
        return try JSONDecoder().decode(LensCommands.self, from: Data(contentsOf: file))
    }

    private func sheets() throws -> [Sheet] {
        let folder = SourceTree.repoRoot.appendingPathComponent("docs/plans/OV-phrase-sheets")
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { try JSONDecoder().decode(Sheet.self, from: Data(contentsOf: $0)) }
    }

    func testEveryRowIsItsSheet() throws {
        let sheets = try sheets()
        XCTAssertEqual(sheets.map(\.language),
                       ["ar", "cs", "da", "de", "en", "es", "fi", "fr", "he", "hi", "hu", "id", "it", "ja", "ko", "mi", "ms",
                        "nb", "nl", "pl", "pt", "ru", "sv", "th", "uk", "ur", "yue", "zh"])
        for sheet in sheets {
            let row = try XCTUnwrap(CommandPhrases.shipped.rows[sheet.language], sheet.language)
            XCTAssertEqual(row.isUnspaced, sheet.isUnspaced, sheet.language)
            XCTAssertEqual(row.questionLeadIns, sheet.questionLeadIns, sheet.language)
            XCTAssertEqual(row.wordsBefore, sheet.wordsBefore, sheet.language)
            XCTAssertEqual(row.wordsAfter, sheet.wordsAfter, sheet.language)
            let named = sheet.lens == nil ? Self.groups.merging(Self.lensGroups) { own, _ in own } : Self.groups
            XCTAssertEqual(Set(sheet.groups.keys), Set(named.keys), sheet.language)
            XCTAssertEqual(sheet.lens == nil, sheet.language == "en", sheet.language)
            for (name, written) in sheet.groups {
                let place = "\(sheet.language), \(name)"
                let set = try XCTUnwrap(row.groups[XCTUnwrap(named[name], place)], place)
                XCTAssertEqual(set.phrases, written.phrases, place)
                XCTAssertEqual(set.whole, written.whole ?? [], place)
                XCTAssertEqual(set.around, written.around ?? [], place)
                XCTAssertEqual(set.joinedEndings, Set(written.joinedEndings ?? []), place)
                XCTAssertEqual(set.thanks, written.thanks ?? [], place)
                XCTAssertEqual(set.thanksMayFollowName, written.thanksMayFollowName ?? false, place)
                XCTAssertEqual(set.ambiguous, Set(written.ambiguous ?? []), place)
                XCTAssertEqual(set.questionWords, written.questionWords ?? [], place)
                XCTAssertEqual(set.questionOpenings, written.questionOpenings ?? [], place)
                XCTAssertEqual(set.notBefore, written.notBefore ?? [], place)
                XCTAssertEqual(set.lastWordMayGoOn, written.lastWordMayGoOn ?? false, place)
                XCTAssertEqual(set.longestUtterance, written.longestUtterance, place)
                XCTAssertEqual(set.articles, written.articles ?? [], place)
                XCTAssertEqual(set.wordsBefore, written.wordsBefore, place)
                XCTAssertEqual(set.wordsAfter, written.wordsAfter, place)
            }
        }
    }

    /// Which words each lens command is made of is written twice, here and in `lensRecipe`.
    func testTheLensRecipeIsTheSheets() throws {
        let written = try lensCommands()
        XCTAssertEqual(Set(written.words.keys), Set(CommandPhrases.LensWord.allCases.map(\.rawValue)))
        let commands = written.views.flatMap { view, commands in commands.map { (view: view, name: $0.key, words: $0.value) } }
        XCTAssertEqual(commands.count, CommandPhrases.lensRecipe.count)
        for command in commands {
            let group = try XCTUnwrap(Self.lensGroups[command.name], command.name)
            XCTAssertEqual(group.view?.rawValue, command.view, command.name)
            XCTAssertEqual(CommandPhrases.lensRecipe[group]?.map(\.rawValue), command.words, command.name)
        }
    }

    func testEveryRowSaysToTheLensWhatItsSheetDoes() throws {
        let written = try lensCommands()
        for sheet in try sheets() {
            guard let lens = sheet.lens else { continue }
            let row = try XCTUnwrap(CommandPhrases.shipped.rows[sheet.language], sheet.language)
            XCTAssertEqual(Set(written.words.keys).subtracting(lens.keys).subtracting(written.optional), [], sheet.language)
            for (name, words) in written.views.values.joined() {
                let place = "\(sheet.language), \(name)"
                let set = try XCTUnwrap(row.groups[XCTUnwrap(Self.lensGroups[name], place)], place)
                XCTAssertEqual(set.phrases, words.flatMap { lens[$0] ?? [] }, place)
                XCTAssertEqual(set.articles, written.takesArticles.contains(name) ? lens["articles"] ?? [] : [], place)
            }
        }
    }

    func testTheModePhrasesAreTheSheets() throws {
        let written = try sheets().reduce(into: [String: [String: [String]]]()) { $0[$1.language] = $1.modes }
        XCTAssertEqual(ShippedModePhrases.byLanguage, written)
    }

    func testTheLiveModeNamesAreTheSheets() throws {
        let written = try sheets().reduce(into: [String: [String: [String]]]()) { $0[$1.language] = $1.liveModes }
        XCTAssertEqual(LiveModeNames.byLanguage, written)
    }

    /// English is `RemoteActionVoiceConsent`'s own, and the sheet is a copy the others are checked against.
    func testTheApprovalAnswersAreTheSheets() throws {
        for sheet in try sheets() {
            let written = sheet.approval
            guard sheet.language != "en" else {
                XCTAssertNil(ApprovalAnswerPhrases.byLanguage["en"])
                XCTAssertEqual(Set(written["yes"] ?? []), RemoteActionVoiceConsent.approvals)
                XCTAssertEqual(Set(written["no"] ?? []), RemoteActionVoiceConsent.denials)
                XCTAssertEqual(Set(written["always"] ?? []), RemoteActionVoiceConsent.alwaysPhrases)
                XCTAssertEqual(Set(written["afterYes"] ?? []), RemoteActionVoiceConsent.afterYesPhrases)
                XCTAssertEqual(written["wholeHome"], RemoteActionVoiceConsent.homePhrases)
                XCTAssertEqual(Set(written["around"] ?? []), RemoteActionVoiceConsent.politeness)
                continue
            }
            let row = try XCTUnwrap(ApprovalAnswerPhrases.byLanguage[sheet.language], sheet.language)
            XCTAssertEqual(["yes": row.yes, "no": row.no, "always": row.always, "afterYes": row.afterYes,
                            "wholeHome": row.wholeHome, "around": row.around], written, sheet.language)
            XCTAssertEqual(row.isUnspaced, sheet.isUnspaced, sheet.language)
        }
    }
}
