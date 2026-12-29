import Foundation

/// One query across everything the user's on-device brain knows — semantic memory, documents,
/// people, notes, meetings — plus the [[BrainStore]] knowledge graph (typed edges + encounter log).
/// Inspired by gbrain: returns cited findings and an explicit note on what the brain does NOT know,
/// so the LLM can synthesize an answer without overclaiming. Fully on-device; no gateway required.
struct BrainTool: NativeTool {
    let name = "brain"
    let description = """
    The user's unified on-device brain. 'query' searches ALL memory at once (facts, where things \
    are, documents, people, notes, meetings, knowledge graph) and returns cited findings plus what's missing — \
    prefer it over individual memory tools when unsure where something lives. 'person' builds a \
    dossier (facts, relationships, encounters) — use before/after meeting someone. 'link' records \
    a relationship ('Alice works at Acme'). 'log_encounter' notes that the user is meeting or just \
    met someone, when they say so ('I'm meeting Sam at the café', 'just bumped into Priya') — the \
    person, optionally the place and what it was about; the time is now and, without a place, \
    the phone's location. Not for a meeting still to come (use a reminder or the calendar). \
    'encounters' lists logged encounters with people (when and where). \
    'forget' erases an entity. 'status' reports brain size. 'save_need' records a follow-up — what \
    a person wants, is looking for, or you owe them ('Bob wants a copy of the deck') — and 'needs' \
    lists open follow-ups (per person, or all); 'resolve_need' marks one done. 'recall' answers a \
    question about what was said in PAST CONVERSATIONS and in the user's audio RECORDINGS, with \
    citations, and reads 'yesterday' or 'last week' in it — use for "what did we decide about X?", \
    "what did the plumber say about Y?"; name the recording and the time when the answer gives \
    them; to find a conversation by its topic words instead, use session_search. \
    'insights' gives an on-device usage recap (top topics + activity over the last N days) — \
    use for "what have I been up to this week?", "give me my usage recap".
    """

    var parametersSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "action": ["type": "string", "description": "query, recall, insights, person, link, log_encounter, encounters, save_need, needs, resolve_need, forget, or status",
                           "enum": ["query", "recall", "insights", "person", "link", "log_encounter", "encounters", "save_need", "needs", "resolve_need", "forget", "status"]],
                "days": ["type": "integer", "description": "On 'insights': how many days back to recap (default 7)."],
                "question": ["type": "string", "description": "On 'query': what to look up across memory. On 'recall': what to find in past conversations and recordings (may include 'yesterday'/'last week')."],
                "person": ["type": "string", "description": "On 'person'/'log_encounter'/'encounters'/'save_need'/'needs'/'resolve_need'/'forget': the person or entity name."],
                "place": ["type": "string", "description": "On 'log_encounter': where, if the user named it (e.g. 'the café on Main St'). Leave out to use the phone's location."],
                "source": ["type": "string", "description": "On 'link': subject entity (e.g. 'Alice')."],
                "relation": ["type": "string", "description": "On 'link': one of works_at, leads, reports_to, founded, owns, invested_in, member_of, lives_in, based_in, married_to, parent_of, sibling_of, studied_at, attended, or knows."],
                "target": ["type": "string", "description": "On 'link': object entity (e.g. 'Acme')."],
                "text": ["type": "string", "description": "On 'save_need': the follow-up (e.g. 'wants an intro to Dana'). On 'resolve_need': optional text to match the need to close. On 'log_encounter': optional, what the meeting was about (e.g. 'coffee about the Henderson job')."],
            ],
            "required": ["action"],
        ]
    }

    var memoryStore: SemanticMemoryStore?
    var documentStore: DocumentStore?
    /// Resolves the active project's namespace (Plan AN). Defaults to "global" when unset or no
    /// project is active. Retrieval is scoped through this so an unscoped/global chat never sees a
    /// project's documents or another persona's memory (the inverse of projects-see-global).
    var activeNamespace: (() -> String)?
    /// The wearer's memory switch. When it is off, saved facts are not searched at all (Plan FI):
    /// the prompt path already honours it and the brain must not be a side door to the same facts.
    /// Other sources (graph, documents, people, notes) are separate stores and are unaffected.
    /// Injectable so tests don't have to mutate the shared defaults.
    var memoryEnabled: () -> Bool = { Config.userMemoryEnabled }
    /// Where the phone is, for an encounter the user logs without naming a place: a place name
    /// when one is known, and the coordinates. Nil when location is unavailable or not wired.
    var currentPlace: (@MainActor () -> EncounterPlace?)?
    /// The graph the tool reads and writes. Tests pass their own; production uses the shared one.
    var brainStore: BrainStore?

    /// Where the wearer said they put things. Tests pass their own.
    var objectStore: ObjectMemoryStore = .shared

    /// The phone's position as an encounter records it.
    struct EncounterPlace: Equatable {
        var name: String?
        var latitude: Double?
        var longitude: Double?
    }

    /// Said instead of a "no remembered facts" gap: with memory off nothing was searched, so
    /// claiming nothing matched would be false.
    private static let memoryOffNote = "Saved memory is switched off, so remembered facts were not searched."

    private static let maxResultChars = 2200

    /// The active project's namespace for this call.
    private func currentNamespace() -> String { activeNamespace?() ?? "global" }

    /// Namespaces a scoped query may read: shared "global" plus the active project (projects see
    /// global; global never sees a project). Deduped when already global.
    private func scopedNamespaces() -> [String] {
        let ns = currentNamespace()
        return ns == "global" ? ["global"] : ["global", ns]
    }

    func execute(args: [String: Any]) async throws -> String {
        let action = (args["action"] as? String ?? "query").lowercased()
        let brain = brainStore ?? BrainStore.shared
        ActivityToolReporting.title("Didn't change your memory")

        switch action {
        case "query", "search", "ask":
            ActivityToolReporting.noRow()
            guard let question = (args["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !question.isEmpty else {
                return "What should I look up in the brain?"
            }
            return unifiedQuery(question, brain: brain)

        case "recall", "remember", "history":
            ActivityToolReporting.noRow()
            guard let question = (args["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !question.isEmpty else {
                return "What should I recall from past conversations?"
            }
            let answer = await RecallService.shared.recall(question)
            RecallService.shared.noteForReply(answer.recordings)
            return answer.summary

        case "insights", "usage", "recap":
            ActivityToolReporting.noRow()
            let days = (args["days"] as? Int) ?? (args["days"] as? Double).map(Int.init) ?? 7
            let report = InsightsService.shared.report(days: days)
            return InsightsService.shared.recapText(report, days: days)

        case "person", "dossier", "who":
            ActivityToolReporting.noRow()
            guard let person = (args["person"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !person.isEmpty else {
                return "Whose dossier do you want?"
            }
            return dossier(for: person, brain: brain)

        case "link", "relate", "connect":
            guard let src = (args["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !src.isEmpty,
                  let relation = (args["relation"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !relation.isEmpty,
                  let dst = (args["target"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !dst.isEmpty else {
                return "A link needs source, relation, and target (e.g. Alice / works_at / Acme)."
            }
            let normalizedRelation = RelationOntology.canonical(relation)
            guard RelationOntology.isAllowed(normalizedRelation) else {
                return "I don't record a relationship called \"\(relation)\". Use one of: " +
                       RelationOntology.sortedRelations.joined(separator: ", ") + "."
            }
            // Plan LN: a link the write gate would not keep is not made, and the model hears the
            // one sentence to say instead.
            let gate = BrainStore.gateDecision(src: src, relation: normalizedRelation, dst: dst, origin: .toldMe)
            guard gate.isKept else {
                return gate.spokenNotice ?? MemoryRefusalNotice.sentence(for: gate.declinedCategory ?? .health)
            }
            brain.addEdge(srcKind: "person", srcName: src, relation: normalizedRelation,
                          dstKind: RelationOntology.destinationKind(for: normalizedRelation),
                          dstName: dst, sourceRef: "told directly", origin: .toldMe)
            ActivityToolReporting.title("Linked two things in your memory")
            return "Linked: \(src) \(RelationOntology.phrase(for: normalizedRelation)) \(dst)."

        case "log_encounter", "met", "met_with", "meeting":
            return await logEncounter(args: args, brain: brain)

        case "encounters", "sightings":
            ActivityToolReporting.noRow()
            let person = (args["person"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let encounters = brain.encounters(for: person?.isEmpty == false ? person : nil, limit: 8)
            if encounters.isEmpty {
                return person.map { "No logged encounters with \($0)." } ?? "No encounters logged yet."
            }
            return "Recent encounters:\n" + encounters.map(describe).joined(separator: "\n")

        case "forget":
            guard let person = (args["person"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !person.isEmpty else {
                return "Who or what should I forget?"
            }
            let known = brain.knows(entityName: person)
            brain.forget(entityName: person)
            if known { ActivityToolReporting.title("Forgot something you asked me to") }
            return "Erased \(person) from the brain (entity, relationships, and encounters)."

        case "save_need", "need", "follow_up", "followup":
            guard let person = (args["person"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !person.isEmpty else {
                return "Who is this follow-up about?"
            }
            guard let text = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else {
                return "What's the follow-up for \(person)?"
            }
            let gate = BrainStore.needDecision(person: person, text: text)
            guard gate.isKept else {
                return gate.spokenNotice ?? MemoryRefusalNotice.sentence(for: gate.declinedCategory ?? .health)
            }
            brain.addNeed(person: person, text: text)
            ActivityToolReporting.title("Noted something you need to follow up")
            return "Noted — follow-up for \(person): \(text)."

        case "needs", "follow_ups", "followups", "todos":
            ActivityToolReporting.noRow()
            let person = (args["person"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let open = brain.needs(for: person?.isEmpty == false ? person : nil, openOnly: true, limit: 12)
            guard !open.isEmpty else {
                return person.map { "No open follow-ups for \($0)." }
                    ?? "No open follow-ups. Add one with 'save_need' (e.g. 'Bob wants the deck')."
            }
            let header = person.map { "Open follow-ups for \($0):" } ?? "Open follow-ups:"
            return header + "\n" + open.map { "- \($0.person): \($0.text)" }.joined(separator: "\n")

        case "resolve_need", "resolve", "done", "close_need":
            guard let person = (args["person"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !person.isEmpty else {
                return "Whose follow-up did you resolve?"
            }
            let match = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let closed = brain.resolveNeeds(for: person, matching: match?.isEmpty == false ? match : nil)
            guard closed > 0 else {
                return "No matching open follow-up for \(person)."
            }
            ActivityToolReporting.title("Marked a follow-up as done")
            return closed == 1 ? "Marked one follow-up for \(person) as done."
                               : "Marked \(closed) follow-ups for \(person) as done."

        case "status", "stats":
            ActivityToolReporting.noRow()
            let stats = brain.stats
            let memoryCount = !memoryEnabled() ? "switched off" : (memoryStore != nil ? "available" : "disabled")
            let docCount = documentStore?.documentCount(namespace: currentNamespace()) ?? 0
            return "Brain: \(stats.entities) entities, \(stats.edges) relationships, \(stats.encounters) encounters, \(stats.openNeeds) open follow-ups. " +
                   "Semantic memory \(memoryCount); \(docCount) documents; \(SocialContextStore.shared.allPeople().count) people with notes."

        default:
            return "Unknown action. Use: query, recall, insights, person, link, log_encounter, encounters, save_need, needs, resolve_need, forget, or status."
        }
    }

    // MARK: - Unified query

    private func unifiedQuery(_ question: String, brain: BrainStore) -> String {
        var sections: [String] = []
        var gaps: [String] = []

        // Knowledge graph: entities mentioned in the question, their edges and encounters.
        let mentioned = brain.entityNames(mentionedIn: question)
        var graphLines: [String] = []
        for entityName in mentioned.prefix(3) {
            graphLines += brain.neighbors(of: entityName, limit: 5).map { "- \($0.sentence) [graph]" }
            if let latest = brain.encounters(for: entityName, limit: 1).first {
                graphLines.append("- \(describe(latest)) [encounter log]")
            }
        }
        if graphLines.isEmpty { gaps.append("relationships") } else {
            sections.append("RELATIONSHIPS & ENCOUNTERS:\n" + graphLines.joined(separator: "\n"))
        }

        // Semantic memory (embedding search over remembered facts). Scoped to global + the active
        // project so an unscoped chat never surfaces another persona's remembered facts.
        // With memory switched off this is skipped outright — not reported as a gap.
        let memoryOn = memoryEnabled()
        if memoryOn {
            let memoryHits = memoryStore?.semanticSearch(query: question, limit: 4, namespaces: scopedNamespaces()) ?? []
            if memoryHits.isEmpty { gaps.append("remembered facts") } else {
                let lines = memoryHits.map { "- \($0.keyName): \($0.value) [memory, \(shortDate($0.createdAt))]" }
                sections.append("REMEMBERED FACTS:\n" + lines.joined(separator: "\n"))
            }
        }

        // Where things were put: the objects the question names.
        let objectHits = ObjectNameMatcher.mentioned(in: question, items: objectStore.all(), name: \.objectName)
        if !objectHits.isEmpty {
            let lines = objectHits.prefix(4).map {
                "- \($0.objectName): \($0.locationDescription) [object, \(shortDate($0.savedAt))]"
            }
            sections.append("WHERE THINGS ARE:\n" + lines.joined(separator: "\n"))
        }

        // Documents (embedding search over ingested document chunks). Scoped to the active project
        // namespace like DocumentRAGTool, so a global chat never retrieves a project's documents.
        let passages = documentStore?.query(question, limit: 3, namespace: currentNamespace()) ?? []
        if passages.isEmpty { gaps.append("documents") } else {
            let lines = passages.map { passage -> String in
                let locator = passage.page.map { ", p.\($0)" } ?? ""
                return "- \"\(snippet(passage.text))\" [doc: \(passage.documentName)\(locator)]"
            }
            sections.append("DOCUMENTS:\n" + lines.joined(separator: "\n"))
        }

        // People notes (keyword match over social-context facts).
        let queryWords = significantWords(in: question)
        var peopleLines: [String] = []
        for personName in SocialContextStore.shared.allPeople() {
            let facts = SocialContextStore.shared.facts(for: personName)
            let nameMatches = question.lowercased().contains(personName.lowercased())
            let matchingFacts = nameMatches ? facts : facts.filter { fact in
                let lowered = fact.lowercased()
                return queryWords.contains { lowered.contains($0) }
            }
            for fact in matchingFacts.prefix(nameMatches ? 4 : 2) {
                peopleLines.append("- \(personName): \(fact) [people notes]")
            }
        }
        if peopleLines.isEmpty { gaps.append("people notes") } else {
            sections.append("PEOPLE:\n" + peopleLines.prefix(6).joined(separator: "\n"))
        }

        // Meeting summaries (keyword match over saved notes).
        let meetingNotes = SavedNotesStore.load()
        let meetingLines = meetingNotes.reversed().compactMap { note -> String? in
            guard let content = note["content"] else { return nil }
            let haystack = "\(note["title"] ?? "") \(content)".lowercased()
            guard queryWords.contains(where: { haystack.contains($0) }) else { return nil }
            return "- \(note["title"] ?? "Untitled"): \(snippet(content)) [meeting]"
        }.prefix(2)
        if meetingLines.isEmpty { gaps.append("meetings") } else {
            sections.append("MEETINGS:\n" + meetingLines.joined(separator: "\n"))
        }

        // Contextual notes (keyword + location).
        let noteHits = ContextualNoteStore.shared.search(question).prefix(2)
        if !noteHits.isEmpty {
            let lines = noteHits.map { "- \(snippet($0.content)) [note, \($0.locationName ?? "no location"), \($0.timeAgoString) ago]" }
            sections.append("CONTEXTUAL NOTES:\n" + lines.joined(separator: "\n"))
        }

        guard !sections.isEmpty else {
            guard memoryOn else {
                return "The brain has nothing on \"\(question)\" — no matching documents, people, meetings, or relationships. " +
                       Self.memoryOffNote
            }
            return "The brain has nothing on \"\(question)\" — no matching facts, documents, people, meetings, or relationships. " +
                   "Tell me things to remember, ingest documents, or add facts about people and I'll connect them."
        }

        var result = sections.joined(separator: "\n\n")
        if result.count > Self.maxResultChars {
            result = String(result.prefix(Self.maxResultChars)) + "…"
        }
        if !gaps.isEmpty {
            result += "\n\nNOT IN THE BRAIN: no matching \(gaps.joined(separator: ", ")). Answer only from the findings above; flag what's missing if relevant."
        }
        if !memoryOn { result += "\n\n" + Self.memoryOffNote }
        return result
    }

    // MARK: - Person dossier

    private func dossier(for person: String, brain: BrainStore) -> String {
        var sections: [String] = []

        let profile = SocialContextStore.shared.profile(for: person)
        if !profile.facts.isEmpty {
            sections.append("FACTS (known \(profile.timeKnownString)):\n" +
                            profile.facts.suffix(6).map { "- \($0)" }.joined(separator: "\n"))
        }

        let edges = brain.neighbors(of: person, limit: 8)
        if !edges.isEmpty {
            sections.append("RELATIONSHIPS:\n" + edges.map { "- \($0.sentence)" }.joined(separator: "\n"))
        }

        let encounters = brain.encounters(for: person, limit: 3)
        if !encounters.isEmpty {
            sections.append("RECENT ENCOUNTERS:\n" + encounters.map(describe).joined(separator: "\n"))
        }

        let openNeeds = brain.needs(for: person, openOnly: true, limit: 6)
        if !openNeeds.isEmpty {
            sections.append("OPEN FOLLOW-UPS:\n" + openNeeds.map { "- \($0.text)" }.joined(separator: "\n"))
        }

        let memoryHits = memoryEnabled()
            ? memoryStore?.semanticSearch(query: person, limit: 3, namespaces: scopedNamespaces()) ?? []
            : []
        if !memoryHits.isEmpty {
            sections.append("FROM MEMORY:\n" + memoryHits.map { "- \($0.keyName): \($0.value)" }.joined(separator: "\n"))
        }

        guard !sections.isEmpty else {
            return "The brain has nothing on \(person) yet. Add facts ('remember that \(person)…') " +
                   "or link relationships, and the dossier builds itself."
        }
        return "DOSSIER — \(person):\n\n" + sections.joined(separator: "\n\n")
    }

    // MARK: - Logging an encounter

    /// Records that the user met `person`, from what they said. The encounter log's only writer
    /// since face recognition was removed (2026-11-13): who comes from the user's words, never
    /// from a face. A place the user named is kept as said, without the phone's coordinates (they
    /// may be talking about somewhere else); without one, the phone's location is used. What the
    /// meeting was about goes through the same write gate as a follow-up (Plan LN): a note the gate
    /// declines is left out, the encounter itself is still logged, and the model hears the notice.
    private func logEncounter(args: [String: Any], brain: BrainStore) async -> String {
        guard let person = (args["person"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !person.isEmpty else {
            return "Who did you meet?"
        }
        let namedPlace = (args["place"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var note = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if note?.isEmpty == true { note = nil }

        var declinedNotice: String?
        if let text = note {
            let gate = BrainStore.needDecision(person: person, text: text)
            if !gate.isKept {
                declinedNotice = gate.spokenNotice ?? MemoryRefusalNotice.sentence(for: gate.declinedCategory ?? .health)
                note = nil
            }
        }

        let place: EncounterPlace?
        if let namedPlace, !namedPlace.isEmpty {
            place = EncounterPlace(name: namedPlace)
        } else if let currentPlace {
            place = await currentPlace()
        } else {
            place = nil
        }

        brain.logEncounter(person: person, locationName: place?.name,
                           latitude: place?.latitude, longitude: place?.longitude, context: note)
        ActivityToolReporting.title("Noted who you met")

        var reply = "Noted: you met \(person)"
        if let name = place?.name { reply += " at \(name)" }
        reply += "."
        if let declinedNotice { reply += " " + declinedNotice }
        return reply
    }

    // MARK: - Helpers

    private func describe(_ encounter: BrainStore.Encounter) -> String {
        let formatter = RelativeDateTimeFormatter()
        let when = formatter.localizedString(for: encounter.occurredAt, relativeTo: Date())
        var line = "- Saw \(encounter.person) \(when)"
        if let location = encounter.locationName { line += " at \(location)" }
        if let context = encounter.context { line += " (\(context))" }
        return line
    }

    private func significantWords(in text: String) -> [String] {
        let stopwords: Set<String> = ["what", "when", "where", "who", "how", "did", "does", "the",
                                      "about", "know", "tell", "with", "have", "this", "that", "for",
                                      "and", "was", "are", "you", "they", "from", "last", "recent"]
        return text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 && !stopwords.contains($0) }
    }

    private func snippet(_ text: String, max: Int = 160) -> String {
        let collapsed = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.count <= max ? collapsed : String(collapsed.prefix(max)) + "…"
    }

    private func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
