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
///   "hazards": [{ "name": "gas", "words": ["burner box"] }]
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
/// No manifest names the file yet. The manifest's `facts` key and installing the file are the next
/// phase's; nothing here opens a vault.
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
        case quantities, conditions, terms, abbreviations, hazards
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Version.self, forKey: .version)
        quantities = try c.decodeIfPresent([Quantity].self, forKey: .quantities) ?? []
        conditions = try c.decodeIfPresent([Condition].self, forKey: .conditions) ?? []
        terms = try c.decodeIfPresent([Named].self, forKey: .terms) ?? []
        abbreviations = try c.decodeIfPresent([Abbreviation].self, forKey: .abbreviations) ?? []
        hazards = try c.decodeIfPresent([Named].self, forKey: .hazards) ?? []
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
