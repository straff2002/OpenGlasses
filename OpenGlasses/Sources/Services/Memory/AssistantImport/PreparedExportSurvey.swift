import Foundation

/// An export, read for "What's in your export" (Plan NZ P2): the memory lines P0 read, the
/// conversations, and the survey of them. Held only in the import screen's state, and gone when
/// the wearer leaves it; nothing here is written anywhere.
struct PreparedExportSurvey: Identifiable, Hashable, Sendable {
    let id = UUID()
    let kind: ExportArchiveReader.Kind
    /// The custom instructions or memory file's lines, for the about-you row; empty when none.
    let candidates: [ImportCandidate]
    /// Lines past the most one import takes.
    let leftOut: Int
    /// Why there is no about-you row, when the export has conversations but no memory to bring.
    let memoryNote: AssistantImportProblem?
    /// The conversations could not be read (too large, damaged): no suggestions, only memory.
    let conversationsUnreadable: Bool
    /// Every conversation read, for the search by title and for P3, which makes a tour or a
    /// project from the ones a suggestion names (`ExportSurvey.Suggestion.conversationIDs`).
    let conversations: [ExportConversation]
    let survey: ExportSurvey

    static func == (lhs: PreparedExportSurvey, rhs: PreparedExportSurvey) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// The screen to show for one export, or the one sentence to show instead (P1's, when it
    /// gave nothing at all). Conversations without memory, and memory without readable
    /// conversations, both reach the screen, each with a note saying what is missing.
    static func prepare(memory: Result<ExportArchiveReader.Reading, ExportArchiveReader.FailureReason>,
                        conversations: Result<ExportConversationReader.Reading, ExportArchiveReader.FailureReason>,
                        now: Date, calendar: Calendar) -> Result<PreparedExportSurvey, AssistantImportProblem> {
        let memoryReading = try? memory.get()
        let conversationReading = try? conversations.get()
        let candidates = memoryReading?.candidates ?? []
        let read = conversationReading?.conversations ?? []
        let memoryProblem = AssistantImportProblem.reading(memory)

        guard !candidates.isEmpty || !read.isEmpty else {
            // Nothing to show: said as P1 said it.
            let kind = memoryReading?.kind ?? conversationReading?.kind ?? .chatGPT
            return .failure(memoryProblem ?? .nothingFoundInExport(kind))
        }
        let survey = ExportSurvey.make(conversations: read, memory: candidates, now: now, calendar: calendar)
        PrivacyLog.transfer(.assistantImport, .surveyed, operation: PrivacyToken("trip"),
                            count: survey.trips.count, total: survey.conversationCount)
        PrivacyLog.transfer(.assistantImport, .surveyed, operation: PrivacyToken("project"),
                            count: survey.projects.count, total: survey.conversationCount)
        return .success(PreparedExportSurvey(
            kind: memoryReading?.kind ?? conversationReading?.kind ?? .chatGPT,
            candidates: candidates, leftOut: memoryReading?.leftOut ?? 0,
            memoryNote: candidates.isEmpty ? memoryProblem : nil,
            conversationsUnreadable: conversationReading == nil,
            conversations: read, survey: survey))
    }

    /// Reads the export at `url`, a zip or a folder, twice over, once for memory and once for conversations, then
    /// surveys it. Off the main thread; the caller holds any security-scoped access.
    static func read(fileAt url: URL, now: Date, calendar: Calendar) -> Result<PreparedExportSurvey, AssistantImportProblem> {
        prepare(memory: ExportArchiveReader.read(fileAt: url),
                conversations: ExportConversationReader.read(fileAt: url), now: now, calendar: calendar)
    }

    static func read(data: Data, now: Date, calendar: Calendar) -> Result<PreparedExportSurvey, AssistantImportProblem> {
        prepare(memory: ExportArchiveReader.read(data: data),
                conversations: ExportConversationReader.read(data: data), now: now, calendar: calendar)
    }
}

/// A sentence in place of the survey screen is the outcome's failure.
extension AssistantImportProblem: Error {}
