import SwiftUI

/// "What's in your export" (Plan NZ P2): where an export lands. The counts, the lines about
/// the wearer (opening P1's review, unchanged from there), the trips and projects the survey
/// noticed, and a search by title over every conversation for one it missed.
///
/// Trip and project rows say what was noticed, and a swipe takes one off the list
/// (`ShownSuggestions`; nothing is deleted, and one button puts them back). With a place to make projects
/// (`AssistantImportSession.projectMaker`), each of them, and each title search result, opens P3's
/// review of a tour or a project made from it (`TourDraftReviewView`), from
/// `ExportSurvey.Suggestion.conversationIDs`, which name conversations in
/// `PreparedExportSurvey.conversations`. Nothing on this screen is written anywhere; the
/// conversations are dropped with it.
///
/// A trip row that is already a tour says so (Plan NZ P6, `TourJoin.status`): how many of its
/// conversations it would add, or, when the tour holds them all, that it is in your tours, and
/// then it opens that tour rather than the review.
struct ExportSurveyView: View {
    let prepared: PreparedExportSurvey
    let session: AssistantImportSession
    /// After the review's "Back to Memory": the import's id when it wrote something, else nil.
    let onFinished: (String?) -> Void

    @State private var availability: AssistantImportAvailability = .available
    @State private var query = ""
    /// The survey less what was swiped away; kept only while this screen is open.
    @State private var shown: ShownSuggestions
    @State private var reviewing: PreparedAssistantImport?
    /// Set by the review's "Back to Memory", acted on once the sheet has gone.
    @State private var leaving: LeavingImport?
    /// The tours already here, read again each time this screen shows (after a tour is made or
    /// joined), for each trip row's status.
    @State private var tours: [Persona] = []

    private struct LeavingImport { let importID: String? }

    init(prepared: PreparedExportSurvey, session: AssistantImportSession, onFinished: @escaping (String?) -> Void) {
        self.prepared = prepared
        self.session = session
        self.onFinished = onFinished
        _shown = State(initialValue: ShownSuggestions(prepared.survey))
    }

    var body: some View {
        Form {
            if let refusal = availability.refusal {
                Section {
                    OGNotice(text: refusal.sentence, systemImage: "hand.raised")
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .accessibilityIdentifier("exportSurvey.refusal")
                }
            } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                searchResults
            } else {
                SearchHelpLine("Search old conversations by title", query: query)
                summarySection
                memorySection
                suggestionSection(shown.trips, header: Text("Trips"),
                                  footer: Text("Conversations that read like a trip plan. Swipe one to take it off this list. Nothing is deleted."),
                                  identifier: "exportSurvey.trip")
                suggestionSection(shown.projects, header: Text("Projects"),
                                  footer: Text("Conversations you kept coming back to. Swipe one to take it off this list. Nothing is deleted."),
                                  identifier: "exportSurvey.project")
                removedSection
            }
        }
        .navigationTitle("What's in your export")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
        .ogFormStyle()
        .onAppear {
            availability = session.availability()
            tours = session.projectMaker?.tours?.personas() ?? []
        }
        .sheet(item: $reviewing, onDismiss: finishIfLeaving) { reviewing in
            AssistantImportReviewSheet(prepared: reviewing, session: session) { importID in
                leaving = LeavingImport(importID: importID)
                self.reviewing = nil
            }
        }
    }

    // MARK: - Sections

    private var summarySection: some View {
        Section {
            Text(verbatim: ExportSurveyWording.summary(shown))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exportSurvey.summary")
            if let note = prepared.memoryNote {
                Text(verbatim: ExportSurveyWording.memoryNote(note))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportSurvey.note")
            }
            if prepared.conversationsUnreadable {
                Text(verbatim: ExportSurveyWording.conversationsUnreadable)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportSurvey.note")
            }
        } footer: {
            if session.projectMaker != nil {
                Text("Read on this iPhone, and nothing is sent unless you ask your AI model to find a tour's stops in one conversation. The old conversations aren't kept, except the replies you make into a tour or a project.")
            } else {
                Text("Read on this iPhone, and nothing is sent. The old conversations are only read to make these suggestions, and aren't kept.")
            }
        }
    }

    @ViewBuilder
    private var memorySection: some View {
        if !prepared.candidates.isEmpty {
            Section {
                Button {
                    review()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        // Text alone: with an icon beside it, the audit reported the wrapped
                        // label as clipped at the largest text size, though it was drawn in full.
                        Text("Review what it knew about you")
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: ExportSurveyWording.linesToReview(prepared.candidates.count))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the review, where you choose each fact.")
                .accessibilityIdentifier("exportSurvey.aboutYou")
            } header: {
                Text("About you")
            } footer: {
                Text("Nothing is kept until you choose.")
            }
        }
    }

    @ViewBuilder
    private func suggestionSection(_ suggestions: [ExportSurvey.Suggestion], header: Text, footer: Text,
                                   identifier: String) -> some View {
        if !suggestions.isEmpty {
            Section {
                ForEach(suggestions) { suggestion in
                    let status = tourStatus(suggestion)
                    opening(suggestion.conversationIDs, isTrip: suggestion.kind == .trip, tripTo: suggestion.destination,
                            destinationKey: suggestion.destinationKey, status: status, identifier: identifier) {
                        row(title: suggestion.title,
                            dateLine: ExportSurveyWording.dateLine(suggestion.date,
                                                                   timing: ExportSurveyWording.timing(suggestion)),
                            detail: ExportSurveyWording.detail(suggestion),
                            status: status.map(TourJoinWording.rowStatus))
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            shown.remove(suggestion)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            } header: {
                header
            } footer: {
                footer
            }
        }
    }

    /// Puts back every trip and project swiped away; here only when there is one.
    @ViewBuilder
    private var removedSection: some View {
        if shown.removedCount > 0 {
            Section {
                Button {
                    withAnimation { shown.restoreAll() }
                } label: {
                    Text(verbatim: ExportSurveyWording.showRemoved(shown.removedCount))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("exportSurvey.showRemoved")
            }
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let found = ExportSurvey.search(query, in: prepared.conversations)
        Section {
            if found.isEmpty {
                Text("No old conversation has that in its title.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportSurvey.noResults")
            }
            ForEach(found.prefix(ExportSurveyWording.resultLimit)) { conversation in
                opening([conversation.id], identifier: "exportSurvey.result") {
                    row(title: conversation.title,
                        dateLine: ExportSurveyWording.dateLine(conversation.lastActivity, timing: nil),
                        detail: nil)
                }
            }
            if found.count > ExportSurveyWording.resultLimit {
                Text(verbatim: ExportSurveyWording.moreResults(found.count - ExportSurveyWording.resultLimit))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Old conversations")
        }
    }

    /// What a trip row says of the tours already here (P6), or nil.
    private func tourStatus(_ suggestion: ExportSurvey.Suggestion) -> TourJoin.RowStatus? {
        guard suggestion.kind == .trip, session.projectMaker?.tours != nil else { return nil }
        let conversations = suggestion.conversationIDs.compactMap { id in prepared.conversations.first { $0.id == id } }
        return TourJoin.status(of: conversations, source: prepared.kind, destinationKey: suggestion.destinationKey,
                               tours: tours)
    }

    /// A row that opens the tour-or-project review of these conversations (P3), or the row alone
    /// when there is nowhere to make one or a conversation is missing. A trip already wholly in a
    /// tour opens that tour (P6).
    @ViewBuilder
    private func opening<Label: View>(_ ids: [Int], isTrip: Bool = false, tripTo destination: String? = nil,
                                      destinationKey: String? = nil, status: TourJoin.RowStatus? = nil,
                                      identifier: String,
                                      @ViewBuilder label: () -> Label) -> some View {
        let conversations = ids.compactMap { id in prepared.conversations.first { $0.id == id } }
        if let maker = session.projectMaker, case .allIn(let personaId, _)? = status,
           let store = maker.tours, let persona = tours.first(where: { $0.id == personaId }) {
            NavigationLink {
                if maker.opensTourScreen {
                    ProjectDetailView(project: persona)
                } else {
                    ImportedTourSummaryView(personaId: personaId, store: store)
                }
            } label: {
                label()
            }
            .accessibilityHint(Text("Opens the tour that already holds it."))
            .accessibilityIdentifier(identifier)
        } else if let maker = session.projectMaker, !conversations.isEmpty, conversations.count == ids.count {
            NavigationLink {
                TourDraftReviewView(conversations: conversations, isTrip: isTrip, tripTo: destination,
                                    destinationKey: destinationKey, source: prepared.kind,
                                    session: session, maker: maker)
            } label: {
                label()
            }
            .accessibilityHint(Text("Opens a tour or a project made from it, to review before anything is made."))
            .accessibilityIdentifier(identifier)
        } else {
            label()
                .accessibilityIdentifier(identifier)
        }
    }

    private func row(title: String, dateLine: String?, detail: String?, status: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: ExportSurveyWording.title(title))
                .fixedSize(horizontal: false, vertical: true)
            if let dateLine {
                Text(verbatim: dateLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let status {
                Text(verbatim: status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Review

    /// P1's review of the lines about the wearer, built against what memory holds now.
    private func review() {
        availability = session.availability()
        guard availability == .available else { return }
        reviewing = PreparedAssistantImport(
            review: session.review(prepared.candidates),
            origin: .export(prepared.kind, conversations: prepared.survey.conversationCount),
            leftOut: prepared.leftOut)
    }

    /// After the review sheet has gone: back to the Memory screen, showing the import.
    private func finishIfLeaving() {
        // A review closed by a refusal at Keep shows that refusal here.
        availability = session.availability()
        guard let leaving else { return }
        self.leaving = nil
        onFinished(leaving.importID)
    }
}
