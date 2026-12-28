import Foundation

/// "Will it fit?" and "how big is the floor?", worked out by the app (Plan PD §2). Pure.
///
/// The model says what to compare; the sums and the words of the answer are the app's, so a cloud
/// model, a downloaded one and a live conversation give the same figures.
///
/// - "It fits" is never said with a side missing.
/// - Height stays height. The item may be turned a quarter turn on the floor, never tipped.
/// - The app adds no clearance of its own. A gap to leave is the wearer's, and the answer repeats it.
enum SizeCheck {

    enum Side: String, CaseIterable, Sendable {
        case width, depth, height
    }

    typealias Sizes = [Side: Length]

    enum Verdict: Equatable, Sendable {
        case fits
        /// A known side is too big, whatever else is missing.
        case doesNotFit
        /// There is room, but less of it than a tape can be trusted to.
        case tooClose
        /// No known side is too big, and at least one isn't known.
        case notEnough
    }

    struct Answer: Equatable, Sendable {
        let verdict: Verdict
        /// Room left on each side known for both, after the gap. Negative is a shortfall, in nanometres.
        let spare: [Side: Int]
        let missing: [Side]
        let text: String
    }

    /// Spare under this is too close to call: 3 mm, or 1/8 inch when a size was given in inches.
    /// Starting figures, not measured ones; the plan's device pass tests them.
    static let metricDoubt = 3 * Length.Unit.millimeters.nanometres
    static let inchDoubt = Length.Unit.inches.nanometres / 8

    /// Spare under this fits, with a reminder of what a tape in an opening doesn't show.
    static let tight = 10 * Length.Unit.millimeters.nanometres

    static let tightReminder = "That's tight, so check for skirting, walls out of true, and the way in."

    // MARK: - Fit

    /// - Parameters:
    ///   - gap: how much of each measurement is to be left empty, or nil for none.
    ///   - bothSystems: say every figure in the other system too. A check that mixes the two always does.
    static func fit(space: Sizes, item: Sizes, gap: Length? = nil, bothSystems: Bool = false) -> Answer {
        let all = Array(space.values) + Array(item.values) + (gap.map { [$0] } ?? [])
        let mixed = Set(all.map(\.unit.isMetric)).count > 1
        let style = Style(both: bothSystems || mixed)

        let asGiven = compare(space: space, item: item, gap: gap)
        var words = summary(asGiven, space: space, item: item, gap: gap, style: style)
        if asGiven.verdict == .doesNotFit, let width = item[.width], let depth = item[.depth],
           space[.width] != nil, space[.depth] != nil {
            var turned = item
            turned[.width] = depth
            turned[.depth] = width
            let second = compare(space: space, item: turned, gap: gap)
            if second.verdict != .doesNotFit {
                words += " Turned a quarter turn, so its width and depth swap: "
                    + summary(second, space: space, item: turned, gap: nil, style: style)
            }
        }
        return Answer(verdict: asGiven.verdict, spare: asGiven.spare, missing: asGiven.missing, text: words)
    }

    private struct Comparison {
        let verdict: Verdict
        let spare: [Side: Int]
        let close: [Side]
        let missing: [Side]
    }

    private static func compare(space: Sizes, item: Sizes, gap: Length?) -> Comparison {
        var spare: [Side: Int] = [:]
        var close: [Side] = []
        for side in Side.allCases {
            guard let room = space[side], let size = item[side] else { continue }
            let left = room.nanometres - size.nanometres - (gap?.nanometres ?? 0)
            spare[side] = left
            let doubt = room.unit.isMetric && size.unit.isMetric ? metricDoubt : inchDoubt
            if left >= 0, left < doubt { close.append(side) }
        }
        let missing = Side.allCases.filter { spare[$0] == nil }
        let verdict: Verdict
        if spare.values.contains(where: { $0 < 0 }) {
            verdict = .doesNotFit
        } else if !missing.isEmpty {
            verdict = .notEnough
        } else {
            verdict = close.isEmpty ? .fits : .tooClose
        }
        return Comparison(verdict: verdict, spare: spare, close: close, missing: missing)
    }

    // MARK: - Words

    private struct Style {
        let both: Bool

        func text(_ nanometres: Int, in unit: Length.Unit) -> String {
            let length = Length(nanometres: nanometres, unit: unit)
            return both ? "\(length.text) (\(length.otherSystemText))" : length.text
        }
    }

    private static func summary(_ found: Comparison, space: Sizes, item: Sizes, gap: Length?, style: Style) -> String {
        let leaving = gap.map { " with \(style.text($0.nanometres, in: $0.unit)) left empty on each measurement" } ?? ""
        var sentences: [String]
        switch found.verdict {
        case .fits: sentences = ["It fits\(leaving)."]
        case .doesNotFit: sentences = ["It doesn't fit\(leaving)."]
        case .tooClose: sentences = ["Too close to call\(leaving)."]
        case .notEnough: sentences = ["I can't say yet if it fits\(leaving)."]
        }

        let known = Side.allCases.compactMap { side in found.spare[side].map { (side: side, spare: $0) } }
        let over = known.filter { $0.spare < 0 }.map { entry in
            "the \(entry.side.rawValue) is \(style.text(-entry.spare, in: unit(for: entry.side, space, item, -entry.spare))) too big"
        }
        if !over.isEmpty { sentences.append(capitalised(list(over)) + ".") }
        let room = known.filter { $0.spare >= 0 }.enumerated().map { index, entry -> String in
            let amount = entry.spare == 0 ? "nothing"
                : style.text(entry.spare, in: unit(for: entry.side, space, item, entry.spare))
            return amount + (index == 0 ? " to spare" : "") + " in \(entry.side.rawValue)"
        }
        if !room.isEmpty { sentences.append(capitalised(list(room)) + ".") }

        sentences += missingSentences(found.missing, space: space, item: item)
        if found.verdict == .tooClose {
            sentences.append("Measure the \(list(found.close.map(\.rawValue))) again.")
        }
        let smallest = known.map(\.spare).min() ?? 0
        if found.verdict == .tooClose || (found.verdict == .fits && smallest < tight) {
            sentences.append(tightReminder)
        }
        return sentences.joined(separator: " ")
    }

    /// "I don't have a height for either." Sides missing from the same place share a sentence.
    private static func missingSentences(_ missing: [Side], space: Sizes, item: Sizes) -> [String] {
        func sentence(_ sides: [Side], _ place: String) -> String? {
            sides.isEmpty ? nil : "I don't have a \(list(sides.map(\.rawValue), joining: "or")) for \(place)."
        }
        return [
            sentence(missing.filter { space[$0] == nil && item[$0] == nil }, "either"),
            sentence(missing.filter { space[$0] == nil && item[$0] != nil }, "the space"),
            sentence(missing.filter { space[$0] != nil && item[$0] == nil }, "the item"),
        ].compactMap { $0 }
    }

    /// The unit a side's difference is said in: the space's own system, and the finer of the two
    /// units when both sizes share it. Under a meter, meters are said in millimeters.
    private static func unit(for side: Side, _ space: Sizes, _ item: Sizes, _ difference: Int) -> Length.Unit {
        guard let room = space[side]?.unit else { return .millimeters }
        guard let size = item[side]?.unit, size.isMetric == room.isMetric else { return finer(room, difference) }
        return finer(size.nanometres < room.nanometres ? size : room, difference)
    }

    private static func finer(_ unit: Length.Unit, _ difference: Int) -> Length.Unit {
        unit == .meters && difference < unit.nanometres ? .millimeters : unit
    }

    private static func list(_ parts: [String], joining word: String = "and") -> String {
        guard parts.count > 1, let last = parts.last else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " \(word) " + last
    }

    private static func capitalised(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    // MARK: - Area

    /// "The floor is 12 square meters, and 14 meters round the edge."
    static func area(length: Length, width: Length, bothSystems: Bool = false) -> String {
        let metric = length.unit.isMetric
        let both = bothSystems || metric != width.unit.isMetric
        let round = 2 * (length.nanometres + width.nanometres)
        let edge = Length(nanometres: round, unit: metric ? .meters : .feet)
        var area = areaText(length, width, metric: metric)
        var way = edge.text
        if both {
            area += " (\(areaText(length, width, metric: !metric)))"
            way += " (\(edge.otherSystemText))"
        }
        return "The area is \(area), and it's \(way) round the edge."
    }

    /// Square meters or square feet to two places, or square centimeters or inches for something
    /// small. In `Decimal`, because a square of nanometres outgrows `Int`.
    private static func areaText(_ length: Length, _ width: Length, metric: Bool) -> String {
        let square = Decimal(length.nanometres) * Decimal(width.nanometres)
        let large = Decimal((metric ? Length.Unit.meters : .feet).nanometres)
        let small = Decimal((metric ? Length.Unit.centimeters : .inches).nanometres)
        let inLarge = square / (large * large)
        let isSmall = inLarge < (metric ? Decimal(sign: .plus, exponent: -1, significand: 1) : 1)
        var exact = isSmall ? square / (small * small) : inLarge
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 2, .plain)
        let name = metric ? (isSmall ? "centimeter" : "meter") : (isSmall ? "inch" : "foot")
        let names = metric ? name + "s" : (isSmall ? "inches" : "feet")
        // Division can leave a last digit off in the 38th place, which is not a rounding.
        let isRounded = abs(exact - rounded) > Decimal(sign: .plus, exponent: -12, significand: 1)
        return (isRounded ? "about " : "") + "\(rounded) square " + (rounded == 1 ? name : names)
    }
}
