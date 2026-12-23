import Foundation

/// Reads a boarding pass from a Wallet pass (Plan OK P0): a `.pkpass` is a zip whose `pass.json`
/// carries typed fields. Read with the app's own strict `ZipArchiveReader`; nothing in the pass is
/// run, opened or followed, the pass is not added to Wallet, and its signature is not needed to read
/// what it says (the person shared it, and every booking is reviewed before it is kept).
///
/// The pass's semantic tags are read first (airline, flight, airports, times, gate, terminal,
/// seat, boarding group, confirmation number), then its visible fields by their keys and labels.
/// A flight is kept only with its number, both airports and a departure date.
enum WalletPassReader {

    enum Limit {
        static let passBytes = 10 * 1024 * 1024
        static let passJSONBytes = 512 * 1024
    }

    /// The boarding pass in a `.pkpass` file's bytes, or an empty reading.
    static func read(pkpass data: Data, documentId: String? = nil, airports: AirportTable = .bundled,
                     newId: () -> String = { UUID().uuidString }) -> BookingReading {
        guard data.count <= Limit.passBytes, let archive = ZipArchiveReader(data: data),
              let json = archive.entryData(named: "pass.json", maximumUncompressedSize: Limit.passJSONBytes) else {
            return BookingReading()
        }
        return read(passJSON: json, documentId: documentId, airports: airports, newId: newId)
    }

    /// The boarding pass in a `pass.json`'s bytes.
    static func read(passJSON data: Data, documentId: String? = nil, airports: AirportTable = .bundled,
                     newId: () -> String = { UUID().uuidString }) -> BookingReading {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pass = root["boardingPass"] as? [String: Any] else { return BookingReading() }
        // Only an air pass is a flight; a train or bus boarding pass is left for a later phase.
        if let transit = pass["transitType"] as? String, transit != "PKTransitTypeAir" { return BookingReading() }
        let semantics = root["semantics"] as? [String: Any] ?? [:]
        let fields = Fields(pass)

        let carrierHint = semantics["airlineCode"] ?? fields.value(keys: ["airline", "carrier"], labels: [])
        let flightNumber = BookingFields.flightNumber(semantics["flightCode"], carrier: carrierHint)
            ?? BookingFields.flightNumber(semantics["flightNumber"], carrier: carrierHint)
            ?? BookingFields.flightNumber(fields.value(keys: ["flight", "flightnumber", "flightno"],
                                                       labels: ["flight"]), carrier: carrierHint)
        let departure = BookingFields.airportCode(semantics["departureAirportCode"])
            ?? BookingFields.airportCode(fields.value(keys: ["origin", "depart", "departure", "from"],
                                                      labels: ["from", "origin", "depart"]))
        let arrival = BookingFields.airportCode(semantics["destinationAirportCode"])
            ?? BookingFields.airportCode(fields.value(keys: ["destination", "arrive", "arrival", "to"],
                                                      labels: ["to", "destination", "arrive"]))
        let departureZone = departure.flatMap { airports.airport($0)?.timeZoneId }
        let arrivalZone = arrival.flatMap { airports.airport($0)?.timeZoneId }
        let leaves = BookingFields.localTime(semantics["currentDepartureDate"], zoneId: departureZone)
            ?? BookingFields.localTime(semantics["originalDepartureDate"], zoneId: departureZone)
            ?? fields.date(keys: ["departs", "departure", "departuretime", "departuredate", "date"],
                           labels: ["depart", "date"], zoneId: departureZone)
            ?? BookingFields.localTime(root["relevantDate"], zoneId: departureZone)
        let lands = BookingFields.localTime(semantics["currentArrivalDate"], zoneId: arrivalZone)
            ?? BookingFields.localTime(semantics["originalArrivalDate"], zoneId: arrivalZone)
            ?? fields.date(keys: ["arrives", "arrival", "arrivaltime", "arrivaldate"], labels: ["arrive"],
                           zoneId: arrivalZone)

        guard let flightNumber, let departure, let arrival, departure != arrival, let leaves else {
            return BookingReading(incomplete: 1)
        }
        let seats = (semantics["seats"] as? [[String: Any]])?.compactMap { seat in
            BookingFields.text(seat["seatNumber"], limit: BookingFields.Limit.short)
                ?? [seat["seatRow"], seat["seatSection"]].compactMap { BookingFields.text($0) }.joined().nilIfEmpty
        }
        let flight = TourBooking.Flight(
            carrierCode: flightNumber.carrier, number: flightNumber.number,
            airlineName: BookingFields.text(semantics["airlineName"]) ?? BookingFields.text(root["organizationName"]),
            departureAirport: departure, arrivalAirport: arrival, departure: leaves, arrival: lands,
            departureTerminal: BookingFields.text(semantics["departureTerminal"], limit: BookingFields.Limit.short)
                ?? fields.short(keys: ["terminal", "departureterminal"], labels: ["terminal"]),
            arrivalTerminal: BookingFields.text(semantics["destinationTerminal"], limit: BookingFields.Limit.short),
            gate: BookingFields.text(semantics["departureGate"], limit: BookingFields.Limit.short)
                ?? fields.short(keys: ["gate"], labels: ["gate"]),
            seat: seats?.first ?? fields.short(keys: ["seat"], labels: ["seat"]),
            boardingGroup: BookingFields.text(semantics["boardingGroup"], limit: BookingFields.Limit.short)
                ?? fields.short(keys: ["group", "boardinggroup", "zone"], labels: ["group", "zone"]))
        let reference = BookingFields.reference(semantics["confirmationNumber"])
            ?? BookingFields.reference(fields.value(keys: ["confirmation", "pnr", "bookingreference", "recordlocator", "reference"],
                                                    labels: ["confirmation", "confirmationnumber", "bookingreference", "pnr", "reference"]))
        return BookingReading(bookings: [TourBooking(id: newId(), details: .flight(flight), origin: .walletPass,
                                                     documentId: documentId, reference: reference)])
    }

    /// A pass's visible fields, from every row of it, found by key first and then by a label that is
    /// exactly the word looked for (a label is often only a city's name).
    private struct Fields {
        let all: [[String: Any]]

        init(_ pass: [String: Any]) {
            all = ["headerFields", "primaryFields", "secondaryFields", "auxiliaryFields", "backFields"]
                .flatMap { pass[$0] as? [[String: Any]] ?? [] }
        }

        private static func fold(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter }
        }

        func value(keys: [String], labels: [String]) -> Any? {
            for key in keys {
                if let field = all.first(where: { ($0["key"] as? String).map(Self.fold) == key }) { return field["value"] }
            }
            for label in labels {
                if let field = all.first(where: { ($0["label"] as? String).map(Self.fold) == label }) {
                    return field["value"]
                }
            }
            return nil
        }

        func short(keys: [String], labels: [String]) -> String? {
            BookingFields.text(value(keys: keys, labels: labels), limit: BookingFields.Limit.short)
        }

        func date(keys: [String], labels: [String], zoneId: String?) -> BookingTime? {
            BookingFields.localTime(value(keys: keys, labels: labels), zoneId: zoneId)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
