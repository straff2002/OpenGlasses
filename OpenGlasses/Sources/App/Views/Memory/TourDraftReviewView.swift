import SwiftUI
import UIKit

/// A tour or a project from one old conversation, or several about one trip (Plan NZ P3): the
/// stops found, to rename, reorder, merge, drop and read, and one button that makes it. Opened
/// from a trip or project row of "What's in your export", or a title search result.
///
/// Nothing is written until the button. It makes a project with its documents and, when there are
/// stops, a tour (`TourDraftFlow.make`); nothing goes to memory. When the conversation's structure
/// gives fewer than two stops, the wearer may ask their own model once, after a disclosure that
/// says which provider and how much text (`TourDraftModelFallback`).
struct TourDraftReviewView: View {
    let conversations: [ExportConversation]
    /// A trip suggestion: its stops are days only.
    var isTrip = false
    /// Where they go, when they are several conversations about one trip.
    var tripTo: String?
    let source: ExportArchiveReader.Kind
    let session: AssistantImportSession
    let maker: AssistantImportProjectMaker

    @State private var draft: TourDraft?
    @State private var reading: ReadingItem?
    @State private var availability: AssistantImportAvailability = .available
    @State private var modelAvailability: TourDraftModelFallback.Availability = .refused(.noModel)
    @State private var asking = false
    @State private var modelNote: String?
    @State private var making = false
    @State private var made: Persona?
    @Environment(\.dismiss) private var dismiss

    /// A stop or a document opened to read (and, for a stop, to rename).
    private struct ReadingItem: Identifiable {
        enum Target { case stop(UUID), document(Int) }
        let id = UUID()
        let target: Target
    }

    var body: some View {
        Form {
            if let made {
                madeSection(made)
            } else if let refusal = availability.refusal {
                Section {
                    OGNotice(text: refusal.sentence, systemImage: "hand.raised")
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .accessibilityIdentifier("tourDraft.refusal")
                }
            } else if let draft {
                nameSection(draft)
                stopsSection(draft)
                documentsSection(draft)
                modelSection(draft)
                makeSection(draft)
            }
        }
        // Short, so the inline title is drawn whole at the largest text size.
        .navigationTitle(made != nil ? Text("Made") : draft?.kind == .project ? Text("New project") : Text("New tour"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(made != nil)
        .toolbar {
            if made == nil, (draft?.stops.count ?? 0) > 1 {
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
        }
        .ogFormStyle()
        .onAppear {
            availability = session.availability()
            modelAvailability = maker.modelAvailability()
            if draft == nil { draft = TourDraftFlow.draft(conversations, isTrip: isTrip, tripTo: tripTo, source: source) }
        }
        .sheet(item: $reading) { item in
            readingSheet(item)
        }
    }

    // MARK: - Sections

    private func nameSection(_ draft: TourDraft) -> some View {
        Section {
            // Vertical, so a long name wraps at the largest text size rather than scrolling out
            // of sight; a line break typed is folded into a space by `rename(to:)`.
            TextField("Name", text: Binding(get: { self.draft?.name ?? "" },
                                            set: { self.draft?.rename(to: $0) }),
                      axis: .vertical)
                .accessibilityIdentifier("tourDraft.name")
        } header: {
            Text("Name")
        } footer: {
            Text(verbatim: TourDraftWording.methodLine(draft))
        }
    }

    @ViewBuilder
    private func stopsSection(_ draft: TourDraft) -> some View {
        if !draft.stops.isEmpty {
            Section {
                ForEach(draft.stops) { stop in
                    Button {
                        reading = ReadingItem(target: .stop(stop.id))
                    } label: {
                        stopRow(stop, title: draft.madeTitle(of: draft.stops.firstIndex { $0.id == stop.id } ?? 0))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text("Opens the stop's document, where you can rename it."))
                    .accessibilityIdentifier("tourDraft.stop")
                    .accessibilityActions { stopActions(stop) }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { self.draft?.removeStop(stop.id) } label: {
                            Label("Drop", systemImage: "trash")
                        }
                        if draft.canMergeWithNext(stop.id) {
                            Button { self.draft?.mergeWithNext(stop.id) } label: {
                                Label("Merge with next", systemImage: "arrow.down.to.line")
                            }
                            .tint(.indigo)
                        }
                    }
                    .contextMenu { stopActions(stop) }
                }
                .onMove { self.draft?.moveStops(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    for id in offsets.map({ draft.stops[$0].id }) { self.draft?.removeStop(id) }
                }
            } header: {
                Text(verbatim: TourDraftWording.stopsHeader(draft.stops.count))
            } footer: {
                Text("Tap a stop to read its document or rename it. Swipe to merge it with the next or drop it, or use Edit to reorder. Places are left empty; add them in the tour afterwards.")
            }
        }
    }

    @ViewBuilder
    private func stopActions(_ stop: TourDraft.Stop) -> some View {
        Button("Move up") { draft?.moveStop(stop.id, by: -1) }
        Button("Move down") { draft?.moveStop(stop.id, by: 1) }
        if draft?.canMergeWithNext(stop.id) == true {
            Button("Merge with next") { draft?.mergeWithNext(stop.id) }
        }
        Button("Drop", role: .destructive) { draft?.removeStop(stop.id) }
    }

    private func stopRow(_ stop: TourDraft.Stop, title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .fixedSize(horizontal: false, vertical: true)
            if let date = stop.date {
                Text(verbatim: date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: Self.preview(stop.text))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .foregroundStyle(.primary)
    }

    @ViewBuilder
    private func documentsSection(_ draft: TourDraft) -> some View {
        if !draft.documents.isEmpty {
            Section {
                ForEach(Array(draft.documents.enumerated()), id: \.offset) { index, document in
                    Button {
                        reading = ReadingItem(target: .document(index))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: document.name)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: Self.preview(document.text))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .foregroundStyle(.primary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text("Opens the document to read."))
                    .accessibilityIdentifier("tourDraft.document")
                }
            } header: {
                draft.stops.isEmpty ? Text("Documents") : Text("Also kept")
            } footer: {
                if !draft.stops.isEmpty {
                    Text(verbatim: TourDraftWording.alsoKept(draft))
                }
            }
        }
    }

    @ViewBuilder
    private func modelSection(_ draft: TourDraft) -> some View {
        if draft.mayAskModel, maker.askModel != nil, conversations.count == 1,
           let conversation = conversations.first,
           let sent = TourDraftModelFallback.sentText(for: conversation) {
            Section {
                switch modelAvailability {
                case .available(let provider, let onDevice):
                    Text(verbatim: TourDraftWording.disclosure(provider: provider, onDevice: onDevice,
                                                               characters: sent.characters, replies: sent.replies))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tourDraft.disclosure")
                    Button {
                        workItOut(conversation)
                    } label: {
                        HStack {
                            Text(verbatim: TourDraftWording.workItOutButton(provider: provider))
                                .fixedSize(horizontal: false, vertical: true)
                            if asking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(asking)
                    .accessibilityIdentifier("tourDraft.workItOut")
                case .refused(let refusal):
                    Text(verbatim: TourDraftWording.refusal(refusal))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tourDraft.modelRefused")
                }
                if let modelNote {
                    Text(verbatim: modelNote)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tourDraft.modelNote")
                }
            } header: {
                Text("Find the stops")
            }
        } else if let modelNote {
            Section {
                Text(verbatim: modelNote)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tourDraft.modelNote")
            }
        }
    }

    private func makeSection(_ draft: TourDraft) -> some View {
        Section {
            Button {
                make()
            } label: {
                Text(verbatim: TourDraftWording.makeButton(draft.kind))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.ogProminent)
            .disabled(!draft.canMake || making || asking)
            .accessibilityIdentifier("tourDraft.make")
        } footer: {
            Text("Each document starts by saying which assistant it came from and when, so its prices and times are read as planned then. Nothing is added to your memory.")
        }
    }

    private func madeSection(_ persona: Persona) -> some View {
        Section {
            Text(verbatim: TourDraftWording.made(persona))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("tourDraft.made")
            Button {
                dismiss()
            } label: {
                Text("Back to your export")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.ogProminent)
            .accessibilityIdentifier("tourDraft.back")
        } footer: {
            Text("Find it under Personas in Settings, where you can start using it, set its dates and add places.")
        }
    }

    // MARK: - Reading

    @ViewBuilder
    private func readingSheet(_ item: ReadingItem) -> some View {
        NavigationStack {
            Form {
                switch item.target {
                case .stop(let id):
                    if let stop = draft?.stops.first(where: { $0.id == id }) {
                        Section {
                            TextField("Stop name", text: Binding(get: { stop.title },
                                                                 set: { draft?.renameStop(id, to: $0) }),
                                      axis: .vertical)
                                .accessibilityIdentifier("tourDraft.stopName")
                        } header: {
                            Text("Stop name")
                        }
                        Section {
                            Text(verbatim: stop.text)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        } header: {
                            Text("Document")
                        }
                    }
                case .document(let index):
                    if let documents = draft?.documents, documents.indices.contains(index) {
                        let document = documents[index]
                        Section {
                            Text(verbatim: document.text)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        } header: {
                            Text(verbatim: document.name)
                        }
                    }
                }
            }
            .ogFormStyle()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { reading = nil }
                }
            }
        }
    }

    /// A document's first words for its row, on one line.
    static func preview(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Actions

    private func workItOut(_ conversation: ExportConversation) {
        guard let draft, !asking else { return }
        // Never in the background: only while the screen is in front.
        guard UIApplication.shared.applicationState == .active else { return }
        asking = true
        modelNote = nil
        Task {
            let outcome = await TourDraftFlow.workItOut(draft, conversation: conversation, maker: maker)
            asking = false
            modelAvailability = maker.modelAvailability()
            if case .found(let found, _) = outcome { self.draft = found }
            modelNote = TourDraftWording.modelOutcome(outcome)
        }
    }

    private func make() {
        availability = session.availability()
        guard availability == .available, let draft, draft.canMake, !making else { return }
        making = true
        Task {
            made = await TourDraftFlow.make(draft, maker: maker)
            making = false
        }
    }
}
