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
            var articles, wordsBefore: [String]?
        }
        let language: String
        let isUnspaced: Bool
        let questionLeadIns: [String]
        let wordsBefore, wordsAfter: [String]
        let groups: [String: Phrases]
        var modes: [String: [String]]?
    }

    private static let groups: [String: Group] = [
        "stop": .stop, "interrupt": .interrupt, "goodbye": .goodbye, "photo": .photo, "newTopic": .newTopic,
        "narrationStopNarrating": .narrationStopNarrating, "narrationStop": .narrationStop,
        "narrationStartNarrating": .narrationStartNarrating, "narrationStart": .narrationStart,
        "cameraQuestion": .cameraQuestion, "cameraPointing": .cameraPointing, "cameraShort": .cameraShort,
        "captionsStart": .captionsStart, "captionsStop": .captionsStop,
        "hintsStart": .hintsStart, "hintsStop": .hintsStop, "hintsShow": .hintsShow, "hintsAbout": .hintsAbout,
        "talkThroughStart": .talkThroughStart, "talkThroughStop": .talkThroughStop,
        "talkThroughJustGo": .talkThroughJustGo,
    ]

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
                       ["ar", "en", "es", "fr", "he", "hu", "it", "ja", "ko", "nl", "pt", "ru", "uk", "ur", "zh"])
        for sheet in sheets {
            let row = try XCTUnwrap(CommandPhrases.shipped.rows[sheet.language], sheet.language)
            XCTAssertEqual(row.isUnspaced, sheet.isUnspaced, sheet.language)
            XCTAssertEqual(row.questionLeadIns, sheet.questionLeadIns, sheet.language)
            XCTAssertEqual(row.wordsBefore, sheet.wordsBefore, sheet.language)
            XCTAssertEqual(row.wordsAfter, sheet.wordsAfter, sheet.language)
            XCTAssertEqual(Set(sheet.groups.keys), Set(Self.groups.keys), sheet.language)
            for (name, written) in sheet.groups {
                let place = "\(sheet.language), \(name)"
                let set = try XCTUnwrap(row.groups[XCTUnwrap(Self.groups[name], place)], place)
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
            }
        }
    }

    func testTheModePhrasesAreTheSheets() throws {
        let written = try sheets().reduce(into: [String: [String: [String]]]()) { $0[$1.language] = $1.modes }
        XCTAssertEqual(ShippedModePhrases.byLanguage, written)
    }
}
