import Foundation

/// A length, exact in both systems (Plan PD §1): a whole number of nanometres.
///
/// One inch is exactly 25,400,000 nm and 1/64 inch exactly 396,875 nm, so metric sizes and inch
/// fractions are both held without rounding, and a comparison is a comparison of integers. No
/// `Double` is involved anywhere.
///
/// **It never guesses a unit.** "900" is refused, not taken as millimetres: the wearer is asked.
struct Length: Equatable, Sendable {

    enum Unit: Equatable, Sendable {
        case millimeters, centimeters, meters, inches, feet

        var nanometres: Int {
            switch self {
            case .millimeters: return 1_000_000
            case .centimeters: return 10_000_000
            case .meters: return 1_000_000_000
            case .inches: return 25_400_000
            case .feet: return 304_800_000
            }
        }

        /// As it is written after a number.
        var symbol: String {
            switch self {
            case .millimeters: return "mm"
            case .centimeters: return "cm"
            case .meters: return "m"
            case .inches: return "in"
            case .feet: return "ft"
            }
        }

        var isMetric: Bool { self == .millimeters || self == .centimeters || self == .meters }
    }

    let nanometres: Int
    /// The unit it was said in, which it prints in. "6' 4\"" is `.feet`.
    let unit: Unit

    static let zero = Length(nanometres: 0, unit: .millimeters)

    /// Longer than anything this measures, and far inside `Int`.
    static let longest = 10_000 * Unit.meters.nanometres

    // MARK: - Reading one

    enum Refusal: Error, Equatable {
        case noUnit
        case unknownUnit(String)
        /// "1,200 mm": a thousand and two hundred, or one point two.
        case unclearComma
        /// A third of an inch, or 1/128: it falls between nanometres.
        case notExact
        case zero
        case negative
        case tooLong
        case unreadable
    }

    /// Reads "900 mm", "90 cm", "1.2 m", "1,2 m", `36 1/4"`, "36.25 in", `6' 4 1/2"`.
    static func parse(_ text: String) -> Result<Length, Refusal> {
        var scanner = Scanner(text)
        guard !scanner.isAtEnd else { return .failure(.unreadable) }
        if scanner.takeMinus() { return .failure(.negative) }

        var total = 0
        var first: Unit?
        var previous: Unit?
        while !scanner.isAtEnd {
            let number: Number
            switch scanner.takeNumber() {
            case .success(let taken): number = taken
            case .failure(let refusal): return .failure(refusal)
            }
            guard let word = scanner.takeUnitWord() else { return .failure(.noUnit) }
            guard let unit = Self.unit(named: word) else { return .failure(.unknownUnit(word)) }
            // Only a smaller unit of the same system may follow: "6 ft 4 in", "1 m 20 cm".
            if let previous {
                guard previous.isMetric == unit.isMetric, unit.nanometres < previous.nanometres else {
                    return .failure(.unreadable)
                }
            }
            switch number.times(unit.nanometres) {
            case .success(let nanometres): total += nanometres
            case .failure(let refusal): return .failure(refusal)
            }
            guard total <= longest else { return .failure(.tooLong) }
            first = first ?? unit
            previous = unit
        }
        guard let said = first else { return .failure(.unreadable) }
        guard total > 0 else { return .failure(.zero) }
        return .success(Length(nanometres: total, unit: said))
    }

    private static func unit(named word: String) -> Unit? {
        switch word {
        case "mm", "mms", "millimeter", "millimeters", "millimetre", "millimetres": return .millimeters
        case "cm", "cms", "centimeter", "centimeters", "centimetre", "centimetres": return .centimeters
        case "m", "meter", "meters", "metre", "metres": return .meters
        case "in", "ins", "inch", "inches", "\"": return .inches
        case "ft", "foot", "feet", "'": return .feet
        default: return nil
        }
    }

    /// A number as written: `digits` over `divisor` (36.25 is 3625 / 100), with a fraction beside it.
    private struct Number {
        var digits: Int
        var divisor: Int
        var numerator = 0
        var denominator = 1

        func times(_ unit: Int) -> Result<Int, Refusal> {
            let (whole, wholeOverflow) = digits.multipliedReportingOverflow(by: unit)
            let (part, partOverflow) = numerator.multipliedReportingOverflow(by: unit)
            guard !wholeOverflow, !partOverflow else { return .failure(.tooLong) }
            guard whole % divisor == 0, part % denominator == 0 else { return .failure(.notExact) }
            let (sum, overflow) = (whole / divisor).addingReportingOverflow(part / denominator)
            guard !overflow, sum <= longest else { return .failure(.tooLong) }
            return .success(sum)
        }
    }

    private struct Scanner {
        private let characters: [Character]
        private var index = 0

        private static let fractions: [Character: String] = [
            "½": "1/2", "¼": "1/4", "¾": "3/4", "⅛": "1/8", "⅜": "3/8", "⅝": "5/8", "⅞": "7/8",
        ]

        init(_ text: String) {
            var written = ""
            for character in text.lowercased() {
                switch character {
                case "″", "“", "”": written += "\""
                case "′", "’", "‘": written += "'"
                case "⁄": written += "/"
                case "−", "–", "‑": written += "-"
                default: written += Self.fractions[character].map { " " + $0 } ?? String(character)
                }
            }
            // "36 and 1/4 inches", "6 feet and 4 inches".
            characters = Array(written.replacingOccurrences(of: "''", with: "\"")
                .replacingOccurrences(of: " and ", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var isAtEnd: Bool { index >= characters.count }
        private var current: Character? { isAtEnd ? nil : characters[index] }

        private mutating func skipSpaces() {
            while let current, current.isWhitespace { index += 1 }
        }

        private static func isDigit(_ character: Character) -> Bool { character >= "0" && character <= "9" }

        mutating func takeMinus() -> Bool {
            guard current == "-" else { return false }
            index += 1
            return true
        }

        private mutating func takeDigits() -> String {
            var digits = ""
            while let current, Self.isDigit(current) {
                digits.append(current)
                index += 1
            }
            return digits
        }

        /// "3/8" at this place, or nil and nothing taken. Zero below the line is unreadable.
        private mutating func takeFraction() -> (Int, Int)? {
            let start = index
            let top = takeDigits()
            guard !top.isEmpty, current == "/" else { index = start; return nil }
            index += 1
            guard let numerator = Int(top), let denominator = Int(takeDigits()), denominator > 0 else {
                index = start
                return nil
            }
            return (numerator, denominator)
        }

        mutating func takeNumber() -> Result<Number, Refusal> {
            skipSpaces()
            if let (numerator, denominator) = takeFraction() {
                return .success(Number(digits: 0, divisor: 1, numerator: numerator, denominator: denominator))
            }
            let whole = takeDigits()
            var decimals = ""
            if let mark = current, mark == "." || mark == "," {
                let start = index
                index += 1
                decimals = takeDigits()
                if decimals.isEmpty { index = start }
                // "0,125" can only be a decimal. "1,200" could be either.
                if mark == ",", decimals.count == 3, whole.contains(where: { $0 != "0" }) { return .failure(.unclearComma) }
            }
            guard !(whole.isEmpty && decimals.isEmpty) else { return .failure(.unreadable) }
            // Past nine places there is nothing a nanometre can hold, bar trailing zeros.
            while decimals.count > 1, decimals.last == "0" { decimals.removeLast() }
            guard decimals.count <= 9 else { return .failure(.notExact) }
            guard whole.count <= 9, let digits = Int(whole + decimals) else { return .failure(.tooLong) }
            var number = Number(digits: digits, divisor: decimals.reduce(1) { scale, _ in scale * 10 })
            // "36 1/4", and "36-1/4" as it is often written.
            if decimals.isEmpty {
                let start = index
                skipSpaces()
                if current == "-" { index += 1 }
                skipSpaces()
                if let (numerator, denominator) = takeFraction() {
                    guard numerator < denominator else { return .failure(.unreadable) }
                    number.numerator = numerator
                    number.denominator = denominator
                } else {
                    index = start
                }
            }
            return .success(number)
        }

        /// The unit after a number, with what may follow it: a full stop, "6'-4\"", "6 ft, 4 in".
        mutating func takeUnitWord() -> String? {
            skipSpaces()
            // "a 36-inch gap".
            if current == "-", index + 1 < characters.count, characters[index + 1].isLetter { index += 1 }
            var word = ""
            if let mark = current, mark == "\"" || mark == "'" {
                word = String(mark)
                index += 1
            } else {
                while let current, current.isLetter {
                    word.append(current)
                    index += 1
                }
                if !word.isEmpty, current == "." { index += 1 }
            }
            guard !word.isEmpty else { return nil }
            let start = index
            skipSpaces()
            if let mark = current, mark == "-" || mark == "," {
                index += 1
                skipSpaces()
                // A mark with nothing after it is left to be refused, not swallowed.
                if isAtEnd { index = start }
            }
            return word
        }
    }

    // MARK: - Saying one

    /// "895 mm", "1.2 meters", "36 1/4 inches", "6 feet 4 1/2 inches": in the unit it was said in.
    var text: String { Self.text(nanometres, in: unit) }

    /// The same length in the other system, rounded and said so: "about 35 1/4 inches". Meters turn
    /// into feet and feet into meters, the rest into inches or millimeters.
    var otherSystemText: String {
        if unit.isMetric {
            let sixteenth = Unit.inches.nanometres / 16
            let count = (nanometres + sixteenth / 2) / sixteenth
            if count == 0 { return nanometres == 0 ? "0 inches" : "under 1/16 inch" }
            let rounded = count * sixteenth
            return (rounded == nanometres ? "" : "about ") + Self.text(rounded, in: unit == .meters ? .feet : .inches)
        }
        let step = unit == .feet ? Unit.millimeters.nanometres : Unit.millimeters.nanometres / 10
        let rounded = (nanometres + step / 2) / step * step
        return (rounded == nanometres ? "" : "about ")
            + Self.text(rounded, in: unit == .feet && rounded >= Unit.meters.nanometres ? .meters : .millimeters)
    }

    static func text(_ nanometres: Int, in unit: Unit) -> String {
        switch unit {
        case .millimeters: return decimal(nanometres, over: unit.nanometres) + " mm"
        case .centimeters: return decimal(nanometres, over: unit.nanometres) + " cm"
        case .meters:
            return decimal(nanometres, over: unit.nanometres) + (nanometres == unit.nanometres ? " meter" : " meters")
        case .inches: return inches(nanometres)
        case .feet:
            let feet = nanometres / unit.nanometres
            let rest = nanometres % unit.nanometres
            guard feet > 0 else { return inches(rest) }
            let said = feet == 1 ? "1 foot" : "\(feet) feet"
            return rest == 0 ? said : said + " " + inches(rest)
        }
    }

    /// `value / scale` in full: exact for a metric unit, whose scale is a power of ten.
    private static func decimal(_ value: Int, over scale: Int) -> String {
        let rest = value % scale
        guard rest != 0 else { return "\(value / scale)" }
        let places = String(scale).count - 1
        var digits = String(rest)
        digits = String(repeating: "0", count: places - digits.count) + digits
        while digits.last == "0" { digits.removeLast() }
        return "\(value / scale).\(digits)"
    }

    /// Whole inches and a fraction to 1/64; a decimal inch that isn't one keeps its decimals.
    private static func inches(_ nanometres: Int) -> String {
        let inch = Unit.inches.nanometres
        let whole = nanometres / inch
        let rest = nanometres % inch
        guard rest != 0 else { return whole == 1 ? "1 inch" : "\(whole) inches" }
        let sixtyFourth = inch / 64
        if rest % sixtyFourth == 0 {
            var numerator = rest / sixtyFourth
            var denominator = 64
            while numerator % 2 == 0 { numerator /= 2; denominator /= 2 }
            return whole == 0 ? "\(numerator)/\(denominator) inch" : "\(whole) \(numerator)/\(denominator) inches"
        }
        let hundredThousandth = inch / 100_000
        if rest % hundredThousandth == 0 {
            return decimal(nanometres / hundredThousandth, over: 100_000) + " inches"
        }
        // Between marks, which a difference of mixed sizes can be: the nearest 1/64, said as such.
        let count = (nanometres + sixtyFourth / 2) / sixtyFourth
        return count == 0 ? "under 1/64 inch" : "about " + inches(count * sixtyFourth)
    }
}
