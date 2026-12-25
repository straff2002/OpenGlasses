import Foundation

/// A tool may ask for some of its arguments as headers too: `x-mcp-header` on a property of its
/// input schema, sent as `Mcp-Param-…` (Plan OY). The schema is the server's, so it is checked in
/// full, and one bad annotation makes the whole tool unusable, as the protocol requires. Pure.
enum MCPToolHeaderAnnotations {

    static let key = "x-mcp-header"

    struct Entry: Equatable, Sendable {
        /// Property names from the schema's root down.
        let path: [String]
        /// The full header name, `Mcp-Param-…`.
        let header: String
    }

    enum Rejection: Error, Equatable {
        /// Not on a property reached from the root through `properties` alone.
        case misplaced
        /// Not text, empty, or with a character a header name cannot hold.
        case badName
        /// The same name twice; case does not tell header names apart.
        case duplicateName
        /// Only text, whole numbers and true/false can be sent.
        case badType
    }

    /// Why a call's argument cannot be sent as its header.
    enum ValueProblem: Error, Equatable {
        case numberOutOfRange
        case notASingleValue
    }

    // MARK: - Reading the schema

    static func plan(inputSchema: [String: Any]) -> Result<[Entry], Rejection> {
        do {
            var entries: [Entry] = []
            if inputSchema[key] != nil { throw Rejection.misplaced }
            try collect(from: inputSchema, path: [], into: &entries)
            let names = entries.map { $0.header.lowercased() }
            guard Set(names).count == names.count else { throw Rejection.duplicateName }
            return .success(entries.sorted { $0.header < $1.header })
        } catch {
            return .failure(error as? Rejection ?? .misplaced)
        }
    }

    private static func collect(from schema: [String: Any], path: [String],
                                into entries: inout [Entry]) throws {
        for (keyword, value) in schema where keyword != key {
            // Beside a `$ref` the property is not known from this schema alone.
            guard keyword == "properties", schema["$ref"] == nil,
                  let properties = value as? [String: Any] else {
                if holdsAnnotation(keyword: keyword, value: value) { throw Rejection.misplaced }
                continue
            }
            for (name, property) in properties {
                guard let property = property as? [String: Any] else { continue }
                let propertyPath = path + [name]
                if let annotation = property[key] {
                    guard property["$ref"] == nil else { throw Rejection.misplaced }
                    guard let headerName = annotation as? String, isToken(headerName) else {
                        throw Rejection.badName
                    }
                    guard let type = property["type"] as? String,
                          ["string", "integer", "boolean"].contains(type) else { throw Rejection.badType }
                    entries.append(Entry(path: propertyPath,
                                         header: MCPRequestBuilder.paramHeaderPrefix + headerName))
                }
                try collect(from: property, path: propertyPath, into: &entries)
            }
        }
    }

    /// Keywords whose value is example data, not a schema.
    private static let dataKeywords: Set<String> = ["default", "const", "enum", "examples"]
    /// Keywords whose value maps names of the author's choosing to schemas.
    private static let namedSchemaKeywords: Set<String> = ["properties", "patternProperties", "$defs",
                                                           "definitions", "dependentSchemas"]

    private static func holdsAnnotation(keyword: String, value: Any) -> Bool {
        if dataKeywords.contains(keyword) { return false }
        if namedSchemaKeywords.contains(keyword), let named = value as? [String: Any] {
            return named.values.contains(where: schemaHoldsAnnotation)
        }
        return schemaHoldsAnnotation(value)
    }

    private static func schemaHoldsAnnotation(_ value: Any) -> Bool {
        if let list = value as? [Any] { return list.contains(where: schemaHoldsAnnotation) }
        guard let schema = value as? [String: Any] else { return false }
        return schema[key] != nil || schema.contains { holdsAnnotation(keyword: $0.key, value: $0.value) }
    }

    private static func isToken(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.allSatisfy(tokenBytes.contains)
    }

    private static let tokenBytes = Set(
        ("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789" + "!#$%&'*+-.^_`|~").utf8)

    // MARK: - Reading a call

    /// The headers for one call. An argument that is absent or null has none.
    static func headers(for entries: [Entry],
                        arguments: [String: Any]) -> Result<[String: String], ValueProblem> {
        var headers: [String: String] = [:]
        for entry in entries {
            var value: Any? = arguments
            for name in entry.path { value = (value as? [String: Any])?[name] }
            guard let value, !(value is NSNull) else { continue }
            switch text(of: value) {
            case .success(let text): headers[entry.header] = MCPRequestBuilder.headerValue(text)
            case .failure(let problem): return .failure(problem)
            }
        }
        return .success(headers)
    }

    /// The largest whole number every JSON reader holds exactly, 2^53 − 1.
    private static let largestInteger = 9_007_199_254_740_991.0

    private static func text(of value: Any) -> Result<String, ValueProblem> {
        if let text = value as? String { return .success(text) }
        guard let number = value as? NSNumber else { return .failure(.notASingleValue) }
        // A JSON boolean is an NSNumber too, and would print as 1.
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return .success(number.boolValue ? "true" : "false") }
        let double = number.doubleValue
        guard abs(double) <= largestInteger else { return .failure(.numberOutOfRange) }
        guard double.rounded() == double else { return .failure(.notASingleValue) }
        return .success(String(Int64(double)))
    }
}
