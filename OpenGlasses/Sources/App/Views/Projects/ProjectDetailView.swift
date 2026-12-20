import SwiftUI
import UniformTypeIdentifiers

/// The "manage this context" home for a Project (Plan AN). A Project is a `Persona`
/// plus its **scoped documents** (namespace = persona id) and its **conversations**
/// (threads tagged with that persona). Read/manage in one place; editing the
/// persona's prompt/model stays in `PersonaEditorView`.
struct ProjectDetailView: View {
    @EnvironmentObject var appState: AppState
    let project: Persona

    @Environment(\.dismiss) private var dismiss
    @State private var shareItem: ShareItem?
    @State private var exportError: String?
    @State private var sending = false
    /// The project's tour (Plan NV), or nil when it isn't one. Read from the saved persona, not the
    /// copy this screen was opened with, which may be older. Every change is saved through
    /// `AppState.setTour`.
    @State private var tour: TourPlan?
    @State private var editingStopId: String?
    @State private var readingDocument: DocumentStore.DocumentRef?
    @State private var readingStopId: String?
    @State private var replacingDocumentId: String?
    @State private var importingReplacement = false
    @State private var docRefresh = 0
    @State private var replaceMessage: String?
    @State private var confirmingRemove = false

    init(project: Persona) {
        self.project = project
        _tour = State(initialValue: Config.savedPersonas.first { $0.id == project.id }?.tour ?? project.tour)
    }

    private var signed: Bool { TourLock.isSigned(tour) }
    private var expired: Bool { tour.map { !TourLock.isUsable($0) } ?? false }
    private var documentStore: DocumentStore { appState.documentStore }
    private var store: ConversationStore { appState.conversationStore }

    private var documents: [DocumentStore.DocumentRef] {
        _ = docRefresh
        let all = documentStore.list(namespace: project.id)
        guard let tour else { return all }
        // The whole-trip documents (in no stop) first, then the rest, newest first within each.
        let general = all.filter { doc in !tour.stops.contains { $0.documentIds.contains(doc.id) } }
        return general + all.filter { doc in !general.contains { $0.id == doc.id } }
    }
    private var threads: [ConversationThread] {
        store.threads(forPersona: project.id).sorted { $0.updatedAt > $1.updatedAt }
    }
    private var presetName: String {
        Config.savedPresets.first { $0.id == project.presetId }?.displayName ?? String(localized: "Default")
    }

    var body: some View {
        List {
            Section("Context") {
                LabeledContent("Persona", value: project.displayName)
                LabeledContent("Personality", value: presetName)
                if let soul = project.soulOverride, !soul.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(soul)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                }
            }

            if let plan = tour, signed {
                SignedTourSections(project: project, plan: plan, readingStopId: $readingStopId,
                                   onRemove: { confirmingRemove = true })
            } else if let binding = Binding($tour) {
                TourStopsSection(project: project, tour: binding, editingStopId: $editingStopId,
                                 onSend: { sending = true })
            } else {
                Section {
                    Button {
                        var plan = TourPlan()
                        plan.addStop()
                        tour = plan
                    } label: {
                        Label("Make this a tour", systemImage: "map")
                    }
                } footer: {
                    Text("A tour splits this project's documents into stops, a day or a site each, and answers from the current stop's first.")
                }
            }

            // One snapshot for the rows and the swipe (see `ListDeletion`).
            let documents = expired ? [] : self.documents
            Section {
                if documents.isEmpty {
                    Text("No documents in this project yet. Attach files or scan documents from a chat in this project to ground answers here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(documents) { doc in
                        Button { readingDocument = doc } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.name).font(.subheadline).foregroundStyle(Color(.label))
                                Text(doc.chunkCount == 1
                                     ? "\(doc.sourceType) · 1 section"
                                     : "\(doc.sourceType) · \(doc.chunkCount) sections")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let tour {
                                    Text(TourDocumentUse.line(for: doc.id, in: tour))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete(perform: signed ? nil : { idx in
                        ListDeletion.ids(at: idx, in: documents).forEach { id in
                            documentStore.forget(documentId: id)
                            tour?.detachEverywhere(documentId: id)
                        }
                    })
                }
            } header: {
                Text("Documents (\(documents.count))")
            } footer: {
                if !documents.isEmpty {
                    Text("Answers in this project are grounded in these documents and cite them. Local-only.")
                }
            }

            Section("Conversations (\(threads.count))") {
                if threads.isEmpty {
                    Text("No conversations in this project yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(threads) { thread in
                        NavigationLink(value: thread.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(thread.title).font(.subheadline).lineLimit(1)
                                Text(thread.updatedAt, style: .relative)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(project.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .navigationDestination(for: String.self) { id in
            ChatThreadView(threadId: id)
        }
        .onChange(of: tour) { _, newValue in
            appState.setTour(newValue, forPersonaId: project.id)
        }
        .sheet(item: $readingDocument) { doc in
            DocumentTextSheet(documentId: doc.id, name: doc.name, canEdit: !signed,
                              onSave: { text in await replaceDocument(doc, text: text, sourceType: doc.sourceType) },
                              onReplaceFile: { replacingDocumentId = doc.id; importingReplacement = true })
        }
        .fileImporter(isPresented: $importingReplacement,
                      allowedContentTypes: [.pdf, .plainText, .text, .commaSeparatedText],
                      allowsMultipleSelection: false) { result in
            guard !signed, let id = replacingDocumentId,
                  let doc = documentStore.list(namespace: project.id).first(where: { $0.id == id }),
                  case let .success(urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let text = DocumentFileText.text(from: url) else {
                replaceMessage = String(localized: "Couldn't read any text in \(url.lastPathComponent). Nothing was changed.")
                return
            }
            Task { if await !replaceDocument(doc, text: text, sourceType: "file") {
                replaceMessage = String(localized: "Couldn't save the replacement. Nothing was changed.")
            } }
        }
        .alert("Document", isPresented: .constant(replaceMessage != nil)) {
            Button("OK") { replaceMessage = nil }
        } message: { Text(replaceMessage ?? "") }
        .sheet(item: Binding(get: { editingStopId.map(StopSheetID.init) },
                             set: { editingStopId = $0?.id })) { item in
            if let binding = Binding($tour) {
                TourStopEditor(project: project, tour: binding, stopId: item.id)
            }
        }
        .sheet(item: Binding(get: { readingStopId.map(StopSheetID.init) },
                             set: { readingStopId = $0?.id })) { item in
            if let plan = tour {
                SignedStopView(plan: plan, stopId: item.id) { readingDocument = $0 }
            }
        }
        .confirmationDialog("Remove this tour?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove tour and its documents", role: .destructive) {
                appState.removeTour(project)
                dismiss()
            }
        } message: {
            Text("It leaves this phone. To use it again you would need it from its issuer.")
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if tour != nil && !signed { EditButton() }
                if !signed { Button {
                    if tour == nil { exportProject() } else { sending = true }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(tour == nil ? "Export project" : "Send this tour") }
            }
        }
        .sheet(isPresented: $sending) {
            if let binding = Binding($tour) {
                TourSendSheet(name: project.displayName, personaId: project.id, tour: binding, store: documentStore)
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: item.items)
        }
        .alert("Export failed", isPresented: .constant(exportError != nil)) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private struct StopSheetID: Identifiable { let id: String }

    /// Puts new text in place of a document: the new one is saved first and only then the old one
    /// is forgotten, so a failure changes nothing. Every stop that held the old one holds the new.
    private func replaceDocument(_ old: DocumentStore.DocumentRef, text: String, sourceType: String) async -> Bool {
        guard !signed else { return false }
        guard let new = await documentStore.ingest(name: old.name, text: text, sourceType: sourceType,
                                                   namespace: project.id) else { return false }
        tour = tour?.replacingDocument(old.id, with: new.id)
        documentStore.forget(documentId: old.id)
        docRefresh += 1
        return true
    }

    /// A project that isn't a tour, with its persona. A tour goes as a file of its own (`TourSendSheet`).
    private func exportProject() {
        do {
            let url = try ProjectExporter.exportFile(persona: project, store: documentStore)
            shareItem = ShareItem(items: [url])
        } catch {
            exportError = error.localizedDescription
        }
    }
}
