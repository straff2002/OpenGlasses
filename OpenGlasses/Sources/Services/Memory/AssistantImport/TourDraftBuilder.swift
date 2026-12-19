import Foundation

/// Drafts a tour, or a plain project, from one old conversation (Plan NZ P3), by its structure
/// alone: no model, no network, nothing written. Pure and deterministic.
///
/// **Which reply.** Only the old assistant's replies are read (decision 7); the wearer's own
/// messages never become a document. The replies are tried from the last to the first, and the
/// first that has a structure of at least `Rule.fewestStops` stops is the plan: when a plan was
/// revised, its last version wins, and the earlier versions are not brought in.
///
/// **Which lines are stops.** Lines inside a code fence never are. Tried in turn, the first that
/// gives `Rule.fewestStops` or more:
/// 1. *Markdown headings* (`#` to `######`, indented at most `Rule.headingIndent` spaces): the
///    highest level that has two or more. When two or more of those headings also carry a day
///    marker (`ExportSurvey.Heading`: "Day 2", a weekday, a date), only those are stops, and a
///    heading at that level without one ("Packing list") ends the stop before it. A heading of a
///    higher level ends a stop too.
/// 2. *Day-marker lines*: a short line (at most `ExportSurvey.Rule.headingCharacters`) indented at
///    most `Rule.headingIndent` spaces that opens with a day marker, list and emphasis marks taken
///    off ("1. Day 1: Vellastra", "**Saturday**", "2027-03-14: Kettle Bay").
/// 3. *A numbered list* at the left margin ("1. Morrowdeep"): the longest run numbered 1, 2, 3…
///    (other lines may sit between items); the first such run on a tie.
///
/// **A stop** runs from its heading line to the next heading that ends it, or to the end of the
/// reply, trimmed; that text, heading line included, is its document, as written. Its title is the
/// heading line with heading, list and emphasis marks taken off, and with a date that opens it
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
                      calendar: Calendar) -> TourDraft {
        let anchor = (conversation.created ?? conversation.turns.compactMap(\.time).min())
            .map { calendar.startOfDay(for: $0) }
        let replies = conversation.turns.indices.filter {
            conversation.turns[$0].role == .assistant && !trimmed(conversation.turns[$0].text).isEmpty
        }

        for turnIndex in replies.reversed() {
            let turn = conversation.turns[turnIndex]
            guard let structure = structure(of: turn.text, anchor: anchor, calendar: calendar) else { continue }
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
        let oldestFirst = conversations.sorted { a, b in
            switch (a.lastActivity, b.lastActivity) {
            case let (a?, b?) where a != b: return a < b
            case (nil, .some): return true
            default: return a.id < b.id
            }
        }
        let name = safeTitle(first.title, fallback: projectFallbackName)
        let documents = oldestFirst.compactMap { conversation -> TourDraft.Document? in
            let text = conversation.turns.filter { $0.role == .assistant }.map { trimmed($0.text) }
                .filter { !$0.isEmpty }.joined(separator: "\n\n")
            guard !text.isEmpty else { return nil }
            return TourDraft.Document(name: safeTitle(conversation.title, fallback: name), text: text)
        }
        return TourDraft(name: name, source: source,
                         plannedOn: conversations.compactMap(\.lastActivity).max(),
                         method: .plain, stops: [], documents: documents, mayAskModel: false,
                         conversationIDs: conversations.map(\.id))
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

    /// One reply's stops, or nil when it has fewer than `Rule.fewestStops`.
    static func structure(of text: String, anchor: Date?, calendar: Calendar) -> Structure? {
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
        if let level = Set(markdown.map(\.level)).sorted().first(where: { level in
            markdown.filter { $0.level == level }.count >= Rule.fewestStops
        }) {
            let atLevel = markdown.filter { $0.level == level }.map(\.line)
            let higher = markdown.filter { $0.level < level }.map(\.line)
            let dayHeadings = atLevel.filter { dayLines.contains($0) }
            if dayHeadings.count >= Rule.fewestStops {
                stopLines = dayHeadings
                breakLines = atLevel.filter { !dayLines.contains($0) } + higher
            } else {
                stopLines = atLevel
                breakLines = higher
            }
        } else if dayLines.count >= Rule.fewestStops {
            stopLines = dayLines
        } else {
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
        text = text.trimmingCharacters(in: .whitespaces)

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
