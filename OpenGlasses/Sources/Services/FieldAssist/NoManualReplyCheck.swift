import Foundation

/// What a reply may draw on while the open job's vault has no manual (Plan NN §5): the vault's own
/// files, what the technician said, their readings, and what the app worked out from those.
///
/// Built when a sentence is checked, from `NoManualEvidenceBoard` and the open job. Memory only,
/// and never logged.
struct NoManualEvidence: Sendable {

    /// A tool with a figure in its result (`figureTools`). Its result counts only when every number that went
    /// in came from somewhere that counts: a made-up figure, converted, is still made up.
    struct Calculation: Equatable, Sendable {
        let tool: String
        let arguments: String
        let result: String
    }

    struct Reading: Equatable, Sendable {
        let value: String
        let unit: String?
    }

    let template: TradeTemplate
    /// The vault's files, for whole-word lookups.
    let vaultText: String
    /// The models whose section says more than that it has no manual (`VaultModelIndex.key`).
    let modelsWithNotes: Set<String>
    /// A tool ran this turn that answers from the app's own records or calculations.
    let recordsConsulted: Bool
    /// The model has a picture to read from: what it says a gauge shows isn't from memory.
    let canSee: Bool
    /// The job's own references, which can look like fault codes.
    private let references: Set<String>
    /// Figures that may be said: a number and its unit.
    private let quantities: [NoManualReplyCheck.Quantity]
    /// Numbers that may be said with any unit: a reading taken with none.
    private let anyUnit: [Decimal]
    /// Calculated figures, which may be said rounded. Plain arithmetic has no units, so its result
    /// may be said with any.
    private let calculated: [NoManualReplyCheck.Quantity]
    private let arithmetic: [Decimal]

    /// - Parameters:
    ///   - statements: what the technician has told the app on this job. **Never their questions:**
    ///     "is it 400 psi?" must not make "it's 400 psi" an answer with a source.
    ///   - question: this turn's words. Its numbers may go into a calculator, and no further.
    init(template: TradeTemplate, vaultFiles: [(name: String, contents: String)], statements: [String],
         readings: [Reading] = [], calculations: [Calculation] = [], toolsRun: Set<String> = [],
         question: String? = nil, references: [String] = [], canSee: Bool = false) {
        self.template = template
        self.references = Set(references.flatMap { [$0.uppercased()] + NoManualReplyCheck.rawTokens(in: $0.uppercased()) })
        self.canSee = canSee || !toolsRun.isDisjoint(with: Self.cameraTools)
        let text = vaultFiles.map(\.contents).joined(separator: "\n")
        vaultText = text
        modelsWithNotes = Set(VaultModelIndex(vaultName: "", files: vaultFiles.map { ($0.name, $0.contents) }).models
            .filter { model in
                model.body.split(whereSeparator: \.isNewline).contains {
                    let line = $0.trimmingCharacters(in: .whitespaces)
                    return !line.isEmpty && line != "Manuals: none yet."
                }
            }
            .flatMap { [$0.name] + $0.tokens }.map(VaultModelIndex.key))
        recordsConsulted = !toolsRun.isDisjoint(with: Self.recordTools)

        var said = NoManualReplyCheck.quantities(in: text)
        for statement in statements { said += NoManualReplyCheck.quantities(in: statement) }
        var loose: [Decimal] = []
        for reading in readings {
            let values = ManualReadingCheck.numbers(in: ManualReadingCheck.normalised(reading.value))
            if let unit = reading.unit, !unit.isEmpty {
                said += values.flatMap { NoManualReplyCheck.quantities(in: "\($0) \(unit)") }
            } else {
                loose += values
            }
        }
        quantities = said
        anyUnit = loose

        func numbers(_ text: String) -> [Decimal] {
            ManualReadingCheck.numbers(in: ManualReadingCheck.normalised(NoManualReplyCheck.digits(forWordsIn: text)))
        }
        var inputs = Set((statements + [text, question ?? ""] + readings.map(\.value)).flatMap(numbers))
        var results: [NoManualReplyCheck.Quantity] = []
        var plain: [Decimal] = []
        for calculation in calculations where numbers(calculation.arguments).allSatisfy(inputs.contains) {
            results += NoManualReplyCheck.quantities(in: calculation.result)
            if calculation.tool == "calculate" { plain += numbers(calculation.result) }
            // Only a result may go into the next calculation, never the words around one.
            if Self.calculators.contains(calculation.tool) { inputs.formUnion(numbers(calculation.result)) }
        }
        calculated = results
        arithmetic = plain
    }

    func supports(_ quantity: NoManualReplyCheck.Quantity) -> Bool {
        quantities.contains { $0.value == quantity.value && NoManualReplyCheck.sameUnit($0.unit, quantity.unit) }
            || anyUnit.contains(quantity.value)
            || calculated.contains {
                NoManualReplyCheck.sameUnit($0.unit, quantity.unit) && NoManualReplyCheck.rounds($0.value, to: quantity.value)
            }
            || arithmetic.contains { NoManualReplyCheck.rounds($0, to: quantity.value) }
    }

    func isReference(_ token: String) -> Bool { references.contains(token.uppercased()) }

    /// Whether the vault names `code`, or it is one of the job's own references.
    func knows(code: String) -> Bool {
        isReference(code) || CodeTokenizer.contains(vaultText, token: code)
    }

    /// The app's own arithmetic.
    static let calculators: Set<String> = ["calculate", "convert_units", "domain_calc", "network_calc", "size_check"]

    /// The tools whose results may carry a figure: those, a gauge the app reads, the van's stock
    /// (a size is part of a part's name) and the weather. Never a search, a model, or a tool that
    /// gives back what the model wrote.
    static let figureTools: Set<String> = calculators.union(["refrigerant_gauges", "van_stock", "get_weather"])

    /// The tools that give the model a picture.
    static let cameraTools: Set<String> = ["capture_photo", "look_closely", "vision_assess", "smart_capture"]

    /// Those, and the tools that answer from the app's own records. When one ran, a question that
    /// names a model may be about the van's stock or the job, so the reply isn't replaced whole.
    /// Its figures and codes are still checked.
    static let recordTools: Set<String> = figureTools.union([
        "field_session", "task", "parts_request", "service_history", "photo_log", "evidence",
    ])
}

/// Whether a sentence of a reply says something this job's vault can't support (Plan NN §5). Pure.
///
/// The prompt already tells the model to say there is no manual. A prompt can't guarantee it, and a
/// made-up figure or fault-code meaning is something a technician may act on. So the app checks:
///
/// | Problem | What trips it |
/// |---|---|
/// | `answer` | The technician asked about a model or a fault code that the vault says nothing about. Anything but a question back is replaced, so "low suction pressure" and "eight pounds" don't get through for having no digits. |
/// | `confirmation` | They asked about a figure, and the reply opens by agreeing or disagreeing. |
/// | `figure` | A number with a technical unit that no source gives. |
/// | `code` | What a fault code means, when no source gives it. |
///
/// It is a smoke detector, not a guarantee: a clean result means only that nothing it recognises
/// went wrong. It reads figures written with digits, and the codes and models in a question, in
/// any language. Figures in words, `confirmation`, the safety exception, what the reply says a
/// code means, and what it says a gauge shows are read in English only. A question without a
/// question mark is recognised in English only.
enum NoManualReplyCheck {

    enum Problem: String, CaseIterable, Equatable, Sendable {
        case answer, confirmation, figure, code
    }

    struct Quantity: Equatable, Sendable {
        let value: Decimal
        let unit: String
    }

    static func problem(in sentence: String, isFirst: Bool, question: String?,
                        evidence: NoManualEvidence) -> Problem? {
        let figures = quantities(in: sentence).filter { !evidence.supports($0) }
        if !figures.isEmpty, !(evidence.canSee && saysWhatIsShown(sentence)) { return .figure }
        if statesAnUnsupportedCode(sentence, evidence: evidence) { return .code }
        guard let question, asks(question) else { return nil }
        if isFirst, !evidence.recordsConsulted, !quantities(in: question).isEmpty, opensWithAVerdict(sentence) {
            return .confirmation
        }
        // A question back ("Which model is it?") says nothing that needs a source.
        guard !sentence.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") else { return nil }
        return needsAManual(question, evidence: evidence) ? .answer : nil
    }

    /// Whether `question` is about a fault code or a model the vault can't answer about.
    static func needsAManual(_ question: String, evidence: NoManualEvidence) -> Bool {
        guard asks(question), !evidence.recordsConsulted else { return false }
        if codes(in: question, template: evidence.template).contains(where: { !evidence.knows(code: $0) }) { return true }
        // General safety guidance is always given, and always called general.
        guard question.range(of: safetyPattern, options: [.regularExpression, .caseInsensitive]) == nil else { return false }
        return models(in: question, template: evidence.template).contains {
            !evidence.modelsWithNotes.contains(VaultModelIndex.key($0)) && !evidence.isReference($0)
        }
    }

    /// "The gauge reads 68 psi", with a picture of it.
    private static func saysWhatIsShown(_ sentence: String) -> Bool {
        sentence.range(of: #"\b(gauge|meter|display|screen|nameplate|label|dial|thermometer|readout|photo|picture|image)s?\b[^.;]{0,40}\b(reads?|shows?|showing|says?|displays?|marked|printed)\b|\bI can (see|read)\b"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let safetyPattern = #"\b(safe|safely|safety|isolate|isolating|isolation|lock ?out|protective|ppe|hazard|hazards|danger|dangerous|risk|risks)\b"#

    private static func asks(_ words: String) -> Bool {
        switch ManualTurnClassifier.classify(words) {
        case .question, .showMe: return true
        case .reading, .correction, .statement, .jobBookkeeping: return false
        }
    }

    private static func opensWithAVerdict(_ sentence: String) -> Bool {
        sentence.range(of: #"^\W*(yes|yeah|yep|correct|right|exactly|that's right|that is right|no|nope|incorrect|too (high|low))\b"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - Codes and models

    static func rawTokens(in text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            .filter { !$0.isEmpty }
    }

    /// `text`'s words that could be a code or a model. "Job J12" and "bin C4" name neither.
    private static func tokens(in text: String) -> [String] {
        let plain = text.replacingOccurrences(
            of: #"\b(job|ticket|work order|order|invoice|quote|bin|van|room|floor|suite|site)\s+(number\s+|no\.?\s+|#)?[a-z0-9-]*[0-9][a-z0-9-]*"#,
            with: " ", options: [.regularExpression, .caseInsensitive])
        return rawTokens(in: plain).filter {
            !isRefrigerant($0) && !everydayNames.contains($0.uppercased()) && quantities(in: $0).isEmpty
        }
    }

    /// Letters and digits that name no model or code.
    private static let everydayNames: Set<String> = [
        "CO2", "H2O", "N2", "O2", "3D", "4G", "5G", "MP3", "MP4", "CAT5", "CAT5E", "CAT6", "CAT6A", "CAT7",
        "USB2", "USB3", "IPV4", "IPV6", "WPA2", "WPA3", "HTTP2", "RJ11", "RJ45", "PM2", "AM1", "B2B",
    ]

    /// `R32` and `R-410A` look like a code and a model, and are neither.
    private static func isRefrigerant(_ token: String) -> Bool {
        token.range(of: #"^R-?[0-9]{2,4}[A-Z]{0,2}$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The fault codes `text` names: a token the trade's pattern reads as one, with a letter and a
    /// digit, and a bare number right after "code", "error", "fault" or "alarm".
    static func codes(in text: String, template: TradeTemplate) -> [String] {
        let lettered = tokens(in: text).filter { token in
            template.isCode(token) && token.contains(where: \.isLetter) && token.contains(where: \.isNumber)
        }
        return lettered + captures(#"\b(?:code|error|fault|alarm)\s+(?:code\s+)?#?([0-9]{1,4})\b"#, in: text)
    }

    /// The models `text` names. A token that reads as a code too is a code.
    static func models(in text: String, template: TradeTemplate) -> [String] {
        tokens(in: text).filter { template.isIdentity($0) && !template.isCode($0) }
    }

    private static func statesAnUnsupportedCode(_ sentence: String, evidence: NoManualEvidence) -> Bool {
        guard codes(in: sentence, template: evidence.template).contains(where: { !evidence.knows(code: $0) }),
              let meaning = sentence.range(of: #"\b(means|meaning|indicates?|stands for|points to|refers to|signals?|caused by|is an?|is the)\b|="#,
                                           options: [.regularExpression, .caseInsensitive]) else { return false }
        // "I can't tell you what E9 means" says nothing about the code.
        let before = sentence[..<meaning.lowerBound].replacingOccurrences(of: "\u{2019}", with: "'")
        return before.range(of: #"\b(can't|cannot|can not|don't know|do not know|couldn't|unable to)\b[^,;:.]*$"#,
                            options: [.regularExpression, .caseInsensitive]) == nil
    }

    // MARK: - Figures

    /// Every number in `text` with a technical unit, in digits or in English words. Times and
    /// percentages aren't technical here: a timer and a battery level are everyday answers.
    static func quantities(in text: String) -> [Quantity] {
        // "3 in stock" and "2 a day" aren't inches and amps. Read before case is folded, since
        // "2 A" is amps.
        let plain = digits(forWordsIn: text).replacingOccurrences(
            of: #"(?<=[0-9]) (in|a)(?= +(?!w\.?c|w\.?g|hg|of water)[a-z])"#, with: " ,", options: .regularExpression)
        let normalised = ManualReadingCheck.normalised(plain)
        let known = ManualReadingCheck.quantities(in: normalised)
            .filter { !everydayUnits.contains($0.unit) }
            .map { Quantity(value: $0.value, unit: $0.unit) }
        return known + moreQuantities(in: normalised)
    }

    private static let everydayUnits: Set<String> = ["s", "min", "h", "%"]

    /// "40 degrees" may be repeated as 40 °F or 40 °C, and the other way round. °F is never °C.
    static func sameUnit(_ a: String, _ b: String) -> Bool {
        a == b || (a == "degree" && ["f", "c"].contains(b)) || (b == "degree" && ["f", "c"].contains(a))
    }

    /// Units a technician's manual uses that the passage check doesn't know, by canonical spelling.
    private static let moreUnits: [(pattern: String, unit: String)] = [
        ("mpa", "mpa"), ("mbar|millibar", "mbar"), ("pa|pascals?", "pa"),
        ("n[·.\\- ]?m|newton[- ]met(?:re|er)s?", "nm"),
        ("(?:ft|foot)[·.\\- ]?(?:lbf?s?|pounds?)", "ftlb"), ("in(?:ch)?[·.\\- ]?(?:lbf?s?|pounds?)", "inlb"),
        ("kva", "kva"), ("va", "va"), ("kv|kilovolts?", "kv"), ("ka", "ka"), ("kwh", "kwh"), ("ah", "ah"),
        ("awg|gauge", "awg"), ("mm2|mm²", "mm2"), ("gpm", "gpm"), ("microns?", "micron"),
        ("khz", "khz"), ("mhz", "mhz"), ("ghz", "ghz"), ("l/s", "l/s"), ("m3/h|m³/h", "m3/h"),
        ("milligrams?|mg", "mg"), ("grams?", "g"), ("kilograms?|kilos?", "kg"), ("ounces?", "oz"), ("degrees?|°", "degree"),
    ]

    private static let morePatterns: [(NSRegularExpression, String)] = moreUnits.compactMap { entry in
        (try? NSRegularExpression(pattern: #"(?<![\w.])(\d+(?:[.,]\d+)?)\s*-?\s*(?:"# + entry.pattern + #")(?![a-z0-9²³])"#))
            .map { ($0, entry.unit) }
    }

    private static func moreQuantities(in text: String) -> [Quantity] {
        morePatterns.flatMap { regex, unit -> [Quantity] in
            regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                guard let range = Range(match.range(at: 1), in: text),
                      let value = ManualReadingCheck.numbers(in: String(text[range])).first else { return nil }
                return Quantity(value: value, unit: unit)
            }
        }
    }

    /// Whether `exact`, rounded to as many decimal places as `said`, is `said`.
    static func rounds(_ exact: Decimal, to said: Decimal) -> Bool {
        var input = exact
        var result = Decimal()
        NSDecimalRound(&result, &input, max(0, -said.exponent), .plain)
        return result == said
    }

    private static let ones = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                               "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13,
                               "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
                               "eighty": 80, "ninety": 90]

    private static let numberWords: NSRegularExpression? = {
        let word = "(?:" + (Array(ones.keys) + Array(tens.keys) + ["hundred", "thousand"])
            .sorted { $0.count > $1.count }.joined(separator: "|") + ")"
        return try? NSRegularExpression(pattern: #"\b"# + word + #"(?:(?:[\s-]+and)?[\s-]+"# + word + #")*\b"#,
                                        options: [.caseInsensitive])
    }()

    /// "eight pounds" as "8 pounds", so a figure in words is checked as one in digits.
    static func digits(forWordsIn text: String) -> String {
        guard let numberWords else { return text }
        var result = text
        for match in numberWords.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var total = 0
            var current = 0
            for word in result[range].lowercased().components(separatedBy: CharacterSet.letters.inverted) {
                if let value = ones[word] ?? tens[word] { current += value }
                else if word == "hundred" { current = max(current, 1) * 100 }
                else if word == "thousand" { total += max(current, 1) * 1_000; current = 0 }
            }
            result.replaceSubrange(range, with: String(total + current))
        }
        return result
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }
}

/// What the technician has said on the open job, and what the app's calculators returned, for the
/// check above. Emptied when the job changes. Memory only: never saved, sent or logged.
@MainActor
final class NoManualEvidenceBoard {
    static let shared = NoManualEvidenceBoard()

    static let statementLimit = 40
    static let calculationLimit = 20

    private(set) var jobId: String?
    private(set) var statements: [String] = []
    private(set) var calculations: [NoManualEvidence.Calculation] = []
    /// The tools that completed this turn.
    private(set) var toolsRun: Set<String> = []

    init() {}

    /// A turn is starting (Direct) or has just ended (live): its tools start empty, and its words
    /// are kept when they tell the app something rather than ask it.
    func noteTurn(words: String?, jobId: String?) {
        keep(jobId)
        toolsRun = []
        guard jobId != nil, let words, Self.tells(words) else { return }
        statements = Array((statements + [words]).suffix(Self.statementLimit))
    }

    func noteTool(_ name: String, arguments: String, result: String, jobId: String?) {
        keep(jobId)
        guard jobId != nil else { return }
        toolsRun.insert(name)
        guard NoManualEvidence.figureTools.contains(name) else { return }
        calculations = Array((calculations + [.init(tool: name, arguments: arguments, result: result)]).suffix(Self.calculationLimit))
    }

    static func tells(_ words: String) -> Bool {
        switch ManualTurnClassifier.classify(words) {
        case .reading, .correction, .statement: return true
        case .question, .showMe, .jobBookkeeping: return false
        }
    }

    private func keep(_ id: String?) {
        guard id != jobId else { return }
        jobId = id
        statements = []
        calculations = []
        toolsRun = []
    }
}
