import Foundation

/// Supplies the active project's "Project Knowledge" prompt block to the system-
/// instruction builders (Plan AN), mirroring `FieldSessionService.shared.promptContext()`.
/// `@MainActor` to match the UI-tier stores it reads (`DocumentStore`) and the
/// builders that call it (`LLMService`, `GeminiLiveSessionManager`).
@MainActor
final class ProjectContextService {
    static let shared = ProjectContextService()

    /// Configured once by `AppState`.
    weak var documentStore: DocumentStore?
    /// Resolves the active project's namespace id and display name.
    var activeProjectId: (() -> String?)?
    var activeProjectName: (() -> String?)?
    /// The active project's tour (Plan NV), if it is one.
    var activeTour: (() -> TourPlan?)?

    /// A usable tour is the active project (Plan OL P0): a turn then declares the travel tools in
    /// its core set (`ToolExposureCore.travel`) and offers an on-device model the tour's own tools
    /// (`LLMService.localToolNames`). The same closure the prompt's tour line reads, so the tools and
    /// the line never disagree; a signed tour past its use (`TourLock`) counts as none.
    var tourActive: Bool { activeTour?() != nil }

    private init() {}

    func configure(documentStore: DocumentStore,
                   activeProjectId: @escaping () -> String?,
                   activeProjectName: @escaping () -> String?,
                   activeTour: @escaping () -> TourPlan? = { nil }) {
        self.documentStore = documentStore
        self.activeProjectId = activeProjectId
        self.activeProjectName = activeProjectName
        self.activeTour = activeTour
    }

    /// The "Project Knowledge" block for injection, or `nil` when the active project
    /// has no documents (so the knowledge base isn't advertised over an empty scope) and is not a
    /// tour with a booking today or ahead.
    func promptContext() -> String? {
        guard let store = documentStore else { return nil }
        let namespace = activeProjectId?() ?? "global"
        let count = store.documentCount(namespace: namespace)
        let name = activeProjectName?() ?? "Global"
        return ProjectScope.knowledgeHint(projectName: name, documentCount: count, tour: activeTour?())
    }
}
