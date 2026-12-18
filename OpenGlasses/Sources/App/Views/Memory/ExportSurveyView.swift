import SwiftUI

/// "What's in your export" (Plan NZ P2): where an export file lands. The counts, the lines about
/// the wearer (opening P1's review, unchanged from there), the trips and projects the survey
/// noticed, and a search by title over every conversation for one it missed.
///
/// Trip and project rows say what was noticed and act on nothing. P3 makes a tour or a project
/// from one: it starts from `ExportSurvey.Suggestion.conversationIDs`, which name conversations in
/// `PreparedExportSurvey.conversations`. Nothing on this screen is written anywhere; the
/// conversations are dropped with it.
struct ExportSurveyView: View {
    let prepared: PreparedExportSurvey
    let session: AssistantImportSession
    /// After the review's "Back to Memory": the import's id when it wrote something, else nil.
    let onFinished: (String?) -> Void

    @State private var availability: AssistantImportAvailability = .available
    @State private var query = ""
    @State private var reviewing: PreparedAssistantImport?
    /// Set by the review's "Back to Memory", acted on once the sheet has gone.
    @State private var leaving: LeavingImport?

    private struct LeavingImport { let importID: String? }

    private var survey: ExportSurvey { prepared.survey }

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
                suggestionSection(survey.trips, header: Text("Trips"),
                                  footer: Text("Conversations that read like a trip plan."),
                                  identifier: "exportSurvey.trip")
                suggestionSection(survey.projects, header: Text("Projects"),
                                  footer: Text("Conversations you kept coming back to."),
                                  identifier: "exportSurvey.project")
            }
        }
        .navigationTitle("What's in your export")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
        .ogFormStyle()
        .onAppear { availability = session.availability() }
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
            Text(verbatim: ExportSurveyWording.summary(survey))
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
            Text("Read on this iPhone, and nothing is sent. The old conversations are only read to make these suggestions, and aren't kept.")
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
                    row(title: suggestion.title,
                        dateLine: ExportSurveyWording.dateLine(suggestion.date,
                                                               timing: ExportSurveyWording.timing(suggestion)),
                        detail: ExportSurveyWording.noticed(suggestion))
                        .accessibilityIdentifier(identifier)
                }
            } header: {
                header
            } footer: {
                footer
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
                row(title: conversation.title,
                    dateLine: ExportSurveyWording.dateLine(conversation.lastActivity, timing: nil),
                    detail: nil)
                    .accessibilityIdentifier("exportSurvey.result")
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

    private func row(title: String, dateLine: String?, detail: String?) -> some View {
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
            origin: .export(prepared.kind, conversations: survey.conversationCount),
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
