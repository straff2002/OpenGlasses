import Foundation

/// A vault's `facts.json` (Plan MV P0): the words this vault's tables print and its technicians
/// say, on top of the trade's (`TradeTemplate.FactWords`). Words only. It never carries a value
/// from a manual: the values are read on the phone, from the vault's own text.
///
/// ```json
/// {
///   "schema_version": "1.0",
///   "quantities": [
///     { "name": "manifold pressure", "words": ["outlet tap pressure"], "unit": "in. w.c." }
///   ],
///   "conditions": [
///     { "name": "firing rate", "headings": ["burner rate"],
///       "values": [{ "name": "high fire", "words": ["high heat"], "table_words": ["hi"] }] }
///   ],
///   "terms": [{ "name": "integrated control", "words": ["the ignition board"] }],
///   "abbreviations": [{ "short": "SM", "long": "Service Manual" }],
///   "hazards": [{ "name": "gas", "words": ["burner box"] }],
///   "annotations": [
///     { "table": "Table 39", "row": "Low, 090XV60C natural gas", "models": "090XV60C",
///       "conditions": "low fire, natural gas", "page": "67" }
///   ]
/// }
/// ```
///
/// - Every list is optional, and so is everything in an entry but its `name` (or `short` and
///   `long`). A name the trade or the vault already has is added to; a new one is new.
/// - `unit` says what the vault's manuals print a quantity in, for a table that leaves the unit
///   out. It is used only when nothing in the table names a unit, and nothing is ever converted.
/// - `table_words` mean the value only under one of the condition's own headings.
/// - `schema_version` is `"major.minor"`, or a whole number. This build reads major version 1 and
///   ignores any key it does not know, so a later minor version reads here. A newer major version
///   is refused as a whole, and the vault works without its words.
///
/// - `annotations` (Plan MV P2, version 1.1) say what one row of an imported manual's table means
///   where the app can't read it from the row's own words: its models and its conditions, in the
///   vault's words. They name the table by its label and the row as printed, and carry **no
///   value**: every value is still read from the company's own copy of the manual, on its phone.
///   An annotation with a field that could hold one (`value`, `cells`, `range` and the like) is
///   dropped whole, and so is one that can't be read; the rest of the file is used. A build before
///   1.1 ignores the key. See [[FactAnnotations]] for how they are used.
///
/// The manifest's optional `facts` key names the file (Plan MV P1).
struct VaultFactWords: Decodable, Equatable {

    struct Version: Equatable {
        let major: Int
        let minor: Int
    }

    struct Quantity: Equatable {
        var name: String
        var words: [String] = []
        var unit: String?
    }

    struct Value: Equatable {
        var name: String
        var words: [String] = []
        var tableWords: [String] = []
    }

    struct Condition: Equatable {
        var name: String
        var headings: [String] = []
        var values: [Value] = []
    }

    struct Named: Equatable {
        var name: String
        var words: [String] = []
    }

    struct Abbreviation: Decodable, Equatable {
        var short: String
        var long: String
    }

    /// What one row of a manual's table means (Plan MV P2). Words only: which table, the row as
    /// printed, its models and its conditions, and where. Never a value.
    struct Annotation: Equatable {
        /// The table's label as printed ("Table 39").
        var table: String
        /// The row's headings as printed, joined ("Low, 090XV60C natural gas").
        var row: String
        /// The models the row is for, as the manual spells them ("090XV60C", "all models except
        /// 090XV60C"). Nil when the annotation says nothing about models.
        var models: String?
        /// The row's conditions in the vault's words ("low fire, natural gas"). Nil for none.
        var conditions: String?
        /// The page it is printed on: the number printed there, or the PDF's page when none is.
        var page: String?
        /// The manual's title, when more than one of the vault's manuals prints a table by that label.
        var document: String?

        init(table: String, row: String, models: String? = nil, conditions: String? = nil, page: String? = nil,
             document: String? = nil) {
            self.table = table
            self.row = row
            self.models = models
            self.conditions = conditions
            self.page = page
            self.document = document
        }
    }

    /// What the file's annotations held that isn't used, counted. Nothing of their text is kept.
    struct DroppedAnnotations: Equatable {
        /// Entries with a field that could hold a value.
        var withValue = 0
        /// Entries that aren't an object with a table and a row in words.
        var unreadable = 0
        /// `annotations` is there and isn't a list.
        var listUnreadable = false

        var isEmpty: Bool { withValue == 0 && unreadable == 0 && !listUnreadable }
    }

    /// Fields an annotation never has, because they hold a value. An entry with one is dropped
    /// whole, so nothing in it can be read as what the manual prints.
    static let valueFields: Set<String> = [
        "value", "values", "cell", "cells", "reading", "readings", "range", "ranges", "min", "max", "minimum",
        "maximum", "low", "high", "number", "numbers", "setting", "settings", "specification", "specifications",
        "spec", "specs", "answer", "result", "amount", "limit", "limits", "nominal", "target", "printed", "text",
    ]

    /// Why a file's words are not used. Nothing from the file is in it.
    enum Refusal: Error, Equatable {
        /// Not JSON of this shape, or no readable `schema_version`.
        case unreadable
        /// Larger than `maximumBytes`.
        case tooLarge
        /// Written for a newer major version than this build reads.
        case newerVersion(Int)
    }

    /// The major version this build reads.
    static let supportedMajor = 1
    static let maximumBytes = 256 * 1024
    static let fileName = "facts.json"

    var version: Version
    var quantities: [Quantity] = []
    var conditions: [Condition] = []
    var terms: [Named] = []
    var abbreviations: [Abbreviation] = []
    var hazards: [Named] = []
    /// Annotations of manual tables' rows (Plan MV P2), in the file's order.
    var annotations: [Annotation] = []
    var droppedAnnotations = DroppedAnnotations()

    init(version: Version = Version(major: VaultFactWords.supportedMajor, minor: 0)) {
        self.version = version
    }

    /// The version is read first, by itself, so a newer file is refused as newer whatever else in
    /// it has changed shape.
    static func decode(_ data: Data) -> Result<VaultFactWords, Refusal> {
        guard data.count <= maximumBytes else { return .failure(.tooLarge) }
        guard let head = try? JSONDecoder().decode(Head.self, from: data) else { return .failure(.unreadable) }
        if head.version.major > supportedMajor { return .failure(.newerVersion(head.version.major)) }
        guard head.version.major == supportedMajor,
              let words = try? JSONDecoder().decode(VaultFactWords.self, from: data) else {
            return .failure(.unreadable)
        }
        return .success(words)
    }

    // MARK: - Decoding

    private struct Head: Decodable {
        let version: Version
        enum CodingKeys: String, CodingKey { case version = "schema_version" }
    }

    private enum CodingKeys: String, CodingKey {
        case version = "schema_version"
        case quantities, conditions, terms, abbreviations, hazards, annotations
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Version.self, forKey: .version)
        quantities = try c.decodeIfPresent([Quantity].self, forKey: .quantities) ?? []
        conditions = try c.decodeIfPresent([Condition].self, forKey: .conditions) ?? []
        terms = try c.decodeIfPresent([Named].self, forKey: .terms) ?? []
        abbreviations = try c.decodeIfPresent([Abbreviation].self, forKey: .abbreviations) ?? []
        hazards = try c.decodeIfPresent([Named].self, forKey: .hazards) ?? []
        // Annotations never stop the words being used: what can't be read is dropped and counted.
        if c.contains(.annotations), (try? c.decodeNil(forKey: .annotations)) != true {
            if let entries = try? c.decode([AnnotationEntry].self, forKey: .annotations) {
                for entry in entries {
                    switch entry {
                    case .read(let annotation): annotations.append(annotation)
                    case .withValue: droppedAnnotations.withValue += 1
                    case .unreadable: droppedAnnotations.unreadable += 1
                    }
                }
            } else {
                droppedAnnotations.listUnreadable = true
            }
        }
    }

    /// One entry of `annotations`, read without ever failing the list.
    private enum AnnotationEntry: Decodable {
        case read(Annotation)
        case withValue
        case unreadable

        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: Key.self) else {
                self = .unreadable
                return
            }
            let fields = Set(c.allKeys.map { $0.stringValue.lowercased() })
            guard fields.isDisjoint(with: VaultFactWords.valueFields) else {
                self = .withValue
                return
            }
            var read: [String: String] = [:]
            for name in ["table", "row", "models", "conditions", "page", "document"] {
                switch Self.field(name, in: c) {
                case .absent: continue
                case .words(let words): read[name] = words
                case .unreadable:
                    self = .unreadable
                    return
                }
            }
            guard let table = read["table"], let row = read["row"] else {
                self = .unreadable
                return
            }
            self = .read(Annotation(table: table, row: row, models: read["models"], conditions: read["conditions"],
                                    page: read["page"], document: read["document"]))
        }

        private enum Field {
            case absent
            case words(String)
            case unreadable
        }

        /// A field in words: a string, or a list of strings joined as a heading would print them. A
        /// page may be a whole number. Empty or "-" is nothing said.
        private static func field(_ name: String, in c: KeyedDecodingContainer<Key>) -> Field {
            guard let key = Key(stringValue: name), c.contains(key) else { return .absent }
            if (try? c.decodeNil(forKey: key)) == true { return .absent }
            if let one = try? c.decode(String.self, forKey: key) {
                let trimmed = one.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty || trimmed == "-" ? .absent : .words(trimmed)
            }
            if let many = try? c.decode([String].self, forKey: key) {
                let kept = many.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                return kept.isEmpty ? .absent : .words(kept.joined(separator: ", "))
            }
            if name == "page", let number = try? c.decode(Int.self, forKey: key) { return .words(String(number)) }
            return .unreadable
        }
    }
}

extension VaultFactWords.Version: Decodable {
    /// `"1.0"`, `"1"` or `1`.
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let whole = try? c.decode(Int.self) {
            self.init(major: whole, minor: 0)
            return
        }
        let parts = try c.decode(String.self).split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...2).contains(parts.count), let major = parts[0], major >= 0,
              let minor = parts.count == 2 ? parts[1] : 0, minor >= 0 else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a version")
        }
        self.init(major: major, minor: minor)
    }
}

extension VaultFactWords.Quantity: Decodable {
    private enum CodingKeys: String, CodingKey { case name, words, unit }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decode(String.self, forKey: .name),
                  words: try c.decodeIfPresent([String].self, forKey: .words) ?? [],
                  unit: try c.decodeIfPresent(String.self, forKey: .unit))
    }
}

extension VaultFactWords.Value: Decodable {
    private enum CodingKeys: String, CodingKey {
        case name, words
        case tableWords = "table_words"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decode(String.self, forKey: .name),
                  words: try c.decodeIfPresent([String].self, forKey: .words) ?? [],
                  tableWords: try c.decodeIfPresent([String].self, forKey: .tableWords) ?? [])
    }
}

extension VaultFactWords.Condition: Decodable {
    private enum CodingKeys: String, CodingKey { case name, headings, values }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decode(String.self, forKey: .name),
                  headings: try c.decodeIfPresent([String].self, forKey: .headings) ?? [],
                  values: try c.decodeIfPresent([VaultFactWords.Value].self, forKey: .values) ?? [])
    }
}

extension VaultFactWords.Named: Decodable {
    private enum CodingKeys: String, CodingKey { case name, words }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decode(String.self, forKey: .name),
                  words: try c.decodeIfPresent([String].self, forKey: .words) ?? [])
    }
}
