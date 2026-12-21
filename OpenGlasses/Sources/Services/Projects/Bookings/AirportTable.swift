import Foundation

/// The bundled table of airports with scheduled passenger service (Plan OK decision 7): IATA code,
/// name, city, country and IANA time zone. It gives a flight's times their zones, says whether a
/// flight is domestic, and is how the text reader tells an airport code from any other three
/// capital letters.
///
/// Made from public-domain data by `Scripts/generate-airport-table.py` and bundled as
/// `Airports/airports.tsv`. An airport the table has without a zone, or one this phone's time zone
/// data doesn't know, has no zone here: a time there is kept as local and said that way, never
/// given a guessed zone.
struct AirportTable {

    struct Airport: Equatable {
        let code: String
        let name: String
        let city: String
        /// ISO 3166-1 alpha-2.
        let country: String
        let timeZoneId: String?

        var timeZone: TimeZone? { timeZoneId.flatMap(TimeZone.init(identifier:)) }
    }

    private let airports: [String: Airport]

    var count: Int { airports.count }
    var all: [Airport] { airports.values.sorted { $0.code < $1.code } }

    /// The table in the app's bundle. Empty when the file is missing, so nothing is recognised as an
    /// airport rather than anything being guessed.
    static let bundled: AirportTable = {
        guard let url = Bundle.main.url(forResource: "airports", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return AirportTable(tsv: "") }
        return AirportTable(tsv: text)
    }()

    /// Reads the table's lines: code, name, city, country, zone, separated by tabs. A line starting
    /// with "#" is a comment; a line that isn't five fields with a three-letter code is skipped.
    init(tsv: String) {
        var airports: [String: Airport] = [:]
        tsv.enumerateLines { line, _ in
            guard !line.hasPrefix("#") else { return }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 5, Self.isCode(fields[0]), airports[fields[0]] == nil else { return }
            let zone = fields[4].isEmpty ? nil : fields[4]
            airports[fields[0]] = Airport(code: fields[0], name: fields[1], city: fields[2], country: fields[3],
                                          timeZoneId: zone.flatMap { TimeZone(identifier: $0) == nil ? nil : $0 })
        }
        self.airports = airports
    }

    init(_ airports: [Airport]) {
        self.airports = Dictionary(airports.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func airport(_ code: String) -> Airport? { airports[code.uppercased()] }

    func contains(_ code: String) -> Bool { airports[code] != nil }

    /// Whether a flight between two airports stays in one country, or nil when either isn't known.
    func isDomestic(from departure: String, to arrival: String) -> Bool? {
        guard let from = airport(departure), let to = airport(arrival) else { return nil }
        return from.country == to.country
    }

    /// Three capital letters A–Z: the shape of an IATA airport code, whether or not the table has it.
    static func isCode(_ text: String) -> Bool {
        text.count == 3 && text.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) }
    }
}
