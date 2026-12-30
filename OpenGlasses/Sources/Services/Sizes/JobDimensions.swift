import Foundation

/// Which way a size was measured (Plan PD §3).
enum DimensionSide: String, Codable, CaseIterable, Sendable {
    case width, height, depth, length, diameter

    /// The side a word names: "width", "wide". Nil for anything else.
    init?(said word: String) {
        switch word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "width", "wide": self = .width
        case "height", "high", "tall": self = .height
        case "depth", "deep": self = .depth
        case "length", "long": self = .length
        case "diameter", "dia": self = .diameter
        default: return nil
        }
    }
}

/// The sizes kept on a job, for the size check to use by name (Plan PD P2). Pure.
///
/// A dimension is a reading with a subject ("alcove"), a side and an exact length, so corrections,
/// the work record and the handover carry it. It belongs to the job, not to one machine.
///
/// It never picks between two things: a name that could be either is asked about.
struct JobDimensions {

    /// The dimensions that stand, oldest first. A corrected one is not among them.
    let current: [SpokenReading]

    init(readings: [SpokenReading]) {
        let superseded = Set(readings.compactMap(\.supersedes))
        current = readings.filter { $0.isDimension && !superseded.contains($0.id) }
    }

    // MARK: - Taking one

    /// A size as it will be stored: what was said, and the length the app understood.
    struct Entry: Equatable {
        let subject: String
        let side: DimensionSide
        let quantity: String
        let value: String
        let unit: String?
        let length: Length
    }

    /// What a `reading` call names.
    enum Naming: Equatable {
        /// Not a size: recorded as any other reading is.
        case ordinary
        case dimension(subject: String, side: DimensionSide, quantity: String)
        case missingSide(subject: String)
        case missingSubject(DimensionSide)
    }

    /// - Parameter isLength: the value came with a unit of length, so it is a size whatever it is called.
    static func naming(quantity: String?, subject: String?, side: String?, isLength: Bool) -> Naming {
        let quantity = cleaned(quantity), given = cleaned(subject)
        let named = words(quantity)
        let saidSide = cleaned(side)
        let inName = named.last.flatMap(DimensionSide.init(said:))
            ?? named.compactMap(DimensionSide.init(said:)).first

        if given.isEmpty, saidSide.isEmpty {
            // "Alcove width 900 mm" with neither field: a model can leave them out, and the
            // router for downloaded models only knows a quantity.
            guard isLength, let last = named.last, let found = DimensionSide(rawValue: last) else { return .ordinary }
            let rest = subjectWords(of: quantity)
            return rest.isEmpty ? .ordinary : .dimension(subject: rest, side: found, quantity: quantity)
        }
        guard let found = DimensionSide(said: saidSide) ?? inName else {
            // A subject beside an ordinary reading ("furnace", "supply air") is not a size.
            guard isLength || quantity.isEmpty || !saidSide.isEmpty else { return .ordinary }
            return .missingSide(subject: given.isEmpty ? quantity : given)
        }
        let thing = given.isEmpty ? subjectWords(of: quantity) : given
        guard !thing.isEmpty else { return .missingSubject(found) }

        let holdsSubject = Set(words(thing)).isSubset(of: named)
        let holdsSide = named.contains { DimensionSide(said: $0) == found }
        let name: String
        switch (holdsSubject, holdsSide) {
        case (true, true): name = quantity
        case (true, false): name = "\(quantity) \(found.rawValue)"   // "alcove top" keeps its "top"
        default: name = "\(thing) \(found.rawValue)"
        }
        return .dimension(subject: thing, side: found, quantity: name)
    }

    /// A size with no unit takes the job's, up to this. Past it the unit is asked for again: "600"
    /// after "4.2 m" is not 600 meters. A starting figure.
    static let longestWithAssumedUnit = 20 * Length.Unit.meters.nanometres

    /// The length in `value`, with the unit beside it or inside it, else `assumed`, and the two as
    /// they are stored.
    static func read(value: String, unit: String?, assuming assumed: Length.Unit?)
        -> Result<(length: Length, value: String, unit: String?), Length.Refusal> {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let unit = SpokenReading.normalisedUnit(unit) {
            let both = SpokenReading(quantity: "", value: value, unit: unit).valueWithUnit
            switch Length.parse(both) {
            case .success(let length): return .success((length, value, unit))
            case .failure(let refusal):
                // "6 ft 4 in" with "ft" beside it.
                guard case .success(let length) = Length.parse(value) else { return .failure(refusal) }
                return .success((length, value, nil))
            }
        }
        switch Length.parse(value) {
        case .success(let length): return .success((length, value, nil))
        case .failure(.noUnit):
            guard let assumed, let length = length(value, assuming: assumed) else { return .failure(.noUnit) }
            return .success((length, value, assumed.symbol))
        case .failure(let refusal): return .failure(refusal)
        }
    }

    static func length(_ bare: String, assuming unit: Length.Unit) -> Length? {
        guard case .success(let length) = Length.parse("\(bare) \(unit.symbol)"),
              length.nanometres <= longestWithAssumedUnit else { return nil }
        return length
    }

    /// The unit a size said without one is in: the last size's on this job (Decision 3). Not feet,
    /// because "30" after "6 ft" is as likely inches, so that is asked.
    var assumedUnit: Length.Unit? {
        guard let unit = current.last?.dimensionLength?.unit, unit != .feet else { return nil }
        return unit
    }

    /// Why a size was not saved, opening as `reading`'s refusals do so no reader takes it as saved.
    static func refusal(_ why: Length.Refusal, name: String, value: String) -> String {
        let name = String(name.prefix(48)), said = String(value.prefix(30))
        let units = "millimeters, centimeters, meters, inches or feet"
        switch why {
        case .noUnit:
            return "Say the unit for the \(name): I have \(said), so is that \(units)? Nothing was saved."
        case .unknownUnit(let unit):
            return "Could not save the \(name): \"\(unit.prefix(20))\" is not a unit of length I know. Give it in \(units)."
        case .unclearComma:
            return "Could not save the \(name): \(said) could be thousands or a decimal. Say it without the comma."
        case .notExact:
            return "Could not save the \(name): give \(said) as a decimal, or a fraction no finer than 1/64."
        case .zero, .negative:
            return "Could not save the \(name): a size has to be more than zero. Measure it again."
        case .tooLong:
            return "Could not save the \(name): \(said) is too long. Is the unit right?"
        case .unreadable:
            return "Could not save the \(name): I can't read \(said) as a size. Give one number and its unit."
        }
    }

    /// Every standing size of one side of one thing, as said back after a second one is recorded.
    func alsoHeld(beside reading: SpokenReading) -> String {
        guard let subject = reading.subject, let side = reading.side else { return "" }
        let same = current.filter { $0.side == side && Self.words($0.subject ?? "") == Self.words(subject) }
        guard same.count > 1 else { return "" }
        let sizes = Self.list(same.suffix(4).compactMap { $0.dimensionLength?.text })
        return " The \(subject) now has \(same.count) sizes for \(side.rawValue): \(sizes)."
    }

    // MARK: - Using them by name

    enum Role { case space, item }

    /// What was found for one name.
    struct Found: Equatable {
        /// The subject as the job has it.
        let subject: String
        let sizes: [DimensionSide: Length]
        /// What the answer has to own up to: which of several sizes was used.
        let notes: [String]
    }

    enum Problem: Error, Equatable {
        case notFound(String)
        /// A question to put to the wearer.
        case ask(String)

        var text: String {
            switch self {
            case .notFound(let text), .ask(let text): return text
            }
        }
    }

    /// Two sizes of one side further apart than this share of the larger are taken for two things
    /// with one name, not one wall out of true. A starting figure.
    static let sameThingSpread = 10   // one tenth

    /// - Parameter given: sides the wearer gave with the question, which need nothing from the job.
    func sizes(of name: String, as role: Role, given: Set<DimensionSide> = []) -> Result<Found, Problem> {
        let wanted = Self.words(name)
        let label = String(Self.cleaned(name).prefix(40))
        var order: [[String]] = []
        var groups: [[String]: [SpokenReading]] = [:]
        for reading in current {
            let key = Self.words(reading.subject ?? "")
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(reading)
        }
        func title(_ key: [String]) -> String { groups[key]?.first?.subject ?? key.joined(separator: " ") }

        // The whole name wins. Otherwise "cupboard" is the "left cupboard" only when there is one.
        let matches = groups[wanted] != nil ? [wanted]
            : order.filter { !wanted.isEmpty && Set(wanted).isSubset(of: $0) }
        guard let key = matches.first, let readings = groups[key] else {
            let have = order.isEmpty ? "No sizes are saved on it yet."
                : "It has sizes for the \(Self.list(order.suffix(5).map(title)))."
            return .failure(.notFound("I don't have sizes for \(label.isEmpty ? "that" : "the \(label)") on this job. \(have)"))
        }
        guard matches.count == 1 else {
            return .failure(.ask("Which \(label) do you mean: the \(Self.list(matches.prefix(5).map(title), joining: "or"))?"))
        }

        let subject = title(key)
        var sizes: [DimensionSide: Length] = [:]
        var notes = key == wanted ? [] : ["That's the \(subject)."]
        for side in DimensionSide.allCases where !given.contains(side) {
            let all = readings.filter { $0.side == side }.compactMap(\.dimensionLength)
            guard let least = all.min(by: { $0.nanometres < $1.nanometres }),
                  let most = all.max(by: { $0.nanometres < $1.nanometres }) else { continue }
            if (most.nanometres - least.nanometres) * Self.sameThingSpread > most.nanometres {
                return .failure(.ask("The \(subject) has more than one \(side.rawValue) on this job: "
                                     + "\(Self.list(all.suffix(4).map(\.text), joining: "and")). Which one is it?"))
            }
            // The tightest place in a space, and the widest of an item.
            let used = role == .space ? least : most
            sizes[side] = used
            if least.nanometres != most.nanometres {
                notes.append("The \(subject) has \(all.count) sizes for \(side.rawValue), and I used the "
                             + "\(role == .space ? "smallest" : "largest"), \(used.text).")
            }
        }
        return .success(Found(subject: subject, sizes: sizes, notes: notes))
    }

    // MARK: - Names

    private static let articles: Set<String> = ["the", "a", "an", "my", "this", "that", "our"]

    static func words(_ name: String) -> [String] {
        Array(ReadingCorrection.words(in: name).drop(while: articles.contains))
    }

    /// One line, no leading article, no longer than a name.
    private static func cleaned(_ text: String?) -> String {
        let parts = (text ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        return String(parts.drop { articles.contains($0.lowercased()) }.joined(separator: " ").prefix(80))
    }

    /// `name` without its words for a side and the "of" they leave: "width of the alcove" is "alcove".
    private static func subjectWords(of name: String) -> String {
        let kept = name.split(separator: " ").map(String.init).filter { word in
            let bare = word.trimmingCharacters(in: .punctuationCharacters)
            return DimensionSide(said: bare) == nil && bare.lowercased() != "of"
        }
        let rest = cleaned(kept.joined(separator: " ")).trimmingCharacters(in: CharacterSet(charactersIn: ",;: "))
        // "It", "size": says which side, and nothing it is the side of.
        let empty: Set<String> = ["it", "size", "overall", "total", "reading", "measurement", "one"]
        return words(rest).allSatisfy(empty.contains) ? "" : rest
    }

    private static func list(_ parts: [String], joining word: String = "and") -> String {
        guard parts.count > 1, let last = parts.last else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " \(word) " + last
    }
}
