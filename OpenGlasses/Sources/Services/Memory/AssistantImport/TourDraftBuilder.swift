import Foundation

/// Drafts a tour, or a plain project, from one old conversation, or from the several about one
/// trip (Plan NZ P3), by structure alone: no model, no network, nothing written. Pure and
/// deterministic.
///
/// **Which reply.** Only the old assistant's replies are read (decision 7); the wearer's own
/// messages never become a document. The replies are tried from the last to the first, and the
/// first that has a structure of at least `Rule.fewestStops` stops is the plan: when a plan was
/// revised, its last version wins, and the earlier versions are not brought in.
///
/// **Which lines are stops.** Lines inside a code fence never are. Tried in turn, the first that
/// gives `Rule.fewestStops` or more:
/// 1. *Day headings*: Markdown headings (`#` to `######`, indented at most `Rule.headingIndent`
///    spaces) that carry a day marker (`ExportSurvey.Heading`: "Day 2", "Night 3", a weekday, a
///    date), at the highest level that has two or more of them. A heading at that level without
///    one ("Packing list") ends the stop before it, and so does any heading of a higher level.
/// 2. *Day-marker lines*: a short line (at most `ExportSurvey.Rule.headingCharacters`) indented at
///    most `Rule.headingIndent` spaces that opens with a day marker, list and emphasis marks taken
///    off ("1. Day 1: Vellastra", "**Saturday**", "2027-03-14: Kettle Bay"). When a Markdown
///    heading comes before the first day ("# Five nights"), a later heading of its level or higher
///    ("# Booking") ends the stop before it; a lower one ("## Morning") stays inside the day.
/// 3. *Markdown headings* without day markers: the highest level that has two or more; a heading
///    of a higher level ends a stop.
/// 4. *A numbered list* at the left margin ("1. Morrowdeep"): the longest run numbered 1, 2, 3…
///    (other lines may sit between items); the first such run on a tie.
///
/// **A trip's stops are days.** For a trip (`draft(trip:to:)`) only the first two are tried: a
/// trip planned without days or nights gives no stops. Its section headings would otherwise become
/// stops ("Quick practicals first", "Suggested next steps", "Questions for you"), and so would
/// the sections of a conversation that only mentioned the trip, such as one about expenses.
///
/// **A stop** runs from its heading line to the next heading that ends it, or to the end of the
/// reply, trimmed; that text, heading line included, is its document, as written. Its title is the
/// heading line with heading, list and emphasis marks and any emoji it opens with taken off, and with a date that opens it
/// taken off as well when something follows. Its date is the first date written in the heading
/// line (ISO, or a day and a month name, `ExportSurvey.writtenDates`), its year from the line or the
/// first that puts it on or after the day the conversation began. "Day 2" and a numeric "14/3"
/// give no date: the wearer sets one in the tour if they want today's stop chosen for them.
///
/// **What else is kept.** What the plan's reply says before its first stop, the sections that are
/// not stops, and every reply after the plan go into one document of the project that belongs to
/// no stop ("Notes from the conversation"). Replies before the plan are left out.
///
/// **No structure.** Fewer than `Rule.fewestStops` stops makes a plain project with one document,
/// the conversation's replies in order; the screen may then offer the model (`mayAskModel`).
/// A project suggestion of several conversations makes a plain project with one document each.
///
/// **Several conversations about one trip** make one tour, named after the place. Its stops, and
/// the notes beside them, come from one of them only, the one with the best plan
/// (`bestPlanFirst`), by the rules above; stops from two conversations are never mixed. Each of the
/// others is kept whole as a document of its own (all its replies, in order), named by its title
/// and dated by itself. When none has stops it is a plain project with one document each. The
/// model is never offered for several: it is asked about one conversation, which a search by title
/// still opens alone.
///
/// **Titles are data too.** A title (the conversation's or a heading's) is one line, cut to
/// `Rule.titleCharacters`, and replaced by a stand-in ("Stop 2", "Imported tour") when it reads
/// as an instruction to the assistant (`MemoryInstructionCheck`), because a tour's name and its
/// stops' titles reach the prompt in its tour line. Text in the documents reaches a prompt only as
/// `document_knowledge` passages, which the prompt marks as untrusted data.
enum TourDraftBuilder {

    enum Rule {
        static let fewestStops = 2
        static let titleCharacters = 80
        /// Spaces a heading may be indented by and still be a heading.
        static let headingIndent = 3
    }

    // MARK: - Entry points

    /// The draft for one conversation.
    static func draft(_ conversation: ExportConversation, source: ExportArchiveReader.Kind,
                      calendar: Calendar, byDay: Bool = false) -> TourDraft {
        let replies = replies(in: conversation)
        if let (turnIndex, structure) = plan(in: conversation, calendar: calendar, byDay: byDay) {
            let turn = conversation.turns[turnIndex]
            let chars = Array(turn.text)
            var stops: [TourDraft.Stop] = []
            var notes: [String] = []
            if let intro = structure.intro { notes.append(String(chars[intro.start..<intro.end])) }
            for section in structure.sections {
                let text = String(chars[section.start..<section.end])
                if section.isStop {
                    stops.append(TourDraft.Stop(
                        title: section.title.isEmpty ? TourPlan.defaultStopTitle(position: stops.count + 1) : section.title,
                        date: section.date, text: text,
                        spans: [TourDraft.Span(turn: turnIndex, start: section.start, end: section.end)]))
                } else {
                    notes.append(text)
                }
            }
            for later in replies where later > turnIndex {
                notes.append(trimmed(conversation.turns[later].text))
            }
            var documents: [TourDraft.Document] = []
            if !notes.isEmpty {
                documents.append(TourDraft.Document(name: notesName, text: notes.joined(separator: "\n\n")))
            }
            return TourDraft(name: safeTitle(conversation.title, fallback: tourFallbackName),
                             source: source, plannedOn: turn.time ?? conversation.created ?? conversation.lastActivity,
                             method: .structure, stops: stops, documents: documents,
                             mayAskModel: false, conversationIDs: [conversation.id])
        }

        // No structure: a plain project, the replies in order.
        let name = safeTitle(conversation.title, fallback: projectFallbackName)
        let text = replies.map { trimmed(conversation.turns[$0].text) }.joined(separator: "\n\n")
        return TourDraft(name: name, source: source,
                         plannedOn: replies.last.flatMap { conversation.turns[$0].time } ?? conversation.lastActivity,
                         method: .plain, stops: [],
                         documents: text.isEmpty ? [] : [TourDraft.Document(name: name, text: text)],
                         mayAskModel: !replies.isEmpty, conversationIDs: [conversation.id])
    }

    /// The draft for a suggestion's conversations: one conversation is drafted on its structure;
    /// several (a project of conversations that share a title) make a plain project with one
    /// document each, oldest first, named after the first given (the newest).
    static func draft(_ conversations: [ExportConversation], source: ExportArchiveReader.Kind,
                      calendar: Calendar) -> TourDraft? {
        guard let first = conversations.first else { return nil }
        guard conversations.count > 1 else { return draft(first, source: source, calendar: calendar) }
        let name = safeTitle(first.title, fallback: projectFallbackName)
        let documents = oldestFirst(conversations).compactMap { wholeDocument($0, fallbackName: name) }
        return TourDraft(name: name, source: source,
                         plannedOn: conversations.compactMap(\.lastActivity).max(),
                         method: .plain, stops: [], documents: documents, mayAskModel: false,
                         conversationIDs: conversations.map(\.id))
    }

    /// The draft for a trip: one conversation, or several about one trip to `destination`, its
    /// stops days only; see the type's notes.
    static func draft(trip conversations: [ExportConversation], to destination: String?,
                      source: ExportArchiveReader.Kind, calendar: Calendar) -> TourDraft? {
        let ordered = bestPlanFirst(conversations, calendar: calendar, byDay: true)
        guard let best = ordered.first else { return nil }
        let tour = draft(best, source: source, calendar: calendar, byDay: true)
        guard ordered.count > 1 else { return tour }

        let hasStops = !tour.stops.isEmpty
        let name = safeTitle(destination ?? best.title, fallback: hasStops ? tourFallbackName : projectFallbackName)
        let whole = wholeDocuments(hasStops ? Array(ordered.dropFirst()) : ordered, fallbackName: name).map(\.document)
        return TourDraft(name: name, source: source,
                         plannedOn: hasStops ? tour.plannedOn : ordered.compactMap(\.lastActivity).max(),
                         method: hasStops ? .structure : .plain, stops: tour.stops,
                         documents: (hasStops ? tour.documents : []) + whole,
                         mayAskModel: false, conversationIDs: ordered.map(\.id))
    }

    /// Conversations about one trip with the best plan first: a plan set out by day (at least
    /// `Rule.fewestStops` stops that open with a day marker) before a plan that is not, such as a
    /// numbered list of restaurants; then the most stops; then the newest last activity; then
    /// place in the export. The order given makes no difference.
    static func bestPlanFirst(_ conversations: [ExportConversation], calendar: Calendar,
                              byDay: Bool = false) -> [ExportConversation] {
        guard conversations.count > 1 else { return conversations }
        let ranked = conversations.map { conversation -> (conversation: ExportConversation, byDay: Bool, stops: Int) in
            guard let (turn, structure) = plan(in: conversation, calendar: calendar, byDay: byDay) else {
                return (conversation, false, 0)
            }
            let chars = Array(conversation.turns[turn].text)
            let stops = structure.sections.filter(\.isStop)
            let days = stops.filter { stop in
                let heading = chars[stop.start..<stop.end].prefix { !$0.isNewline }
                return ExportSurvey.Heading(String(heading)) != nil
            }
            return (conversation, days.count >= Rule.fewestStops, stops.count)
        }
        return ranked.sorted { a, b in
            if a.byDay != b.byDay { return a.byDay }
            if a.stops != b.stops { return a.stops > b.stops }
            switch (a.conversation.lastActivity, b.conversation.lastActivity) {
            case let (a?, b?) where a != b: return a > b
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.conversation.id < b.conversation.id
            }
        }.map(\.conversation)
    }

    /// The turns that are replies with text.
    private static func replies(in conversation: ExportConversation) -> [Int] {
        conversation.turns.indices.filter {
            conversation.turns[$0].role == .assistant && !trimmed(conversation.turns[$0].text).isEmpty
        }
    }

    /// The plan of one conversation: the last reply that has a structure, and the structure.
    private static func plan(in conversation: ExportConversation, calendar: Calendar,
                             byDay: Bool) -> (turn: Int, structure: Structure)? {
        let anchor = (conversation.created ?? conversation.turns.compactMap(\.time).min())
            .map { calendar.startOfDay(for: $0) }
        for turn in replies(in: conversation).reversed() {
            if let structure = structure(of: conversation.turns[turn].text, anchor: anchor, calendar: calendar,
                                         byDay: byDay) {
                return (turn, structure)
            }
        }
        return nil
    }

    private static func oldestFirst(_ conversations: [ExportConversation]) -> [ExportConversation] {
        conversations.sorted { a, b in
            switch (a.lastActivity, b.lastActivity) {
            case let (a?, b?) where a != b: return a < b
            case (nil, .some): return true
            case (.some, nil): return false
            default: return a.id < b.id
            }
        }
    }

    /// Each conversation's replies as one document named by its title, oldest first, dated by its
    /// last reply: the other conversations of a trip, and every conversation a join adds without
    /// using its days (Plan NZ P6). A conversation without replies gives none.
    static func wholeDocuments(_ conversations: [ExportConversation],
                               fallbackName: String) -> [(conversationID: Int, document: TourDraft.Document)] {
        oldestFirst(conversations).compactMap { conversation in
            guard var document = wholeDocument(conversation, fallbackName: fallbackName) else { return nil }
            document.writtenOn = replies(in: conversation).last.flatMap { conversation.turns[$0].time }
                ?? conversation.lastActivity
            return (conversation.id, document)
        }
    }

    /// A conversation's replies, in order, as one document named by its title; nil without any.
    private static func wholeDocument(_ conversation: ExportConversation, fallbackName: String) -> TourDraft.Document? {
        let text = replies(in: conversation).map { trimmed(conversation.turns[$0].text) }.joined(separator: "\n\n")
        guard !text.isEmpty else { return nil }
        return TourDraft.Document(name: safeTitle(conversation.title, fallback: fallbackName), text: text)
    }

    // MARK: - Structure

    struct Section: Equatable {
        /// `Character` offsets into the reply, trimmed of surrounding blank space.
        let start: Int
        let end: Int
        let title: String
        let date: Date?
        let isStop: Bool
    }

    struct Structure: Equatable {
        /// What comes before the first heading, when there is anything.
        let intro: (start: Int, end: Int)?
        let sections: [Section]

        static func == (lhs: Structure, rhs: Structure) -> Bool {
            lhs.intro?.start == rhs.intro?.start && lhs.intro?.end == rhs.intro?.end && lhs.sections == rhs.sections
        }
    }

    /// One reply's stops, or nil when it has fewer than `Rule.fewestStops`. With `byDay`, only
    /// days are stops (rules 1 and 2 of the type's notes).
    static func structure(of text: String, anchor: Date?, calendar: Calendar, byDay: Bool = false) -> Structure? {
        let chars = Array(text)
        let lines = self.lines(chars)

        // Every heading candidate, outside code fences.
        var markdown: [(line: Int, level: Int)] = []
        var dayLines: [Int] = []
        var numbered: [(line: Int, number: Int)] = []
        var inFence = false
        for (index, line) in lines.enumerated() {
            let raw = String(chars[line.start..<line.end])
            let content = raw.drop { $0 == " " || $0 == "\t" }
            if content.hasPrefix("```") || content.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            guard !inFence else { continue }
            let indent = indentWidth(raw)
            if indent <= Rule.headingIndent, let level = markdownLevel(content) {
                markdown.append((index, level))
            }
            if indent <= Rule.headingIndent, ExportSurvey.Heading(raw) != nil {
                dayLines.append(index)
            }
            if indent == 0, let number = listNumber(content) {
                numbered.append((index, number))
            }
        }

        // The stops, and the other lines that end a stop.
        var stopLines: [Int] = []
        var breakLines: [Int] = []
        let levels = Set(markdown.map(\.level)).sorted()
        func headings(atLevel level: Int) -> [Int] { markdown.filter { $0.level == level }.map(\.line) }
        func higher(than level: Int) -> [Int] { markdown.filter { $0.level < level }.map(\.line) }
        if let level = levels.first(where: { headings(atLevel: $0).filter(dayLines.contains).count >= Rule.fewestStops }) {
            // 1. Day headings.
            stopLines = headings(atLevel: level).filter(dayLines.contains)
            breakLines = headings(atLevel: level).filter { !dayLines.contains($0) } + higher(than: level)
        } else if dayLines.count >= Rule.fewestStops {
            // 2. Day-marker lines; a heading as high as the one they sit under ends one.
            stopLines = dayLines
            if let first = dayLines.first, let under = markdown.last(where: { $0.line < first }) {
                breakLines = markdown.filter { $0.level <= under.level && !dayLines.contains($0.line) }.map(\.line)
            }
        } else if !byDay, let level = levels.first(where: { headings(atLevel: $0).count >= Rule.fewestStops }) {
            // 3. Headings without days.
            stopLines = headings(atLevel: level)
            breakLines = higher(than: level)
        } else if !byDay {
            // 4. A numbered list.
            stopLines = longestNumberedRun(numbered)
        }
        guard stopLines.count >= Rule.fewestStops else { return nil }

        let stopSet = Set(stopLines)
        let boundaries = Set(stopLines + breakLines).sorted()
        var sections: [Section] = []
        for (position, lineIndex) in boundaries.enumerated() {
            let start = lines[lineIndex].start
            let end = position + 1 < boundaries.count ? lines[boundaries[position + 1]].start : chars.count
            guard let span = trimmedSpan(chars, start, end) else { continue }
            let heading = String(chars[lines[lineIndex].start..<lines[lineIndex].end])
            let (title, date) = stopTitle(heading, anchor: anchor, calendar: calendar)
            sections.append(Section(start: span.start, end: span.end, title: title, date: date,
                                    isStop: stopSet.contains(lineIndex)))
        }
        guard sections.filter(\.isStop).count >= Rule.fewestStops else { return nil }
        let intro = boundaries.first.flatMap { trimmedSpan(chars, 0, lines[$0].start) }
        return Structure(intro: intro, sections: sections)
    }

    /// The reply's lines as `Character` offsets, each without its line break.
    private static func lines(_ chars: [Character]) -> [(start: Int, end: Int)] {
        var result: [(Int, Int)] = []
        var start = 0
        for (index, char) in chars.enumerated() where char.isNewline {
            result.append((start, index))
            start = index + 1
        }
        result.append((start, chars.count))
        return result
    }

    private static func indentWidth(_ line: String) -> Int {
        var width = 0
        for char in line {
            if char == " " { width += 1 } else if char == "\t" { width += 4 } else { break }
        }
        return width
    }

    private static let markdownHeading = SurveyPattern(#"^(#{1,6})[ \t]+\S"#)
    private static let numberedItem = SurveyPattern(#"^(\d{1,2})[.)][ \t]+\S"#)

    private static func markdownLevel(_ content: Substring) -> Int? {
        markdownHeading.firstMatch(in: String(content))?.groups.first?.count
    }

    private static func listNumber(_ content: Substring) -> Int? {
        numberedItem.firstMatch(in: String(content)).flatMap { $0.groups.first }.flatMap { Int($0) }
    }

    /// The longest run of list items numbered 1, 2, 3…; the first on a tie.
    private static func longestNumberedRun(_ items: [(line: Int, number: Int)]) -> [Int] {
        var best: [Int] = []
        var current: [Int] = []
        var expected = 1
        for item in items {
            if item.number == expected {
                current.append(item.line)
                expected += 1
            } else if item.number == 1 {
                if current.count > best.count { best = current }
                current = [item.line]
                expected = 2
            }
        }
        if current.count > best.count { best = current }
        return best
    }

    private static func trimmedSpan(_ chars: [Character], _ start: Int, _ end: Int) -> (start: Int, end: Int)? {
        var lower = start
        var upper = end
        while lower < upper, chars[lower].isWhitespace { lower += 1 }
        while upper > lower, chars[upper - 1].isWhitespace { upper -= 1 }
        return lower < upper ? (lower, upper) : nil
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Titles and dates

    private static let headingMarks = SurveyPattern(#"^[ \t]*(?:#{1,6}[ \t]+|[-•>|][ \t]*|\d{1,2}[.)][ \t]+)*"#)
    private static let closingHashes = SurveyPattern(#"[ \t]+#+[ \t]*$"#)
    private static let leadingDate = SurveyPattern(
        #"^(?:\d{4}-\d{1,2}-\d{1,2}|\d{1,2}(?:st|nd|rd|th)?\s+(?:\#(ExportSurvey.Patterns.monthNames))(?:,?\s+\d{4})?|(?:\#(ExportSurvey.Patterns.monthNames))\s+\d{1,2}(?:st|nd|rd|th)?(?:,?\s+\d{4})?)\b[\s:\-–—,.)]*"#,
        caseInsensitive: true)

    /// A stop's title and date from its heading line.
    static func stopTitle(_ heading: String, anchor: Date?, calendar: Calendar) -> (title: String, date: Date?) {
        var text = heading.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "*", with: "")
        if let marks = headingMarks.firstRange(in: text) { text.removeSubrange(marks) }
        if let closing = closingHashes.firstRange(in: text) { text.removeSubrange(closing) }
        text = ExportSurvey.withoutLeadingEmoji(text.trimmingCharacters(in: .whitespaces))

        let date = ExportSurvey.writtenDates(in: text).lazy
            .compactMap { ExportSurvey.resolve($0, anchor: anchor, calendar: calendar) }.first
        if let opening = leadingDate.firstRange(in: text) {
            let rest = String(text[opening.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { text = rest }
        }
        return (safeTitle(text, fallback: ""), date)
    }

    /// A title as one line of at most `Rule.titleCharacters`, or `fallback` when it is empty or
    /// reads as an instruction to the assistant.
    static func safeTitle(_ title: String, fallback: String) -> String {
        let oneLine = title.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !oneLine.isEmpty,
              !MemoryInstructionCheck.weakensSafeguards(oneLine),
              !MemoryInstructionCheck.isInstructionShaped(oneLine) else { return fallback }
        guard oneLine.count > Rule.titleCharacters else { return oneLine }
        let cut = oneLine.prefix(Rule.titleCharacters)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return String(atWord).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }

    // MARK: - Stand-in names

    static var tourFallbackName: String {
        String(localized: "Imported tour",
               comment: "A tour made from an old conversation with another assistant: its name when the conversation had no usable title.")
    }

    static var projectFallbackName: String {
        String(localized: "Imported project",
               comment: "A project made from an old conversation with another assistant: its name when the conversation had no usable title.")
    }

    static var notesName: String {
        String(localized: "Notes from the conversation",
               comment: "A tour made from an old conversation: the name of the document holding what the old assistant said before the first stop and after the plan.")
    }
}
