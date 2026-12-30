import Foundation

/// Which reading a spoken correction is for (Plan GB P3). Pure.
///
/// A correction used to fall back to the latest reading of any kind, on any unit. With only supply
/// air on the job, a correction of "return air" to 120 put 120 on supply air. Readings go on the
/// customer's record, so a correction that can't be matched to one reading now changes nothing.
///
/// - **An id** picks its own reading, on any unit, unless the name given with it is for another
///   measurement. No model is shown an id, so one that isn't on the job was made up: the name is
///   used instead, and with no name nothing is changed.
/// - **A name** picks a reading on the current unit. The same name wins, and the latest with it,
///   unless the unit points to another reading. Otherwise the names may differ only by what kind of
///   measurement they say ("supply air" and "supply air temperature"), and every other word has to
///   be there, in order. A kind that is asked for, by name or unit, has to be known for the reading,
///   from its name or its unit. More than one match is refused. Kinds are read in English only: in
///   another language the name has to be the same.
/// - **Neither** picks the latest reading on the current unit ("no, 135").
///
/// A size of something on the job (Plan PD) counts on every unit. Its name may leave out words, as
/// long as it says the side and only one size has them all: "alcove width" for "alcove top width".
enum ReadingCorrection {

    /// Why nothing was changed.
    enum Refusal: Error, Equatable {
        /// No name was given, and this unit has no reading.
        case noneOnThisUnit(elsewhere: Bool)
        /// Nothing on this unit is called that.
        case notFound(String)
        /// Each reading it could be, with its value.
        case several(String, [String])
        case unknownId
        /// The id is for a reading of something else.
        case idIsForAnother(String)
        case noValue
        /// What was given can't be a size, and the reading is one. The question to ask.
        case notASize(String)

        /// What the tool says. The model reads it, and a downloaded model's loop can say it aloud
        /// (`LocalToolLoop.spokenResult(of:)`). It never opens as a save does. It names other
        /// readings only when one of them has to be picked, so no model is handed a wrong one to
        /// correct instead.
        var message: String {
            switch self {
            case .noneOnThisUnit(elsewhere: false):
                return "There is no earlier reading to correct. Record it with record_reading."
            case .noneOnThisUnit(elsewhere: true):
                return "There is no reading on this unit to correct, so nothing was changed. The job's readings "
                    + "are on another unit. Only record this one if it was taken on this unit."
            case .notFound(let name):
                return "There is no reading for \(Self.clipped(name)) on this unit to correct, so nothing was "
                    + "changed. If it's a new reading, record it. If not, ask which reading to change."
            case .several(let name, let readings):
                return "Could not tell which \(Self.clipped(name)) reading to correct, so nothing was changed. It could be "
                    + readings.prefix(3).map(Self.clipped).joined(separator: " or ") + ". Ask which one."
            case .unknownId:
                return "There is no reading with that id on this job, so nothing was changed. Say what was measured, "
                    + "or leave the id out for the latest reading on this unit."
            case .idIsForAnother(let name):
                return "There is no reading for \(Self.clipped(name)) with that id, so nothing was changed. "
                    + "Ask which reading to change."
            case .noValue:
                return "Say the corrected value."
            case .notASize(let question):
                return question
            }
        }

        private static func clipped(_ text: String) -> String {
            String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(48))
        }
    }

    /// - Parameters:
    ///   - readings: every reading on the job, oldest first.
    ///   - scope: the current unit's.
    static func target(id: String?, quantity: String?, unit: String?, in readings: [SpokenReading],
                       scope: String) -> Result<SpokenReading, Refusal> {
        // A chain's read-back is worked, not said: it is never what "no, 135" corrects.
        let said = readings.filter { !$0.isRuleChain }
        let name = given(quantity).flatMap { name -> String? in
            isGeneric(name) && !said.contains { isSameName($0.quantity, name) } ? nil : name
        }
        if let id = given(id) {
            if let reading = said.first(where: { $0.id == id }) {
                guard let name else { return .success(reading) }
                guard case .success = match(name, unit: unit, in: [reading]) else {
                    return .failure(.idIsForAnother(name))
                }
                return .success(reading)
            }
            if name == nil { return .failure(.unknownId) }
        }
        // A value already corrected is not another reading it could be.
        let superseded = Set(readings.compactMap(\.supersedes))
        let standing = said.filter { ($0.unitScope == scope || $0.isDimension) && !superseded.contains($0.id) }
        if let name {
            let found = match(name, unit: unit, in: standing)
            guard case .failure(.notFound) = found else { return found }
            return dimension(name, in: standing) ?? found
        }
        guard let latest = standing.last else { return .failure(.noneOnThisUnit(elsewhere: !said.isEmpty)) }
        return .success(latest)
    }

    /// The one size whose name holds every word of `name`, which has to say a side. Nil when none does.
    private static func dimension(_ name: String, in readings: [SpokenReading]) -> Result<SpokenReading, Refusal>? {
        func plain(_ name: String) -> Set<String> {
            Set(JobDimensions.words(name).filter { !["of", "the"].contains($0) }
                .map { DimensionSide(said: $0)?.rawValue ?? $0 })
        }
        let wanted = plain(name)
        guard let side = wanted.lazy.compactMap(DimensionSide.init(rawValue:)).first else { return nil }
        let matches = readings.filter { $0.isDimension && $0.side == side && wanted.isSubset(of: plain($0.quantity)) }
        guard let latest = matches.last else { return nil }
        // Measured twice under one name, the latest is meant, as for any reading.
        guard Set(matches.map { plain($0.quantity) }).count == 1 else {
            return .failure(.several(name, matches.reversed().map { "\($0.quantity) \($0.valueWithUnit)" }))
        }
        return .success(latest)
    }

    private static func match(_ name: String, unit: String?,
                              in readings: [SpokenReading]) -> Result<SpokenReading, Refusal> {
        let wanted = Measurement(name, unit: unit)
        let givenKind = Kind(unit: unit)
        let same = readings.filter { isSameName($0.quantity, name) }
        // "Suction, 45 °F" is not the suction in psig when there is a suction temperature too. With
        // nothing else it could be, the unit is part of what is corrected ("volts, not amps").
        let sameWins = !same.isEmpty && (givenKind == nil || same.contains { kind(of: $0) == givenKind })
        var matches = sameWins ? same : readings.filter { reading in
            let held = Measurement(reading.quantity, unit: reading.unit)
            return isSameName(reading.quantity, name)
                || (held.words == wanted.words && (wanted.kind == nil || wanted.kind == held.kind))
        }
        if let givenKind, !isOneMeasurement(matches) {
            let ofKind = matches.filter { (kind(of: $0) ?? givenKind) == givenKind }
            if !ofKind.isEmpty { matches = ofKind }
        }
        guard let latest = matches.last else { return .failure(.notFound(name)) }
        guard isOneMeasurement(matches) else {
            var found: [String] = []
            for reading in matches.reversed() {
                let label = "\(reading.quantity) \(reading.valueWithUnit)"
                if !found.contains(label) { found.append(label) }
            }
            return .failure(.several(name, found))
        }
        return .success(latest)
    }

    /// Whether `readings` are one thing measured, perhaps more than once: one name, and no two kinds.
    private static func isOneMeasurement(_ readings: [SpokenReading]) -> Bool {
        Set(readings.map { words(in: $0.quantity) }).count <= 1
            && Set(readings.compactMap(kind(of:))).count <= 1
    }

    private static func kind(of reading: SpokenReading) -> Kind? {
        Measurement(reading.quantity, unit: reading.unit).kind
    }

    // MARK: - Names

    private static func given(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func isSameName(_ one: String, _ other: String) -> Bool {
        words(in: one) == words(in: other)
    }

    /// "The last reading", "it", "that one": says which, but nothing that was measured.
    private static func isGeneric(_ name: String) -> Bool {
        let generic: Set<String> = ["the", "this", "that", "it", "my", "one", "last", "latest", "most", "recent",
                                    "reading", "value", "measurement"]
        return words(in: name).allSatisfy(generic.contains)
    }

    /// Lowercased words. A hyphen inside one splits it ("supply-air"). Any other sign is kept, so
    /// "+24V rail" and "-24V rail" stay apart. So is "a", which names a phase, and so are accents,
    /// which can be all that tells two names apart.
    static func words(in name: String) -> [String] {
        let around = CharacterSet(charactersIn: ".,:;!?()[]\"'\u{201C}\u{201D}\u{2018}\u{2019}")
        return name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"(?<=[\p{L}\p{N}])[-_\x{2010}-\x{2013}](?=[\p{L}\p{N}])"#, with: " ",
                                  options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: around) }
            .filter { !$0.isEmpty }
    }

    /// A name split into the words that say which measurement it is, and its kind.
    private struct Measurement {
        let words: [String]
        let kind: Kind?

        init(_ name: String, unit: String?) {
            var words = ReadingCorrection.words(in: name)
            func dropLeading() { while words.count > 1, ["the", "my", "this", "that"].contains(words[0]) { words.removeFirst() } }
            dropLeading()
            while words.count > 1, let last = words.last, ["reading", "value", "measurement"].contains(last) {
                words.removeLast()
            }
            var kind: Kind?
            // Only where it says the kind: "pressure switch" is a switch.
            if let found = words.last.flatMap(Kind.init(word:)) {
                kind = found
                words.removeLast()
            } else if words.count > 2, ["of", "at"].contains(words[1]), let found = Kind(word: words[0]) {
                kind = found
                words.removeFirst(2)
                dropLeading()
            }
            if kind == nil {
                // Air with no unit is a temperature, as it is said.
                kind = Kind(unit: unit) ?? (words.last == "air" ? .temperature : nil)
            }
            self.words = words
            self.kind = kind
        }
    }

    private enum Kind: Hashable {
        case temperature, pressure, voltage, current, resistance, capacitance
        /// A unit of something else ("cfm"), by its own name.
        case other(String)

        init?(word: String) {
            switch word {
            case "temperature", "temperatures", "temp", "temps": self = .temperature
            case "pressure", "pressures", "psi", "psig": self = .pressure
            case "voltage", "voltages", "volt", "volts": self = .voltage
            case "current", "amperage", "amp", "amps": self = .current
            case "resistance", "ohm", "ohms": self = .resistance
            case "capacitance": self = .capacitance
            default: return nil
            }
        }

        init?(unit: String?) {
            let name = (SpokenReading.normalisedUnit(unit) ?? "").lowercased()
                .filter { $0.isLetter || $0.isNumber || "°%\"".contains($0) }
            switch name {
            case "": return nil
            case "°", "°f", "°c", "degree", "degrees", "deg": self = .temperature
            case "psi", "psig", "psia", "pa", "kpa", "bar", "mbar", "inwc", "incheswc", "\"wc", "wc", "inh2o",
                 "incheswatercolumn", "inchesofwatercolumn", "inchesofwater", "inhg", "inchesofmercury",
                 "micron", "microns":
                self = .pressure
            case "v", "volt", "volts", "vac", "vdc", "voltsac", "voltsdc", "mv", "millivolt", "millivolts", "kv":
                self = .voltage
            case "a", "amp", "amps", "ampere", "amperes", "ma", "milliamp", "milliamps", "\u{B5}a", "\u{3BC}a", "ua",
                 "microamp", "microamps":
                self = .current
            case "\u{3C9}", "ohm", "ohms", "k\u{3C9}", "kohm", "kohms", "kiloohm", "kiloohms", "kilohm", "kilohms",
                 "m\u{3C9}", "mohm", "mohms", "megaohm", "megaohms", "megohm", "megohms":
                self = .resistance
            case "\u{B5}f", "\u{3BC}f", "uf", "mfd", "microfarad", "microfarads": self = .capacitance
            default: self = .other(name)
            }
        }
    }
}
