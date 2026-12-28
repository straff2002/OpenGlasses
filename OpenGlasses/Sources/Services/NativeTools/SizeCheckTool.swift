import Foundation

/// Whether something fits a space, and a floor's area, from sizes the wearer gives (Plan PD P1).
///
/// Free, with no job and no Field Assist. It keeps nothing. Every size arrives as text with its
/// unit, and one without a unit is asked about rather than assumed. The answer is the app's own
/// wording, so a downloaded model says it unchanged (`ExactToolReply`).
struct SizeCheckTool: NativeTool {
    let name = "size_check"
    let description = """
    Work out whether something fits a space, or a floor's area. Pass each size as said, with its unit; \
    leave out a size nobody gave, and never guess a unit. Only sizes the user said, or that you read \
    from a label or drawing and said back first; never one judged by eye from a picture.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": ["fits", "area"],
                "description": "fits: an item in a space. area: a floor's area and the distance round it."
            ],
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
        let reply = Self.answer(args)
        ExactToolReply.record(ManualReply(reply), isRequired: true)
        return reply
    }

    /// The whole answer. Pure.
    static func answer(_ args: [String: Any]) -> String {
        let both = (args["both_units"] as? Bool) ?? ((args["both_units"] as? String)?.lowercased() == "true")
        var reader = SizeReader(args: args)
        // A small model can leave the action out; the sizes it gave say which was meant.
        let action = (args["action"] as? String)?.lowercased()
            ?? (args["length"] != nil || args["width"] != nil ? "area" : "fits")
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
            guard !space.isEmpty || !item.isEmpty else {
                return "Tell me the size of the space and of the item: width, depth and height, with the units."
            }
            return SizeCheck.fit(space: space, item: item, gap: gap, bothSystems: both).text
        case "area":
            let long = reader.size("length", called: "the length")
            let wide = reader.size("width", called: "the width")
            if let problem = reader.problem { return problem }
            switch (long, wide) {
            case let (length?, width?): return SizeCheck.area(length: length, width: width, bothSystems: both)
            case (nil, _?): return "I don't have the length, so I can't work out the area yet."
            case (_?, nil): return "I don't have the width, so I can't work out the area yet."
            case (nil, nil): return "Tell me the length and the width, with the units."
            }
        default:
            return "Use fits or area."
        }
    }

    /// Reads the sizes out of a call, and keeps what to ask about the first one it can't use.
    private struct SizeReader {
        let args: [String: Any]
        private(set) var problem: String?

        init(args: [String: Any]) { self.args = args }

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
