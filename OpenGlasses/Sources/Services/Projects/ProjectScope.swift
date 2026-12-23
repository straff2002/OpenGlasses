import Foundation

/// Pure project-scoping decisions (Plan AN). A "Project" is a `Persona` plus a
/// document namespace keyed by its id (`"global"` for the unscoped default).
enum ProjectScope {

    /// Whether the document knowledge-base tool should be advertised for a project
    /// holding `documentCount` documents — only when it actually has ≥1, so the model
    /// never offers retrieval over an empty knowledge base.
    static func shouldAdvertiseKB(documentCount: Int) -> Bool {
        documentCount > 0
    }

    /// A compact "Project Knowledge" prompt block grounding the model in the active
    /// project's documents, or `nil` when the project has none (nothing to advertise). A project
    /// that is a tour (Plan NV) adds one line naming its current stop. A tour with no documents
    /// still has that line when it has a booking today or ahead (Plan OK), without the documents
    /// tool: its bookings are typed in or come from a pass, and need no document.
    static func knowledgeHint(projectName: String, documentCount: Int, tour: TourPlan? = nil,
                              now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard shouldAdvertiseKB(documentCount: documentCount) else {
            guard let tour, TourScope.bookingsLine(plan: tour, now: now, calendar: calendar) != nil,
                  let line = TourScope.promptLine(projectName: projectName, plan: tour, hasDocuments: false,
                                                  now: now, calendar: calendar) else { return nil }
            return "# Tour\n" + line
        }
        let noun = documentCount == 1 ? "document" : "documents"
        let base = """
        # Project Knowledge
        The active project "\(projectName)" has \(documentCount) saved \(noun). When the user asks \
        about them, use the document_knowledge tool (action 'query') to retrieve passages and ground \
        your answer — cite the document, and don't answer document questions from memory.
        """
        guard let tour, let line = TourScope.promptLine(projectName: projectName, plan: tour, now: now,
                                                        calendar: calendar) else { return base }
        return base + "\n" + line
    }
}
