import Foundation

/// Moves through the active tour by voice (Plan NV P2): where the wearer is in it, next, back, a
/// named stop, and the list of stops. It changes only which stop is current, and with it which
/// stop's documents a question is answered from first; nothing is checked off and any stop can be
/// visited again, so this is not a guide that has to be followed in order (Plan MJ).
@MainActor
struct TourTool: NativeTool {
    let name = "tour"
    let description = """
        The user's guided tour: a trip set up as stops, a day or a site each, with its own documents. \
        Use it to start a saved tour by name ('start', with tour), say where they are in the tour \
        ('where'), move to the next or previous stop ('next', 'back'), go to a stop by name or number \
        ('go_to', with stop), or read out the stops ('list'). Moving changes which stop's documents \
        answers come from first. Everything except 'start' works only while a tour is in use.
        """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": ["start", "where", "next", "back", "go_to", "list"],
                "description": "What to do. Default 'where'."
            ],
            "tour": [
                "type": "string",
                "description": "For 'start': the tour's name, such as \"Rome\"."
            ],
            "stop": [
                "type": "string",
                "description": "For 'go_to': the stop's name, or its number (\"2\", \"day two\")."
            ]
        ],
        "required": ["action"]
    ]

    /// The active tour's persona id, name and plan, or nil when no tour is active.
    var activeTour: (() -> (id: String, name: String, plan: TourPlan)?)?
    /// Saves a changed tour for the persona with that id.
    var save: ((TourPlan, String) -> Void)?
    /// Every tour the person has, for starting one by name.
    var allTours: (() -> [(id: String, name: String, plan: TourPlan)])?
    /// Makes the tour with that persona id the one in use.
    var start: ((String) -> Void)?

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change your tour")
        if (args["action"] as? String)?.lowercased() == "start" { return startLine(args) }
        guard let active = activeTour?() else {
            return "No tour is active. The user can open a tour in Settings, AI and Personality, Personas, or say its wake phrase."
        }
        let action = (args["action"] as? String)?.lowercased() ?? "where"
        guard TourLock.isUsable(active.plan) else {
            return "The tour \"\(active.name)\" has expired. Ask its issuer for a new one."
        }
        var plan = active.plan
        guard !plan.stops.isEmpty else {
            return "The tour \"\(active.name)\" has no stops yet. The user can add them from the tour's screen."
        }

        switch action {
        case "where":
            ActivityToolReporting.noRow()
            return Self.whereLine(plan)
        case "list":
            ActivityToolReporting.noRow()
            let lines = plan.stops.enumerated().map { index, stop in
                "\(index + 1). \(stop.title)" + (stop.id == plan.currentStop?.id ? " (current)" : "")
            }
            return "The stops of \"\(active.name)\": " + lines.joined(separator: "; ") + "."
        case "next", "back":
            let moved = plan.stepped(by: action == "next" ? 1 : -1)
            if moved.currentStop?.id == plan.currentStop?.id {
                return (action == "next" ? "That is already the last stop. " : "That is already the first stop. ")
                    + Self.whereLine(plan)
            }
            plan = moved
        case "go_to":
            let spoken = (args["stop"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !spoken.isEmpty else { return "Say which stop to go to, by name or number." }
            guard let stop = plan.stopMatching(spoken) else {
                let titles = plan.stops.map(\.title).joined(separator: "; ")
                return "There is no stop matching \"\(spoken)\". The stops are: \(titles)."
            }
            plan.setCurrent(id: stop.id)
        default:
            return "Unknown action '\(action)'. Use where, next, back, go_to, or list."
        }

        plan.markHandMoved()
        save?(plan, active.id)
        if save != nil, plan.currentStop?.id != active.plan.currentStop?.id {
            switch action {
            case "next": ActivityToolReporting.title("Moved your tour to the next stop")
            case "back": ActivityToolReporting.title("Moved your tour back a stop")
            default: ActivityToolReporting.title("Moved your tour to a stop")
            }
        }
        return "Moved. " + Self.whereLine(plan)
    }

    /// Starts a saved tour found by name: exact, then containing, then every word of what was said.
    private func startLine(_ args: [String: Any]) -> String {
        ActivityToolReporting.title("Didn't start a tour")
        let tours = allTours?() ?? []
        guard !tours.isEmpty else {
            return "There are no saved tours yet. The user can set one up from Personas in Settings."
        }
        let spoken = (args["tour"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else {
            return "Say which tour to start. The tours are: " + tours.map(\.name).joined(separator: "; ") + "."
        }
        guard let tour = Self.match(spoken, in: tours.map(\.name)).map({ tours[$0] }) else {
            return "There is no tour matching \"\(spoken)\". The tours are: " + tours.map(\.name).joined(separator: "; ") + "."
        }
        guard TourLock.isUsable(tour.plan) else {
            return "The tour \"\(tour.name)\" has expired. Ask its issuer for a new one."
        }
        start?(tour.id)
        if start != nil { ActivityToolReporting.title("Started a tour") }
        return "Started \"\(tour.name)\". " + Self.whereLine(tour.plan)
    }

    /// The index of the name a spoken phrase means, or nil. "the Rome tour" finds "Rome".
    nonisolated static func match(_ spoken: String, in names: [String]) -> Int? {
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        let said = fold(spoken)
        guard !said.isEmpty else { return nil }
        let folded = names.map(fold)
        if let exact = folded.firstIndex(of: said) { return exact }
        if let contains = folded.firstIndex(where: { !$0.isEmpty && (said.contains($0) || $0.contains(said)) }) { return contains }
        let filler: Set<String> = ["the", "a", "an", "my", "tour", "start", "open", "please"]
        let words = said.split(separator: " ").map(String.init).filter { !filler.contains($0) }
        guard !words.isEmpty else { return nil }
        return folded.firstIndex { name in words.allSatisfy { name.contains($0) } }
    }

    /// "Stop 2 of 5: Day 2, Colosseum and Forum. It has 2 documents."
    nonisolated static func whereLine(_ plan: TourPlan) -> String {
        guard let stop = plan.currentStop, let position = plan.currentPosition else {
            return "The tour has no stops yet."
        }
        let documents = stop.documentIds.count
        let noun = documents == 1 ? "document" : "documents"
        return "Stop \(position) of \(plan.stops.count): \(stop.title). It has \(documents) \(noun)."
    }
}
