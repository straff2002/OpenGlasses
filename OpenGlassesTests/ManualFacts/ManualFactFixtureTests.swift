import XCTest
@testable import OpenGlasses

/// Plan MV P0: the facts the shipped reader finds in the Lennox example vault, as the committed file
/// the local tool corpus is generated from (`Scripts/local-tool-eval/generate-corpus.py`), so the
/// corpus follows what the app reads and never reads a table itself.
///
/// A change to the reader, the words or the vault that changes any table or fact fails here. To
/// write the file again, then the corpus, then run these tests once more:
///
///     TEST_RUNNER_UPDATE_MANUAL_FACTS=1 xcodebuild test … -only-testing:OpenGlassesTests/ManualFactFixtureTests
///     python3 -I Scripts/local-tool-eval/generate-corpus.py
///
/// Read the diff before committing it: each line is a value the app would say. The file holds the
/// example vault's own text, which is committed and public.
final class ManualFactFixtureTests: XCTestCase {

    private static let path = "Scripts/local-tool-eval/facts/lennox-slp99-facts.v1.json"
    private static var url: URL { ManualFactSupport.repoRoot.appendingPathComponent(path) }

    // MARK: - The file

    /// `format` is this file's shape, which the generator checks. `reader_version` is
    /// `FactReader.version`.
    private struct Fixture: Codable {
        var format = 1
        var readerVersion = FactReader.version
        var vault = "lennox-slp99"
        var tables: [Table]
        var facts: [Fact]

        enum CodingKeys: String, CodingKey {
            case format, vault, tables, facts
            case readerVersion = "reader_version"
        }
    }

    private struct Table: Codable {
        var file: String
        var headings: [String]
        var header: [String]
        var rows: [[String]]
    }

    private struct Fact: Codable {
        /// Its table's place in `tables`, its row there, and its place in the row, the row's name
        /// counted. A code's or a part's has none: it is the whole row.
        var table: Int
        var row: Int
        var column: Int?
        var kind: String
        var key: String?
        var quantity: String
        var basis: String
        var conditions: [String: String]
        /// `unstated`, `all`, `only`, `all_except` or `unread`, one for each heading, and the
        /// models the fact is for when all of them were read.
        var scope: [String]
        var models: [String]?
        var printed: String
        var value: String
        var unit: String?
        var unitInCell: Bool
        var entries: [Entry]
        var citation: String
        var spoken: String?
        var display: String?

        enum CodingKeys: String, CodingKey {
            case table, row, column, kind, key, quantity, basis, conditions, scope, models, printed, value, unit
            case entries, citation, spoken, display
            case unitInCell = "unit_in_cell"
        }
    }

    private struct Entry: Codable {
        var label: String
        var text: String
    }

    // MARK: - Writing it

    private static func name(_ reading: FactScope.Reading) -> String {
        switch reading {
        case .unstated: return "unstated"
        case .all: return "all"
        case .only: return "only"
        case .allExcept: return "all_except"
        case .unread: return "unread"
        }
    }

    private static func text(_ value: FactValue) -> String {
        switch value {
        case .number(let written): return "number \(written)"
        case .range(let low, let high): return "range \(low) to \(high)"
        case .words(let words): return "words \(words)"
        case .entries: return "entries"
        case .unclear: return "unclear"
        }
    }

    private static func build() throws -> Fixture {
        let files = try ManualFactSupport.lennoxFiles()
        let set = try ManualFactSupport.lennox()
        var tables: [Table] = []
        var places: [ManualFact.TableID: Int] = [:]
        var stubs: [Int] = []
        for file in files {
            for (number, table) in CoreTableReader.tables(in: file.contents, file: file.filename).enumerated() {
                guard case .vaultCore(let name, let headings) = table.source else { continue }
                places[.init(document: ManualFactSet.documentID(file: name), number: number)] = tables.count
                stubs.append(table.rowHeaders.count)
                tables.append(Table(file: name, headings: headings,
                                    header: table.rowHeaders + table.columns.map { $0.path.joined(separator: " ") },
                                    rows: table.rows.map { $0.path + $0.cells.map(\.text) }))
            }
        }
        let facts = try set.facts.map { fact -> Fact in
            let place = try XCTUnwrap(places[fact.table])
            let answer = FactAnswer(fact, vocabulary: set.vocabulary)
            var entries: [Entry] = []
            if case .entries(let found) = fact.value { entries = found.map { Entry(label: $0.label, text: $0.text) } }
            return Fact(table: place, row: fact.rowNumber, column: fact.columnNumber.map { $0 + stubs[place] },
                        kind: fact.kind.rawValue, key: fact.key, quantity: fact.quantity, basis: fact.quantityBasis.rawValue,
                        conditions: Dictionary(uniqueKeysWithValues: fact.conditions.map { ($0.name, $0.value) }),
                        scope: fact.scope.parts.map { name($0.reading) },
                        models: fact.scope.coveredModels?.map(\.name),
                        printed: fact.printed, value: text(fact.value), unit: fact.unit, unitInCell: fact.unitIsInCell,
                        entries: entries, citation: fact.citation.display, spoken: answer?.spoken, display: answer?.display)
        }
        return Fixture(tables: tables, facts: facts)
    }

    private static func encoded(_ fixture: Fixture) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(fixture) + Data("\n".utf8)
    }

    // MARK: - Comparing

    func testTheCommittedFactsAreWhatTheAppReads() throws {
        let fresh = try Self.encoded(try Self.build())
        let committed = try? Data(contentsOf: Self.url)
        guard committed != fresh else { return }
        if ProcessInfo.processInfo.environment["UPDATE_MANUAL_FACTS"] != nil {
            try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try fresh.write(to: Self.url)
            return
        }
        XCTFail("\(Self.path) is stale or missing. Write it with TEST_RUNNER_UPDATE_MANUAL_FACTS=1 on the xcodebuild "
                + "invocation, read the diff, then run Scripts/local-tool-eval/generate-corpus.py")
    }

    func testWritingItTwiceGivesTheSameBytes() throws {
        XCTAssertEqual(try Self.encoded(try Self.build()), try Self.encoded(try Self.build()))
    }

    func testEveryFactInItCanBeSaidAndIsPrintedWhereItSays() throws {
        let fixture = try Self.build()
        XCTAssertEqual(fixture.tables.count, 20)
        XCTAssertEqual(fixture.facts.count, 156)
        for fact in fixture.facts {
            XCTAssertNotNil(fact.spoken, fact.printed)
            let row = fixture.tables[fact.table].rows[fact.row]
            XCTAssertEqual(row.count, fixture.tables[fact.table].header.count)
            XCTAssertEqual(row[fact.column ?? 0], fact.printed)
        }
    }
}
