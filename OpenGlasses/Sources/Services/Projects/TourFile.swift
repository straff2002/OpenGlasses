import CryptoKit
import Foundation

/// A tour as one person sends it to another (Plan OG P1): its name, its stops and its documents'
/// text, in plain JSON of the app's own type, `.avenkintour`.
///
/// **There is no field for anything of the sender's.** No persona, no model, no prompt, no wake
/// phrase and no current stop: the schema can't carry them, so a mistake elsewhere can't send them.
/// The receiving phone makes its own persona (`TourFileService`).
///
/// **Days travel as days.** A stop's date and the date the plan was written are "2026-05-12", not
/// an instant: a tour made in Auckland and opened in Rome is still planned for the same days.
///
/// Reading is strict (`TourFileCodec`): an unknown field, a newer version or a file over a limit is
/// refused and says so.
struct TourFile: Equatable {
    /// The same on every phone the tour reaches, so a tour already here is recognised.
    var tourId: String
    /// Rises each time the tour is sent with something changed.
    var revision: Int
    /// The `version` this one was changed from, or nil for the first one sent. Two people can both
    /// send a "revision 2"; this says which one each started from.
    var basedOn: String?
    var contents: Contents

    /// What the tour says, apart from which sending of it this is.
    struct Contents: Codable, Equatable {
        var name: String
        var plannedOn: String?
        var stops: [Stop]
        var documents: [Document]
        /// The language spoken on the tour, as a locale such as "vi-VN" (Plan OH). Version 2.
        var spokenLanguage: String? = nil
        /// The bookings the sender chose to send (Plan OK P5). Version 3.
        var bookings: [Booking] = []

        /// A digest of everything here. Two files with the same contents have the same version,
        /// whoever sent them and however often.
        var version: String {
            struct Summary: Encodable {
                let name: String, plannedOn: String?, stops: [Stop], documents: [[String]]
                let spokenLanguage: String?
                /// Nil without any, so a tour with none keeps the version it had before bookings were sent.
                let bookings: [Booking]?
            }
            let summary = Summary(name: name, plannedOn: plannedOn, stops: stops,
                                  documents: documents.map { [$0.id, $0.name, $0.sourceType, $0.digest] },
                                  spokenLanguage: spokenLanguage, bookings: bookings.isEmpty ? nil : bookings)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = (try? encoder.encode(summary)) ?? Data()
            return TourFile.digest(data)
        }

        /// The oldest format version that can carry this: 3 with a booking, 2 once a language is set,
        /// else 1, so a tour without either still opens on a phone that only knows version 1, and one
        /// with more is refused there as newer.
        var formatVersion: Int {
            guard bookings.isEmpty else { return 3 }
            return spokenLanguage == nil && stops.allSatisfy { $0.spokenLanguage == nil } ? 1 : 2
        }
    }

    struct Stop: Codable, Equatable {
        var id: String
        var title: String
        var date: String?
        var place: TourPlace?
        /// Ids of this file's documents.
        var documents: [String]
        /// The language spoken here, when it isn't the tour's (Plan OH). Version 2.
        var spokenLanguage: String? = nil
    }

    struct Document: Codable, Equatable {
        /// The same on every phone the tour reaches, unlike the id a phone gives its own copy.
        var id: String
        var name: String
        var sourceType: String
        var text: String
        /// SHA-256 of `text`, in hex.
        var digest: String

        init(id: String, name: String, sourceType: String, text: String) {
            self.id = id
            self.name = name
            self.sourceType = sourceType
            self.text = text
            self.digest = TourFile.digest(Data(text.utf8))
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - The type

    static let fileExtension = "avenkintour"
    static let typeIdentifier = "com.openglasses.app.tour"
    static let formatName = "avenkin.tour/"
    static let currentVersion = 3

    enum Limit {
        static let bytes = 10 * 1024 * 1024
        static let stops = 100
        static let documents = 200
        static let bookings = 200
        static let titleCharacters = 80
        static let documentNameCharacters = 120
        static let idCharacters = 64
    }

    /// "rome.avenkintour": the tour's name, made safe for a file.
    static func fileName(for name: String) -> String {
        let safe = name.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-").lowercased()
        return "\(safe.isEmpty ? "tour" : String(safe.prefix(60))).\(fileExtension)"
    }
}

// MARK: - Days

/// A calendar day as a tour file writes it, "2026-05-12".
enum TourDay {
    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// The day `date` falls on where this phone is.
    static func string(from date: Date, timeZone: TimeZone = .current) -> String {
        let parts = gregorian(timeZone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The start of that day where this phone is, or nil when it isn't a real day.
    static func date(from string: String, timeZone: TimeZone = .current) -> Date? {
        guard string.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let numbers = string.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        let calendar = gregorian(timeZone)
        let parts = DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])
        guard let date = calendar.date(from: parts), self.string(from: date, timeZone: timeZone) == string else { return nil }
        return date
    }
}

// MARK: - Reading and writing

enum TourFileCodec {

    /// Why a file isn't opened. Each is one sentence on the review sheet; nothing is kept.
    enum Refusal: Error, Equatable {
        case tooLarge
        case notATour
        case newerVersion
        case unknownField(String)
        case tooManyStops
        case tooManyDocuments
        case tooManyBookings
        case damaged
    }

    private struct Wire: Codable {
        var format: String
        var tourId: String
        var revision: Int
        var basedOn: String?
        var name: String
        var plannedOn: String?
        var stops: [TourFile.Stop]
        var documents: [TourFile.Document]
        var spokenLanguage: String?
        var bookings: [TourFile.Booking]?
    }

    /// The file's bytes, or why it can't be sent. The limits are the reader's, so nothing is sent
    /// that another phone would refuse.
    static func encode(_ file: TourFile) throws -> Data {
        guard file.contents.stops.count <= TourFile.Limit.stops else { throw Refusal.tooManyStops }
        guard file.contents.documents.count <= TourFile.Limit.documents else { throw Refusal.tooManyDocuments }
        guard file.contents.bookings.count <= TourFile.Limit.bookings else { throw Refusal.tooManyBookings }
        let wire = Wire(format: "\(TourFile.formatName)\(file.contents.formatVersion)", tourId: file.tourId,
                        revision: file.revision, basedOn: file.basedOn, name: file.contents.name,
                        plannedOn: file.contents.plannedOn, stops: file.contents.stops,
                        documents: file.contents.documents, spokenLanguage: file.contents.spokenLanguage,
                        bookings: file.contents.bookings.isEmpty ? nil : file.contents.bookings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(wire)
        guard data.count <= TourFile.Limit.bytes else { throw Refusal.tooLarge }
        return data
    }

    static func decode(_ data: Data) -> Result<TourFile, Refusal> {
        guard data.count <= TourFile.Limit.bytes else { return .failure(.tooLarge) }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let format = root["format"] as? String, format.hasPrefix(TourFile.formatName),
              let version = Int(format.dropFirst(TourFile.formatName.count)), version >= 1 else {
            return .failure(.notATour)
        }
        // Before the fields: a newer version's fields are expected to be unknown here.
        guard version <= TourFile.currentVersion else { return .failure(.newerVersion) }
        if let unknown = unknownField(in: root) { return .failure(.unknownField(unknown)) }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { return .failure(.damaged) }
        guard wire.stops.count <= TourFile.Limit.stops else { return .failure(.tooManyStops) }
        guard wire.documents.count <= TourFile.Limit.documents else { return .failure(.tooManyDocuments) }
        guard (wire.bookings ?? []).count <= TourFile.Limit.bookings else { return .failure(.tooManyBookings) }
        let file = TourFile(tourId: wire.tourId, revision: wire.revision, basedOn: wire.basedOn,
                            contents: .init(name: wire.name, plannedOn: wire.plannedOn,
                                            stops: wire.stops, documents: wire.documents,
                                            spokenLanguage: wire.spokenLanguage, bookings: wire.bookings ?? []))
        return isSound(file) ? .success(file) : .failure(.damaged)
    }

    // MARK: - Checks

    private static let rootFields: Set<String> = ["format", "tourId", "revision", "basedOn", "name", "plannedOn",
                                                  "stops", "documents", "spokenLanguage", "bookings"]
    private static let stopFields: Set<String> = ["id", "title", "date", "place", "documents", "spokenLanguage"]
    private static let placeFields: Set<String> = ["latitude", "longitude", "radiusMeters"]
    private static let documentFields: Set<String> = ["id", "name", "sourceType", "text", "digest"]

    /// The first field this version doesn't know, as it may be shown, or nil.
    private static func unknownField(in root: [String: Any]) -> String? {
        func extra(_ object: [String: Any], _ known: Set<String>) -> String? {
            object.keys.filter { !known.contains($0) }.min().map { TourText.oneLine($0, limit: 40) }
        }
        if let field = extra(root, rootFields) { return field }
        for stop in root["stops"] as? [[String: Any]] ?? [] {
            if let field = extra(stop, stopFields) { return field }
            if let place = stop["place"] as? [String: Any], let field = extra(place, placeFields) { return field }
        }
        for document in root["documents"] as? [[String: Any]] ?? [] {
            if let field = extra(document, documentFields) { return field }
        }
        for booking in root["bookings"] as? [[String: Any]] ?? [] {
            if let field = extra(booking, TourFile.Booking.fields) { return field }
            for time in ["starts", "ends"].compactMap({ booking[$0] as? [String: Any] }) {
                if let field = extra(time, TourFile.BookingClock.fields) { return field }
            }
        }
        return nil
    }

    /// Everything the rest of the app may take for granted about a file it has read.
    private static func isSound(_ file: TourFile) -> Bool {
        let documentIds = file.contents.documents.map(\.id)
        let stopIds = file.contents.stops.map(\.id)
        guard isId(file.tourId), (1...1_000_000).contains(file.revision),
              (documentIds + stopIds).allSatisfy({ isId($0) }),
              Set(documentIds).count == documentIds.count, Set(stopIds).count == stopIds.count else { return false }
        if let basedOn = file.basedOn, !isDigest(basedOn) { return false }
        if let plannedOn = file.contents.plannedOn, TourDay.date(from: plannedOn) == nil { return false }
        if let language = file.contents.spokenLanguage, !isLanguage(language) { return false }
        let known = Set(documentIds)
        let stopsSound = file.contents.stops.allSatisfy { stop -> Bool in
            guard Set(stop.documents).count == stop.documents.count,
                  stop.documents.allSatisfy({ known.contains($0) }) else { return false }
            if let date = stop.date, TourDay.date(from: date) == nil { return false }
            if let place = stop.place, !isPlace(place) { return false }
            if let language = stop.spokenLanguage, !isLanguage(language) { return false }
            return true
        }
        let bookings = file.contents.bookings
        let bookingsSound = Set(bookings.map(\.id)).count == bookings.count && bookings.allSatisfy { booking in
            booking.booking != nil && booking.document.map(known.contains) ?? true
        }
        return stopsSound && bookingsSound && file.contents.documents.allSatisfy { document in
            !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && document.digest == TourFile.digest(Data(document.text.utf8))
        }
    }

    static func isId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= TourFile.Limit.idCharacters
            && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    private static func isDigest(_ text: String) -> Bool {
        text.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
    }

    /// A language's locale as captions name it, "vi-VN" or "zh-Hant-TW", and nothing longer or freer.
    static func isLanguage(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8}){0,3}$"#, options: .regularExpression) != nil
    }

    /// `language` if a tour file may carry it, else nil.
    static func language(_ language: String?) -> String? {
        language.flatMap { isLanguage($0) ? $0 : nil }
    }

    static func isPlace(_ place: TourPlace) -> Bool {
        abs(place.latitude) <= 90 && abs(place.longitude) <= 180
            && place.radiusMeters > 0 && place.radiusMeters <= 100_000
    }
}

extension TourFileCodec.Refusal {
    var sentence: String {
        switch self {
        case .tooLarge:
            return String(localized: "This tour file is too large to open.")
        case .notATour:
            return String(localized: "This isn't a tour file Avenkin can read.")
        case .newerVersion:
            return String(localized: "This tour was sent from a newer version of Avenkin. Update the app, then open it again.")
        case .unknownField(let name):
            return String(localized: "This tour file has something in it that Avenkin doesn't know (\(name)), so it wasn't opened.")
        case .tooManyStops:
            return String(localized: "This tour has more than \(TourFile.Limit.stops) stops, so it can't be opened or sent as one file.")
        case .tooManyDocuments:
            return String(localized: "This tour has more than \(TourFile.Limit.documents) documents, so it can't be opened or sent as one file.")
        case .tooManyBookings:
            return String(localized: "This tour has more than \(TourFile.Limit.bookings) bookings, so it can't be opened or sent as one file.")
        case .damaged:
            return String(localized: "This tour file is damaged. Ask for it to be sent again.")
        }
    }
}

// MARK: - Text

enum TourText {
    /// `text` on one line, without characters that draw nothing or turn the text around, and no
    /// longer than `limit`, cut at a word where there is one.
    static func oneLine(_ text: String, limit: Int) -> String {
        var visible = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator:
                visible.append(" ")
            case .format:
                // The two joiners shape words in several scripts and hold emoji together. Every
                // other format character only hides or reorders text.
                if scalar == "\u{200C}" || scalar == "\u{200D}" { visible.append(scalar) }
            default:
                visible.append(scalar)
            }
        }
        let line = String(visible).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard line.count > limit else { return line }
        let cut = line.prefix(limit - 1)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return String(atWord).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }
}
