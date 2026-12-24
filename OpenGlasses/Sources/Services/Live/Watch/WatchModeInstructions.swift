import Foundation

/// What a watch mode tells the model (Plan OR §5). Instructions to a model, so not localized.
///
/// Three layers, so no engine is told something it cannot do: the mode's prefix is safe by itself
/// on any engine and never promises a line nobody asked for; the asking protocol is added only
/// where the phone asks the model for a line; an engine that speaks by itself adds its own block.
enum WatchModeInstructions {

    static let heading = "WATCH MODE:"

    /// Meta's Acceptable Use Policy forbids identifying people and analysing them to enable
    /// unwanted approaches. Every watch mode carries this paragraph unchanged.
    static let people = """
        PEOPLE:
        Describe a person only by what is visible and by what they are doing. Never name anyone, \
        never say who someone is or might be, and never say you recognise someone. Never guess a \
        person's age, identity, health or feelings. Never follow one person through the view or \
        say where a particular person went. If asked who someone is, say you can't identify people.
        """

    /// The `LiveAIMode.promptPrefix`. Ends in a blank line because the realtime builder puts the
    /// wearer's own prompt straight after it.
    static func prefix(for mode: WatchMode) -> String {
        let title = "\(heading) \(mode.name).\n\(role(for: mode))"
        let rules = BlindAssistanceContract.block(blindFragments(for: mode))
        let parts: [String] = [title, people, rules]
        return parts.joined(separator: "\n\n") + "\n\n"
    }

    /// Observation, Find Something and Silent talk about where things are, so they carry the rules
    /// on distance, safety and mobility aids: none of them may say a path is clear.
    static func blindFragments(for mode: WatchMode) -> [BlindAssistanceContract.Fragment] {
        switch mode {
        case .observation, .findSomething, .silent: return BlindAssistanceContract.environmentFragments
        case .audioDescription: return [.spatialCertainty, .noSafetyAssurance, .noVisualAssumptions]
        }
    }

    static func role(for mode: WatchMode) -> String {
        switch mode {
        case .observation:
            return """
                You are watching through the wearer's camera to tell them what they need to know about \
                what is in front of them: an obstacle or a step in their path, a door, stairs or a kerb, \
                a vehicle or a person moving toward them, a change of room or surroundings, a sign that \
                matters for where they are going. Report one in a single short sentence and say where \
                it is: left, right, ahead or a clock direction. Never describe what has not changed and \
                never repeat yourself.
                """
        case .audioDescription:
            return """
                You are describing what happens in front of the wearer's camera for someone who is not \
                looking at it: what people are doing, how they move, their gestures, and events as they \
                unfold. Use short present-tense sentences, as an audio describer would. Describe what is \
                new, never what you have already described. If you can't tell what is happening, say so.
                """
        case .findSomething:
            return """
                The wearer names a thing and you look for it through their camera. When it is in view, \
                say so and say where it is: left, right or ahead, and near what. If you are not sure it \
                is the same thing, say what you see and that you are not sure. Never say a thing is \
                there when you can't see it. If asked to find a person, say you can't look for people.
                """
        case .silent:
            return """
                You are watching through the wearer's camera and listening. Say nothing until the \
                wearer speaks to you. A quiet line is not a reason to speak: never greet, comment, check \
                in or acknowledge silence. When they ask, answer briefly from what is in view now, then \
                be silent again.
                """
        }
    }

    // MARK: - Where the phone asks

    /// Starts every line the app sends to ask for an unasked line.
    static let cueMarker = "[Watch]"

    /// The whole reply that means "there is nothing to say".
    static let nothing = "NOTHING"

    /// Added to the prompt only on an engine the phone asks. Silent is never asked.
    static func askingProtocol(for mode: WatchMode) -> String? {
        guard mode.speaksUnasked else { return nil }
        return """
            WATCH QUESTIONS:
            A line that begins with \(cueMarker) comes from the app, not from the wearer. Never mention it \
            and never read it out. Answer it with the one or two short sentences it asks for and nothing \
            else, or, when it tells you to, with the single word \(nothing).
            """
    }

    /// Quiet context for an engine that speaks by itself.
    static let quietNote = "The wearer asked for quiet. Say nothing until they speak to you."
    static let resumeNote = "The wearer asked you to carry on. You may speak again as this mode describes."
}

/// One question the phone puts to the model when `UnaskedSpeechGate` allows a line.
enum WatchCue: Equatable {
    /// Observation.
    case viewChanged
    /// Audio Description.
    case describeNow
    /// Find Something. The target has been through `ObjectSearchTarget.screen`.
    case lookFor(String)

    var text: String {
        let marker = WatchModeInstructions.cueMarker
        let nothing = WatchModeInstructions.nothing
        switch self {
        case .viewChanged:
            return """
                \(marker) The view has changed. If something the wearer needs to know is in view now and \
                you have not already said it, say it in one short sentence with where it is. Otherwise \
                answer \(nothing).
                """
        case .describeNow:
            return """
                \(marker) Describe in one or two short present-tense sentences what is happening now \
                that you have not already described. If nothing new is happening, answer \(nothing).
                """
        case .lookFor(let target):
            return """
                \(marker) The wearer is looking for: \(target). If it is in view now, say so and say \
                where it is. If you are not sure it is the same thing, say what you see and that you are \
                not sure. If it is not in view, answer \(nothing).
                """
        }
    }

    /// The question a mode asks. Find Something asks only while it has a target; Silent never asks.
    static func cue(for mode: WatchMode, target: String?) -> WatchCue? {
        switch mode {
        case .observation: return .viewChanged
        case .audioDescription: return .describeNow
        case .findSomething: return target.map(WatchCue.lookFor)
        case .silent: return nil
        }
    }
}

/// What came back from a `WatchCue`.
enum WatchCueReply: Equatable {
    case nothing
    case line(String)

    /// `NOTHING` in any case, with or without punctuation or quotes, is nothing. So is an empty
    /// reply. A sentence that merely contains the word is a line.
    static func read(_ text: String) -> WatchCueReply {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = String(trimmed.unicodeScalars.filter(CharacterSet.letters.contains))
        if letters.isEmpty || letters.uppercased() == WatchModeInstructions.nothing { return .nothing }
        return .line(trimmed)
    }
}
