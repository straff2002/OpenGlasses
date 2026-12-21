import Foundation

/// A tour or a project, drafted from one old conversation, or from several about one trip or with
/// one title (Plan NZ P3), before the wearer makes it.
///
/// Held in the review screen's state only: nothing here is written until "Make this tour" (or
/// "Make this project"), which turns the draft into a `ProjectBundle` (`TourDraftMaker`) and hands
/// it to the existing project import. Every stop's text is a span of the old assistant's replies,
/// copied as written (decision 7); none of it is ever a memory fact or an instruction.
struct TourDraft: Equatable, Sendable {

    /// What the draft becomes: a tour when it has a stop, else a plain project.
    enum Kind: String, Sendable {
        case tour, project
    }

    /// How the stops were found, for the log and the screen.
    enum Method: String, Sendable {
        /// The conversation's own structure (`TourDraftBuilder`), no model.
        case structure
        /// The wearer's model pointed at spans of the text sent (`TourDraftModelFallback`).
        case model
        /// No stops: a plain project.
        case plain
    }

    /// Where a piece of text sits in the conversation: the turn (`ExportConversation.turns`
    /// index) and the characters `start..<end` of that turn's text, counted in `Character`s.
    struct Span: Equatable, Hashable, Sendable {
        let turn: Int
        let start: Int
        let end: Int
    }

    struct Stop: Equatable, Identifiable, Sendable {
        let id: UUID
        var title: String
        var date: Date?
        /// The stop's document: the spans' text, as written, joined by a blank line.
        var text: String
        var spans: [Span]

        init(id: UUID = UUID(), title: String, date: Date? = nil, text: String, spans: [Span]) {
            self.id = id
            self.title = title
            self.date = date
            self.text = text
            self.spans = spans
        }
    }

    /// A document that belongs to no stop: for a tour, what the plan's reply said before its
    /// first stop and what the old assistant said after it, and each other conversation about the same
    /// trip, whole; for a project, the replies.
    struct Document: Equatable, Sendable {
        var name: String
        var text: String
        /// When it was written, for its first line, when it is not from the plan's conversation;
        /// nil means the draft's `plannedOn`.
        var writtenOn: Date?
    }

    /// The project's name, from the conversation's title, or the place several are about (or a stand-in, `TourDraftBuilder`).
    var name: String
    /// Whose export the conversation came from, for each document's first line.
    let source: ExportArchiveReader.Kind
    /// When the plan was written: the plan's reply, else the conversation. The documents' first
    /// line and a tour's prompt line say it.
    let plannedOn: Date?
    var method: Method
    var stops: [Stop]
    var documents: [Document]
    /// Whether "Work it out with…" may be offered: structure found fewer than two stops in a
    /// single conversation that has replies. Set by the builder; a draft the model has answered
    /// keeps it false.
    var mayAskModel: Bool
    /// The conversations it was drafted from (`ExportConversation.id`).
    let conversationIDs: [Int]

    var kind: Kind { stops.isEmpty ? .project : .tour }

    /// Whether "Make" has anything to make: a stop, or a document with text.
    var canMake: Bool {
        !stops.isEmpty || documents.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: - The wearer's edits (pure)

    /// Renames the project, kept as typed (a field sets it on every keystroke, so a space between
    /// words must survive) on one line. Trimmed when it is made: `madeName`.
    mutating func rename(to name: String) {
        self.name = Self.oneLine(name)
    }

    /// Renames a stop, kept as typed on one line; trimmed when it is made: `madeTitle(of:)`. The
    /// wearer's own words are theirs: no instruction check replaces them.
    mutating func renameStop(_ id: UUID, to title: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].title = Self.oneLine(title)
    }

    /// The name the made tour or project carries: the name trimmed, or when the wearer left it
    /// blank, "Imported tour" or "Imported project".
    var madeName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty else { return trimmed }
        return kind == .tour ? TourDraftBuilder.tourFallbackName : TourDraftBuilder.projectFallbackName
    }

    /// The title a made stop carries: its title trimmed, or when left blank, "Stop N".
    func madeTitle(of index: Int) -> String {
        guard stops.indices.contains(index) else { return TourPlan.defaultStopTitle(position: index + 1) }
        let trimmed = stops[index].title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? TourPlan.defaultStopTitle(position: index + 1) : trimmed
    }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
    }

    mutating func moveStops(fromOffsets source: IndexSet, toOffset destination: Int) {
        // `Array.move(fromOffsets:toOffset:)` is SwiftUI's; this is the same rule in Foundation.
        let moving = source.sorted().filter { stops.indices.contains($0) }
        guard !moving.isEmpty else { return }
        let moved = moving.map { stops[$0] }
        let before = moving.filter { $0 < destination }.count
        for index in moving.reversed() { stops.remove(at: index) }
        let target = min(max(destination - before, 0), stops.count)
        stops.insert(contentsOf: moved, at: target)
    }

    /// Moves a stop one place up (-1) or down (1), held at the ends.
    mutating func moveStop(_ id: UUID, by delta: Int) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + delta, 0), stops.count - 1)
        guard target != index else { return }
        let stop = stops.remove(at: index)
        stops.insert(stop, at: target)
    }

    /// Merges a stop with the one after it: one stop with the first's title, the first date
    /// either has, and both texts in order. The last stop has nothing to merge with.
    mutating func mergeWithNext(_ id: UUID) {
        guard let index = stops.firstIndex(where: { $0.id == id }), index + 1 < stops.count else { return }
        let next = stops.remove(at: index + 1)
        stops[index].text = [stops[index].text, next.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        stops[index].spans += next.spans
        if stops[index].date == nil { stops[index].date = next.date }
    }

    /// Drops a stop and its text. The other stops and documents stay.
    mutating func removeStop(_ id: UUID) {
        stops.removeAll { $0.id == id }
    }

    /// Whether a stop has one after it to merge with.
    func canMergeWithNext(_ id: UUID) -> Bool {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return false }
        return index + 1 < stops.count
    }
}
