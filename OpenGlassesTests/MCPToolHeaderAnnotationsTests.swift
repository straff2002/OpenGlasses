import XCTest
@testable import OpenGlasses

/// Plan OY P1: the arguments a tool asks for as headers.
final class MCPToolHeaderAnnotationsTests: XCTestCase {

    private typealias Annotations = MCPToolHeaderAnnotations

    private func object(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func plan(_ schema: String) throws -> Result<[Annotations.Entry], Annotations.Rejection> {
        Annotations.plan(inputSchema: try object(schema))
    }

    // MARK: - The schema

    func testValidAnnotations() throws {
        XCTAssertEqual(try plan("{}"), .success([]))
        XCTAssertEqual(try plan(#"{"type":"object","properties":{"a":{"type":"string"}, "b":true}}"#), .success([]))
        XCTAssertEqual(
            try plan(#"{"properties":{"region":{"type":"string","x-mcp-header":"Region"},"where":{"type":"object","properties":{"floor":{"type":"integer","x-mcp-header":"Floor"}}}}}"#),
            .success([.init(path: ["where", "floor"], header: "Mcp-Param-Floor"),
                      .init(path: ["region"], header: "Mcp-Param-Region")]))
    }

    func testInvalidAnnotations() throws {
        // `@` stands for an annotated property schema.
        let annotated = #"{"type":"string","x-mcp-header":"A"}"#
        let rows: [(name: String, schema: String, why: Annotations.Rejection)] = [
            ("on the root", #"{"x-mcp-header":"A"}"#, .misplaced),
            ("under items", #"{"properties":{"l":{"type":"array","items":@}}}"#, .misplaced),
            ("items' properties", #"{"properties":{"l":{"items":{"properties":{"p":@}}}}}"#, .misplaced),
            ("oneOf", #"{"oneOf":[{"properties":{"p":@}}]}"#, .misplaced),
            ("anyOf", #"{"properties":{"p":{"anyOf":[@]}}}"#, .misplaced),
            ("allOf", #"{"allOf":[@]}"#, .misplaced),
            ("not", #"{"not":@}"#, .misplaced),
            ("if", #"{"if":{"properties":{"p":@}}}"#, .misplaced),
            ("then", #"{"then":{"properties":{"p":@}}}"#, .misplaced),
            ("else", #"{"else":{"properties":{"p":@}}}"#, .misplaced),
            ("additionalProperties", #"{"additionalProperties":@}"#, .misplaced),
            ("$defs", #"{"$defs":{"d":@}}"#, .misplaced),
            ("beside a $ref", ##"{"properties":{"p":{"$ref":"#/$defs/d","type":"string","x-mcp-header":"A"}}}"##, .misplaced),
            ("below a $ref", ##"{"properties":{"p":{"$ref":"#/$defs/d","properties":{"q":@}}}}"##, .misplaced),
            ("empty", #"{"properties":{"p":{"type":"string","x-mcp-header":""}}}"#, .badName),
            ("a space", #"{"properties":{"p":{"type":"string","x-mcp-header":"A B"}}}"#, .badName),
            ("a line break", #"{"properties":{"p":{"type":"string","x-mcp-header":"A\r\nB"}}}"#, .badName),
            ("a colon", #"{"properties":{"p":{"type":"string","x-mcp-header":"A:B"}}}"#, .badName),
            ("not ASCII", #"{"properties":{"p":{"type":"string","x-mcp-header":"É"}}}"#, .badName),
            ("not text", #"{"properties":{"p":{"type":"string","x-mcp-header":true}}}"#, .badName),
            ("number", #"{"properties":{"p":{"type":"number","x-mcp-header":"A"}}}"#, .badType),
            ("no type", #"{"properties":{"p":{"x-mcp-header":"A"}}}"#, .badType),
            ("two types", #"{"properties":{"p":{"type":["string","null"],"x-mcp-header":"A"}}}"#, .badType),
            ("an object", #"{"properties":{"p":{"type":"object","x-mcp-header":"A"}}}"#, .badType),
            ("twice, other case", #"{"properties":{"p":{"type":"string","x-mcp-header":"Aa"},"q":{"type":"string","x-mcp-header":"aA"}}}"#, .duplicateName),
        ]
        for row in rows {
            let schema = row.schema.replacingOccurrences(of: "@", with: annotated)
            XCTAssertEqual(try plan(schema), .failure(row.why), row.name)
        }
    }

    /// The words appear, but not as an annotation: as example data, and as a property's own name.
    func testWhatIsNotAnAnnotation() throws {
        XCTAssertEqual(try plan(#"{"properties":{"p":{"type":"object","default":{"x-mcp-header":"A"},"examples":[{"x-mcp-header":"A"}]}}}"#), .success([]))
        XCTAssertEqual(try plan(#"{"properties":{"x-mcp-header":{"type":"string"}}}"#), .success([]))
        XCTAssertEqual(try plan(#"{"properties":{"l":{"items":{"properties":{"x-mcp-header":{"type":"string"}}}}}}"#), .success([]))
    }

    // MARK: - A call

    private let entries: [Annotations.Entry] = [
        .init(path: ["s"], header: "Mcp-Param-S"),
        .init(path: ["n"], header: "Mcp-Param-N"),
        .init(path: ["in", "b"], header: "Mcp-Param-B"),
    ]

    private func headers(_ arguments: String) throws -> Result<[String: String], Annotations.ValueProblem> {
        Annotations.headers(for: entries, arguments: try object(arguments))
    }

    func testValues() throws {
        XCTAssertEqual(try headers(#"{"s":"us west","n":-42,"in":{"b":true},"other":1}"#),
                       .success(["Mcp-Param-S": "us west", "Mcp-Param-N": "-42", "Mcp-Param-B": "true"]))
        XCTAssertEqual(try headers(#"{"s":"Hello, 世界","n":1,"in":{"b":false}}"#),
                       .success(["Mcp-Param-S": "=?base64?SGVsbG8sIOS4lueVjA==?=", "Mcp-Param-N": "1",
                                 "Mcp-Param-B": "false"]))
        XCTAssertEqual(Annotations.headers(for: entries, arguments: ["n": 3, "in": ["b": true] as [String: Any]]),
                       .success(["Mcp-Param-N": "3", "Mcp-Param-B": "true"]), "values made in Swift")
    }

    func testAbsentAndNullHaveNoHeader() throws {
        XCTAssertEqual(try headers("{}"), .success([:]))
        XCTAssertEqual(try headers(#"{"s":null,"n":null,"in":{"b":null}}"#), .success([:]))
        XCTAssertEqual(try headers(#"{"in":null}"#), .success([:]))
        XCTAssertEqual(try headers(#"{"in":"b"}"#), .success([:]))
    }

    func testTheRangeOfWholeNumbers() throws {
        XCTAssertEqual(try headers(#"{"n":9007199254740991}"#), .success(["Mcp-Param-N": "9007199254740991"]))
        XCTAssertEqual(try headers(#"{"n":-9007199254740991}"#), .success(["Mcp-Param-N": "-9007199254740991"]))
        for number in ["9007199254740992", "9007199254740993", "-9007199254740992", "18446744073709551615"] {
            XCTAssertEqual(try headers(#"{"n":"# + number + "}"), .failure(.numberOutOfRange), number)
        }
    }

    func testAValueThatIsNotSingleIsRefused() throws {
        XCTAssertEqual(try headers(#"{"n":1.5}"#), .failure(.notASingleValue))
        XCTAssertEqual(try headers(#"{"s":["a"]}"#), .failure(.notASingleValue))
        XCTAssertEqual(try headers(#"{"s":{"a":1}}"#), .failure(.notASingleValue))
    }
}
