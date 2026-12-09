import Foundation

/// Whether a Field Assist turn that describes a symptom has anything to search the manuals by
/// (Plan NY P6).
///
/// A technician says what the machine is doing; a service manual says how to test a part. Plan KG
/// measured the gap: on a refrigerator vault the right page reached the top four on 3 of 12 symptom
/// questions, and the manuals' words were the limit, not the search. A turn like "it isn't cooling
/// at all" names nothing the manuals are organised by, so the search returns whatever page happens
/// to share "cooling". This reads the turn first: a symptom with no part, no fault code and no
/// model or reading in it gets one clarifying question, or the vault's matching procedure, instead
/// of a search.
///
/// **Narrow on purpose.** Any word it does not know as symptom talk, filler or the appliance itself
/// is taken for a part, and any code-like token or number for a model, a fault code or a reading,
/// so a turn naming anything is searched as before. A wrong question costs a turn; a wrong search
/// costs only what it costs today.
///
/// The job's unit never makes it ask: a known unit fills the model, and the question asks for the
/// model only when the job has no unit and the turn names none. English only, like the turn kinds
/// (`ManualTurnClassifier`). Pure and deterministic, no model.
enum SymptomClarifier {

    /// What the turn is missing, for the one question.
    struct Question: Equatable {
        /// No unit on the job and no model in the turn: ask for the nameplate as well.
        let asksForModel: Bool
        /// The turn says a code or an error is showing without saying which.
        let asksForCode: Bool
    }

    /// A vault procedure, as much of it as matching needs.
    struct ProcedureEntry: Equatable {
        let id: String
        let title: String
    }

    enum Decision: Equatable {
        /// Search as before: no symptom, or the turn names something to search by.
        case search
        /// Ask one short question before searching.
        case ask(Question)
        /// The symptom matches exactly one of the vault's procedures by its title: offer it.
        case procedure(id: String, title: String)

        var isClarifying: Bool { self != .search }
    }

    /// What was read from the turn, for tests and the eval.
    struct Reading: Equatable {
        /// The symptom words found ("cooling", "warm", "leaking"), in order.
        var symptoms: [String] = []
        /// Words that name something to search by: anything not known as symptom talk, filler or
        /// the appliance, and every code-like token or number.
        var anchors: [String] = []
        var mentionsCode = false
        var asksForPage = false
    }

    /// The decision for a turn. `unitKnown`: the job has a unit set (`activeEquipment`).
    static func decide(turn: String, unitKnown: Bool, procedures: [ProcedureEntry] = []) -> Decision {
        let reading = read(turn)
        guard !reading.symptoms.isEmpty, reading.anchors.isEmpty, !reading.asksForPage else { return .search }
        if let match = matchingProcedure(for: reading.symptoms, in: procedures) {
            return .procedure(id: match.id, title: match.title)
        }
        return .ask(Question(asksForModel: !unitKnown, asksForCode: reading.mentionsCode))
    }

    /// One clarifying question, not a loop (Plan NY P6): the turn after one that asked is searched
    /// whatever it says, so an answer that still names no part ("it's just warm") goes to the
    /// manuals. A rebuild of the turn that asked (a tool round) asks again, the same turn.
    /// `askedOn` is the turn key the last question was asked on, nil when the last turn searched.
    /// Returns whether to ask, and the key to hold for the next turn.
    static func asks(_ decision: Decision, askedOn: String?, thisTurn: String) -> (ask: Bool, hold: String?) {
        guard decision.isClarifying else { return (false, nil) }
        if askedOn == thisTurn { return (true, thisTurn) }
        if askedOn != nil { return (false, nil) }
        return (true, thisTurn)
    }

    // MARK: - Reading

    static func read(_ turn: String) -> Reading {
        var reading = Reading()
        let lowered = turn.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        var words = CodeTokenizer.words(in: lowered)
        guard !words.isEmpty else { return reading }
        // Two-word names first, so "ice cream" is food and "heat pump" is the appliance.
        words = joiningPairs(words)
        let codes = Set(CodeTokenizer.codeTokens(from: turn).map { $0.lowercased() })
        let negated = words.contains(where: negations.contains)
        for (index, word) in words.enumerated() {
            if codes.contains(word) || CodeTokenizer.isNumber(word) || word.contains(where: \.isNumber) {
                reading.anchors.append(word)
                continue
            }
            if pageWords.contains(word) { reading.asksForPage = true }
            if codeWords.contains(word) { reading.mentionsCode = true }
            if states.contains(word) {
                reading.symptoms.append(word)
            } else if negated, functions.contains(word) {
                reading.symptoms.append(word)
            } else if word == "too", index + 1 < words.count, tooStates.contains(words[index + 1]) {
                reading.symptoms.append(words[index + 1])
            }
            if !known(word) { reading.anchors.append(word) }
        }
        return reading
    }

    private static func known(_ word: String) -> Bool {
        states.contains(word) || functions.contains(word) || negations.contains(word) || appliance.contains(word)
            || filler.contains(word) || codeWords.contains(word) || tooStates.contains(word) || pageWords.contains(word)
    }

    private static func joiningPairs(_ words: [String]) -> [String] {
        var out: [String] = []
        var index = 0
        while index < words.count {
            if index + 1 < words.count, let joined = pairs[words[index] + " " + words[index + 1]] {
                out.append(joined)
                index += 2
            } else {
                out.append(words[index])
                index += 1
            }
        }
        return out
    }

    // MARK: - Procedures

    /// The one procedure whose title carries the symptom's stem ("leaking" → a "Leak Check"), or
    /// nil when none does or more than one does: a guess between two is a question, not an offer.
    static func matchingProcedure(for symptoms: [String], in procedures: [ProcedureEntry]) -> ProcedureEntry? {
        let wanted = Set(symptoms.compactMap { stems[$0] })
        guard !wanted.isEmpty else { return nil }
        let matches = procedures.filter { procedure in
            let titleWords = CodeTokenizer.words(in: procedure.title.lowercased())
            return titleWords.contains { word in wanted.contains { word.hasPrefix($0) } }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// A symptom word's stem, as a procedure's title would print it. Only the words a title is
    /// likely to name; a general one ("working", "warm") matches no procedure.
    private static let stems: [String: String] = [
        "leak": "leak", "leaking": "leak", "leaks": "leak", "leaky": "leak", "dripping": "leak", "puddle": "leak",
        "frost": "frost", "frosting": "frost", "frosted": "frost", "frosty": "frost", "icing": "frost", "iced": "frost",
        "noise": "nois", "noisy": "nois", "loud": "nois", "rattling": "nois", "buzzing": "nois", "humming": "nois",
        "grinding": "nois", "squealing": "nois", "squeaking": "nois", "knocking": "nois", "banging": "nois",
        "smell": "odo", "smells": "odo", "smelly": "odo", "odor": "odo", "odour": "odo", "stinks": "odo",
        "tripping": "trip", "trips": "trip", "tripped": "trip",
        "cycling": "cycl", "overheating": "overheat",
        "sweating": "condensat", "condensation": "condensat",
    ]

    // MARK: - Vocabulary

    /// Words that are a symptom by themselves.
    private static let states: Set<String> = [
        "warm", "warmer", "warming", "hot", "overheating", "frost", "frosting", "frosted", "frosty", "icing", "iced",
        "freezing", "frozen", "leak", "leaking", "leaks", "leaky", "dripping", "drips", "puddle", "puddles", "floor",
        "flooding", "flooded", "noise", "noises", "noisy", "loud", "buzzing", "humming", "rattling", "rattles",
        "clicking", "squealing", "squeaking", "grinding", "knocking", "banging", "vibrating", "vibrates", "smell",
        "smells", "smelly", "stinks", "odor", "odour", "tripping", "trips", "tripped", "cycling", "sweating",
        "condensation", "dead", "intermittent", "intermittently", "soft", "melting", "melted", "spoiling", "spoiled",
        "stopped", "quit", "broken", "failing", "failed",
    ]

    /// What a machine does, a symptom only when the turn negates it ("isn't cooling", "won't start").
    private static let functions: Set<String> = [
        "cool", "cooling", "cools", "cold", "colder", "chill", "chilling", "heat", "heating", "heats", "work",
        "working", "works", "start", "starting", "starts", "run", "running", "runs", "come", "comes", "coming", "out",
        "turn", "turning", "on", "off", "power", "powered", "dispense", "dispensing", "drain", "draining", "freeze",
        "make", "making", "makes", "blow", "blowing", "spin", "spinning", "push", "press", "pushing", "pressing",
        "respond", "responding", "shut", "stop", "stops", "enough", "properly", "right",
    ]

    private static let negations: Set<String> = [
        "not", "no", "isnt", "wont", "doesnt", "dont", "didnt", "cant", "cannot", "arent", "wasnt", "werent", "hasnt",
        "havent", "never", "nothing", "neither", "nor",
    ]

    /// After "too": "too warm", "too loud".
    private static let tooStates: Set<String> = ["warm", "hot", "cold", "high", "low", "loud", "much", "long"]

    /// The machine as a whole, its compartments, and who is talking about it.
    private static let appliance: Set<String> = [
        "fridge", "refrigerator", "freezer", "unit", "system", "machine", "appliance", "side", "section",
        "compartment", "box", "inside", "cabinet", "furnace", "boiler", "heatpump", "ac", "aircon", "air",
        "conditioner", "hvac", "house", "home", "kitchen", "room", "customer", "customers", "client", "owner", "food",
        "foods", "drinks", "milk", "icecream", "groceries", "stuff", "thing", "things", "everything", "whole",
        "temperature", "temperatures", "temp", "temps", "water",
    ]

    /// Two words that are one name here.
    private static let pairs: [String: String] = [
        "ice cream": "icecream", "heat pump": "heatpump", "air conditioner": "conditioner",
        "fresh food": "food",
    ]

    /// A code is mentioned; which one is not said.
    private static let codeWords: Set<String> = [
        "code", "codes", "error", "errors", "fault", "faults", "flashing", "blinking", "flashes", "blinks", "alarm",
        "beeping", "beeps",
    ]

    /// A page asked for is a page request, never a symptom to clarify.
    private static let pageWords: Set<String> = [
        "page", "figure", "fig", "diagram", "drawing", "table", "chart", "schematic", "wiring", "manual", "manuals",
    ]

    /// Asking, hedging and the small words around a description.
    private static let filler: Set<String> = [
        "a", "an", "the", "it", "its", "this", "that", "these", "those", "there", "theres", "here", "is", "are",
        "was", "were", "be", "been", "being", "am", "im", "ive", "id", "i", "me", "my", "we", "our", "us", "you",
        "your", "they", "them", "their", "theyre", "he", "she", "his", "her", "hes", "shes", "and", "or", "but", "so",
        "if", "then", "with", "without", "of", "in", "into", "to", "for", "at", "by", "from", "up", "down", "over",
        "under", "all", "any", "some", "just", "only", "still", "again", "also", "even", "really", "very", "quite",
        "pretty", "bit", "little", "lot", "lots", "much", "more", "less", "most", "too", "well", "now", "today",
        "yesterday", "morning", "night", "week", "weeks", "day", "days", "hour", "hours", "since", "after", "before",
        "when", "while", "until", "ago", "recently", "lately", "anymore", "always", "constantly", "sometimes",
        "randomly", "keeps", "keep", "kept", "seems", "seem", "seemed", "feels", "feel", "felt", "looks", "look",
        "looked", "like", "says", "said", "say", "saying", "told", "tell", "think", "thinks", "guess", "maybe",
        "probably", "kind", "sort", "what", "whats", "why", "how", "where", "which", "who", "do", "does", "did",
        "can", "could", "should", "would", "will", "shall", "might", "must", "need", "needs", "check", "checking",
        "first", "next", "go", "going", "gone", "goes", "get", "gets", "getting", "got", "has", "have", "had",
        "having", "help", "please", "ok", "okay", "um", "uh", "er", "hey", "yeah", "right", "fine", "normal", "good",
        "bad", "weird", "strange", "odd", "funny", "problem", "problems", "issue", "issues", "wrong", "cause",
        "causing", "causes", "ideas", "idea", "start", "about", "anything", "something", "one", "other", "both",
        "either", "front", "back", "behind", "around", "near", "off", "on", "out", "away", "every", "sound", "sounds",
        "sounding", "making", "make", "real", "properly", "correctly", "fix", "diagnose", "troubleshoot", "know",
        "see", "doing", "way", "lady", "guy", "new", "old", "set", "same", "as", "than", "half", "full", "everywhere",
        "whole", "each",
    ]
}
