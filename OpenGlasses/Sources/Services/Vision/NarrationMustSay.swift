import Foundation

/// What a scene description names that a blind wearer has to be told about, however much the rest
/// of the line repeats one already said (Plan PA P1).
///
/// `NarrationGate` calls two lines the same scene when they share half their words, and a line that
/// adds one thing to a scene already described shares nearly all of them. "A kitchen with a table
/// and a person by the sink" scored 0.5 against the same kitchen with nobody in it, and "a wet
/// floor" added to a corridor scored 1.0, so neither was said.
///
/// English only, like the gate's own word lists: in another language nothing is found here and the
/// repeat rule decides alone. It can only find what the model wrote; it is not a hazard detector.
///
/// Pure and stateless.
enum NarrationMustSay {

    /// One thing worth interrupting a repeat for.
    enum Concern: Hashable, Sendable {
        /// Somebody is there.
        case person
        /// More than one person is. Hearing this covers `person`, not the other way round.
        case people
        case hazard(Hazard)
        /// Something is in the wearer's way, on the floor or at their feet. The words say what it
        /// is; they are empty when the line doesn't.
        case inTheWay(Set<String>)

        /// How many descriptions in a row may leave this out before it counts as gone, so that its
        /// return is said again.
        ///
        /// People, dogs and traffic move, so one is enough: the next person may be somebody else.
        /// A step stays where it is, and one description without it is the model leaving it out.
        var omissionsBeforeGone: Int {
            switch self {
            case .person, .people: return 1
            case .hazard(let hazard): return hazard.moves ? 1 : 2
            case .inTheWay: return 2
            }
        }
    }

    /// A kind of hazard, so that "steps" and "a staircase" are one thing and "a car" and "a bus"
    /// are two.
    enum Hazard: String, CaseIterable, Sendable {
        case steps, kerb, edge, hole, gap, platform, slope, slippery
        case car, bus, truck, train, cycle, dog
        case pole, barrier, obstruction, buildingWork

        var words: Set<String> {
            switch self {
            case .steps: return ["step", "steps", "stair", "stairs", "staircase", "stairway", "stairwell", "escalator"]
            case .kerb: return ["kerb", "kerbs", "curb", "curbs"]
            case .edge: return ["edge", "ledge", "drop", "drop-off", "dropoff"]
            case .hole: return ["hole", "holes", "pothole", "potholes"]
            case .gap: return ["gap"]
            case .platform: return ["platform"]
            case .slope: return ["slope", "ramp"]
            case .slippery: return ["wet", "slippery", "ice", "icy", "puddle", "puddles", "spill", "spilled"]
            case .car: return ["car", "cars", "vehicle", "vehicles", "van", "vans", "traffic"]
            case .bus: return ["bus", "buses"]
            case .truck: return ["truck", "trucks", "lorry", "lorries"]
            case .train: return ["train", "trains", "tram", "trams"]
            case .cycle: return ["bike", "bikes", "bicycle", "bicycles", "cyclist", "cyclists", "scooter",
                                 "scooters", "motorbike", "motorbikes", "motorcycle", "motorcycles"]
            case .dog: return ["dog", "dogs"]
            case .pole: return ["pole", "poles", "bollard", "bollards"]
            case .barrier: return ["barrier", "barriers"]
            case .obstruction: return ["obstacle", "obstacles", "obstruction", "branch", "branches", "hazard", "hazards"]
            case .buildingWork: return ["construction", "roadworks", "scaffolding"]
            }
        }

        var moves: Bool {
            switch self {
            case .car, .bus, .truck, .train, .cycle, .dog: return true
            case .steps, .kerb, .edge, .hole, .gap, .platform, .slope, .slippery, .pole, .barrier,
                 .obstruction, .buildingWork: return false
            }
        }
    }

    /// Words `BlindReplyGuard.hazardWords` has and this deliberately doesn't. A door or a glass
    /// table is in most rooms and the model names it in one description and not the next, so
    /// interrupting for each would be the chatter the repeat rule is there to stop.
    static let everydayWords: Set<String> = ["door", "doors", "glass", "post"]

    // MARK: - Reading a line

    /// Everything `description` names that must be said.
    static func concerns(in description: String) -> Set<Concern> {
        var found: Set<Concern> = []
        var peopleNamed: Set<String> = []
        for phrase in phrases(of: description) {
            for (index, word) in phrase.enumerated() where !isNegated(phrase, at: index) {
                if NarrationGate.personWords.contains(word) {
                    peopleNamed.insert(word)
                    if pluralPeople.contains(word) { found.insert(.people) }
                }
                if let hazard = hazardByWord[word] { found.insert(.hazard(hazard)) }
            }
            if let thing = thingInTheWay(phrase) { found.insert(.inTheWay(thing)) }
        }
        if peopleNamed.count > 1 { found.insert(.people) }
        if !peopleNamed.isEmpty, !found.contains(.people) { found.insert(.person) }
        return found
    }

    /// Whether `description` names something that must be said and `heard` doesn't cover.
    static func addsConcern(_ description: String, to heard: some Sequence<Concern>) -> Bool {
        concerns(in: description).contains { !isCovered($0, by: heard) }
    }

    /// Whether having heard `heard` already told the wearer about `concern`.
    static func isCovered(_ concern: Concern, by heard: some Sequence<Concern>) -> Bool {
        heard.contains { other in
            switch (concern, other) {
            case (.person, .people): return true
            case let (.inTheWay(thing), .inTheWay(known)):
                // Unnamed ("something is blocking the way") is taken for whatever was heard before.
                return thing.isEmpty || !thing.isDisjoint(with: known)
            default: return concern == other
            }
        }
    }

    // MARK: - Internals

    private static let hazardByWord: [String: Hazard] = {
        var table: [String: Hazard] = [:]
        for hazard in Hazard.allCases {
            for word in hazard.words { table[word] = hazard }
        }
        return table
    }()

    private static let pluralPeople: Set<String> = [
        "boys", "children", "girls", "guys", "individuals", "kids", "ladies", "men", "people",
        "persons", "women",
    ]

    /// Words that begin a new thing in a list, so "a table and a chair on the floor" puts the chair
    /// on the floor and not the table.
    private static let listWords: Set<String> = ["and", "but", "plus", "while", "with"]

    /// The line in lowercased words, cut at punctuation and at `listWords`. A hyphen or an
    /// apostrophe stays inside its word.
    private static func phrases(of description: String) -> [[String]] {
        var phrases: [[String]] = []
        for clause in ReplyPhraseMechanics.normalised(description).split(whereSeparator: { ",.;:!?()".contains($0) }) {
            var phrase: [String] = []
            for word in clause.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "'" }) {
                if listWords.contains(String(word)) {
                    phrases.append(phrase)
                    phrase = []
                } else {
                    phrase.append(String(word))
                }
            }
            phrases.append(phrase)
        }
        return phrases.filter { !$0.isEmpty }
    }

    private static let negations: Set<String> = ["no", "not", "without", "never", "zero"]

    /// "No steps" names none. Only the three words before count, and only within the phrase, so "no
    /// chairs, a man" still names the man: a negation read too widely loses something real.
    private static func isNegated(_ phrase: [String], at index: Int) -> Bool {
        phrase[max(0, index - 3)..<index].contains { negations.contains($0) || $0.hasSuffix("n't") }
    }

    private static let inTheWayPhrases: [[String]] = [
        ["in", "your", "way"], ["in", "the", "way"], ["in", "your", "path"], ["in", "the", "path"],
        ["across", "your", "path"], ["across", "the", "path"],
        ["on", "the", "floor"], ["on", "the", "ground"], ["at", "your", "feet"],
        ["blocking"], ["blocks"], ["blocked"], ["obstructing"],
    ]

    /// Words in such a phrase that don't say what the thing is. Two different things can both be
    /// "large" and "on the left", and that must not make one cover the other.
    private static let notTheThing: Set<String> = [
        "across", "ahead", "behind", "blocked", "blocking", "center", "centre", "close", "corridor",
        "directly", "feet", "floor", "front", "ground", "hallway", "immediately", "large", "left", "lying",
        "middle", "near", "nearby", "next", "obstructing", "one", "partially", "partly", "path",
        "placed", "right", "sitting", "slightly", "small", "standing", "straight", "two", "walkway", "way",
        "big", "block", "down", "side",
    ]

    /// What the phrase puts in the wearer's way, or nil when it puts nothing there.
    private static func thingInTheWay(_ phrase: [String]) -> Set<String>? {
        let match = inTheWayPhrases.lazy.compactMap { firstIndex(of: $0, in: phrase) }.first
        guard let match, !isNegated(phrase, at: match), !negations.contains(phrase[0]) else { return nil }
        return NarrationGate.contentWords(phrase.joined(separator: " ")).subtracting(notTheThing)
    }

    private static func firstIndex(of needle: [String], in phrase: [String]) -> Int? {
        guard phrase.count >= needle.count else { return nil }
        return (0...(phrase.count - needle.count)).first { Array(phrase[$0..<($0 + needle.count)]) == needle }
    }
}

/// The must-say things the wearer has already heard about in the scene they are in (Plan PA P1).
///
/// Each is said once for as long as it stays true, not on every rephrase. It is forgotten when
/// descriptions stop naming it (`Concern.omissionsBeforeGone`), so somebody who leaves and comes
/// back is said again. Pure value type.
struct HeardConcerns: Equatable {

    /// What was heard, with how many descriptions in a row have left it out since.
    private var omissions: [NarrationMustSay.Concern: Int] = [:]

    var concerns: Set<NarrationMustSay.Concern> { Set(omissions.keys) }

    /// A description of the scene came back, said or not: what it leaves out may be gone.
    mutating func noteDescribed(_ description: String) {
        let named = NarrationMustSay.concerns(in: description)
        for (concern, missed) in omissions {
            if NarrationMustSay.isCovered(concern, by: named) {
                omissions[concern] = 0
            } else if missed + 1 >= concern.omissionsBeforeGone {
                omissions[concern] = nil
                // Some of them left. Whoever is still there has been said already.
                if concern == .people, named.contains(.person) { omissions[.person] = 0 }
            } else {
                omissions[concern] = missed + 1
            }
        }
    }

    /// The wearer heard `description` to its end. In a new scene, what was heard in the last one
    /// says nothing about this one.
    mutating func noteHeard(_ description: String, sameScene: Bool) {
        if !sameScene { omissions = [:] }
        for concern in NarrationMustSay.concerns(in: description) { omissions[concern] = 0 }
    }
}
