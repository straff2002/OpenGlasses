import Foundation

/// Whether something fits a space, and a floor's area, from sizes the wearer gives (Plan PD P1).
///
/// Free, with no job and no Field Assist. It keeps nothing. Every size arrives as text with its
/// unit, and one without a unit is asked about rather than assumed. On an open job it can also use
/// the sizes saved there, by name, and a size said without a unit is in the job's (Plan PD P2). A
/// size given with the question always comes before a saved one. The answer is the app's own
/// wording, so a downloaded model says it unchanged (`ExactToolReply`).
struct SizeCheckTool: NativeTool {
    let name = "size_check"
    let description = """
    Work out whether something fits a space, or a floor's area. Pass each size as said, with its unit; \
    leave out a size nobody gave, and never guess a unit. Only sizes the user said, or that you read \
    from a label or drawing and said back first; never one judged by eye from a picture. On an open job, \
    name something whose sizes were saved with 'space', 'item' or 'room' instead of repeating them.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": ["fits", "area"],
                "description": "fits: an item in a space. area: a floor's area and the distance round it."
            ],
            "space": ["type": "string", "description": "fits: the space's name on the open job, e.g. 'alcove', to use its saved sizes."],
            "item": ["type": "string", "description": "fits: the item's name on the open job, to use its saved sizes."],
            "room": ["type": "string", "description": "area: the room's name on the open job, to use its saved sizes."],
            "space_width": ["type": "string", "description": "fits: the space's width with its unit, e.g. '900 mm', '36 1/4 in', '6 ft 4 in'."],
            "space_depth": ["type": "string", "description": "fits: the space's depth."],
            "space_height": ["type": "string", "description": "fits: the space's height."],
            "item_width": ["type": "string", "description": "fits: the item's width."],
            "item_depth": ["type": "string", "description": "fits: the item's depth."],
            "item_height": ["type": "string", "description": "fits: the item's height."],
            "gap": ["type": "string", "description": "fits: room to leave empty on each measurement, only if the user or a cited page asks for it."],
            "length": ["type": "string", "description": "area: the length with its unit."],
            "width": ["type": "string", "description": "area: the width with its unit."],
            "both_units": ["type": "boolean", "description": "Answer in metric and inches, only when asked."]
        ],
        "required": ["action"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        // Sizes on a job are Field Assist's; without it the check works as it always has.
        let job = Config.fieldAssistActive ? FieldSessionService.shared.jobDimensions : nil
        let reply = Self.answer(args, job: job)
        ExactToolReply.record(ManualReply(reply), isRequired: true)
        return reply
    }

    /// The whole answer. Pure.
    /// - Parameter job: the sizes on the open job, or nil with none open.
    static func answer(_ args: [String: Any], job: JobDimensions? = nil) -> String {
        let both = (args["both_units"] as? Bool) ?? ((args["both_units"] as? String)?.lowercased() == "true")
        var reader = SizeReader(args: args, assumedUnit: job?.assumedUnit)
        // A small model can leave the action out; the sizes it gave say which was meant.
        let action = (args["action"] as? String)?.lowercased()
            ?? (["length", "width", "room"].contains { args[$0] != nil } ? "area" : "fits")
        switch action {
        case "fits":
            var space: SizeCheck.Sizes = [:]
            var item: SizeCheck.Sizes = [:]
            for side in SizeCheck.Side.allCases {
                space[side] = reader.size("space_\(side.rawValue)", called: "the space's \(side.rawValue)")
                item[side] = reader.size("item_\(side.rawValue)", called: "the item's \(side.rawValue)")
            }
            let gap = reader.size("gap", called: "the gap to leave", zeroMeansNone: true)
            if let problem = reader.problem { return problem }
            var notes: [String] = []
            for (key, role) in [("space", JobDimensions.Role.space), ("item", .item)] {
                switch saved(args[key], as: role, given: role == .space ? space : item, job: job) {
                case .success(let found):
                    if role == .space { space = found.sizes } else { item = found.sizes }
                    notes += found.notes
                case .failure(let problem): return problem.text
                }
            }
            guard !space.isEmpty || !item.isEmpty else {
                return "Tell me the size of the space and of the item: width, depth and height, with the units."
            }
            let answer = SizeCheck.fit(space: space, item: item, gap: gap, bothSystems: both).text
            return ([answer] + notes).joined(separator: " ")
        case "area":
            var long = reader.size("length", called: "the length")
            var wide = reader.size("width", called: "the width")
            if let problem = reader.problem { return problem }
            var notes: [String] = []
            if let name = Self.name(args["room"]), long == nil || wide == nil {
                guard let job else {
                    return long == nil && wide == nil ? noJob : missingArea(long: long, wide: wide)
                }
                let given = Set([long == nil ? nil : DimensionSide.length, wide == nil ? nil : .width].compactMap { $0 })
                switch job.sizes(of: name, as: .space, given: given) {
                case .success(let found):
                    long = long ?? found.sizes[.length]
                    wide = wide ?? found.sizes[.width]
                    // A floor is often said as a width and a depth.
                    if long == nil { long = found.sizes[.depth] } else if wide == nil { wide = found.sizes[.depth] }
                    notes = found.notes
                case .failure(let problem):
                    return problem.text
                }
            }
            guard let long, let wide else { return missingArea(long: long, wide: wide) }
            return ([SizeCheck.area(length: long, width: wide, bothSystems: both)] + notes).joined(separator: " ")
        default:
            return "Use fits or area."
        }
    }

    private static let noJob = "I only keep sizes on an open job, and there isn't one. Tell me the sizes, with the units."

    private static func missingArea(long: Length?, wide: Length?) -> String {
        switch (long, wide) {
        case (nil, _?): return "I don't have the length, so I can't work out the area yet."
        case (_?, nil): return "I don't have the width, so I can't work out the area yet."
        default: return "Tell me the length and the width, with the units."
        }
    }

    private static func name(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// `given` with its missing sides filled from the thing called `value` on the job, and what the
    /// answer has to say about them. A size given with the question is never replaced.
    private static func saved(_ value: Any?, as role: JobDimensions.Role, given: SizeCheck.Sizes, job: JobDimensions?)
        -> Result<(sizes: SizeCheck.Sizes, notes: [String]), JobDimensions.Problem> {
        guard let name = name(value) else { return .success((given, [])) }
        // A model can name the item and give its sizes too. Those are enough to go on.
        guard let job else { return given.isEmpty ? .failure(.notFound(noJob)) : .success((given, [])) }
        let known = Set(given.keys.compactMap { DimensionSide(rawValue: $0.rawValue) })
        let found: JobDimensions.Found
        switch job.sizes(of: name, as: role, given: known) {
        case .success(let match): found = match
        case .failure(let problem): return given.isEmpty ? .failure(problem) : .success((given, []))
        }
        var sizes = given
        var notes = found.notes
        var filled: [SizeCheck.Side] = []
        for side in SizeCheck.Side.allCases where sizes[side] == nil {
            guard let kept = DimensionSide(rawValue: side.rawValue).flatMap({ found.sizes[$0] }) else { continue }
            sizes[side] = kept
            filled.append(side)
        }
        // Whether the sizes just given and the saved ones are one thing is the wearer's to say.
        if !given.isEmpty, !filled.isEmpty {
            notes.append("I used the \(found.subject)'s saved \(filled.map(\.rawValue).joined(separator: " and ")).")
        }
        if let length = found.sizes[.length], (sizes[.width] == nil) != (sizes[.depth] == nil) {
            let side: SizeCheck.Side = sizes[.width] == nil ? .width : .depth
            sizes[side] = length
            notes.append("I used the \(found.subject)'s length as its \(side.rawValue).")
        }
        // Something round takes its diameter both ways. A round opening is not a square one, so a
        // space's diameter is left out and its sides are asked for.
        if role == .item, let across = found.sizes[.diameter], sizes[.width] == nil, sizes[.depth] == nil {
            sizes[.width] = across
            sizes[.depth] = across
            notes.append("I used the \(found.subject)'s diameter for its width and depth.")
        }
        guard !sizes.isEmpty else {
            return .failure(.ask("I have a size for the \(found.subject) on this job, but no width, depth or height."))
        }
        return .success((sizes, notes))
    }

    /// Reads the sizes out of a call, and keeps what to ask about the first one it can't use.
    private struct SizeReader {
        let args: [String: Any]
        /// The open job's unit, for a size said without one.
        let assumedUnit: Length.Unit?
        private(set) var problem: String?

        init(args: [String: Any], assumedUnit: Length.Unit?) {
            self.args = args
            self.assumedUnit = assumedUnit
        }

        mutating func size(_ key: String, called name: String, zeroMeansNone: Bool = false) -> Length? {
            // A bare number still has no unit, and is asked about the same way.
            let written = (args[key] as? String) ?? (args[key] as? NSNumber)?.stringValue ?? ""
            let text = written.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if zeroMeansNone, text == "0" { return nil }
            switch Length.parse(text) {
            case .success(let length):
                return length
            case .failure(.zero) where zeroMeansNone:
                return nil
            case .failure(let refusal):
                if refusal == .noUnit, let assumedUnit, let length = JobDimensions.length(text, assuming: assumedUnit) {
                    return length
                }
                problem = problem ?? Self.question(refusal, name: name, text: text)
                return nil
            }
        }

        private static func question(_ refusal: Length.Refusal, name: String, text: String) -> String {
            // A model can put anything in the field; only a size's worth of it is said back.
            let said = String(text.prefix(30))
            switch refusal {
            case .noUnit:
                return "What unit is \(name) in? I have \(said) with no unit: millimeters, centimeters, meters, inches or feet."
            case .unknownUnit(let unit):
                return "I don't know the unit \"\(unit.prefix(20))\" for \(name). Give it in millimeters, centimeters, meters, inches or feet."
            case .unclearComma:
                return "I can't tell if \(name), \(said), is in the thousands or a decimal. Say it without the comma."
            case .notExact:
                return "I can't hold \(name), \(said), exactly. Give it as a decimal, or a fraction no finer than 1/64."
            case .zero:
                return "The size for \(name) is zero. Measure it again."
            case .negative:
                return "The size for \(name) is less than zero, \(said). Measure it again."
            case .tooLong:
                return "The size for \(name), \(said), is too long for this check. Is the unit right?"
            case .unreadable:
                return "I can't read \(name), \"\(said)\", as a size. Give one number and its unit, like 900 mm or 36 1/4 inches."
            }
        }
    }
}
