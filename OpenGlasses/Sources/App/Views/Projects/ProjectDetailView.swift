import SwiftUI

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
    /// The project's tour (Plan NV), or nil when it isn't one. Read from the saved persona, not the
    /// copy this screen was opened with, which may be older. Every change is saved through
    /// `AppState.setTour`.
    @State private var tour: TourPlan?
    @State private var editingStopId: String?
    @State private var readingDocument: DocumentStore.DocumentRef?
    @State private var readingStopId: String?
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
        documentStore.list(namespace: project.id)
    }
    private var threads: [ConversationThread] {
        store.threads(forPersona: project.id).sorted { $0.updatedAt > $1.updatedAt }
    }
    private var presetName: String {
        Config.savedPresets.first { $0.id == project.presetId }?.name ?? String(localized: "Default")
    }

    var body: some View {
        List {
            Section("Context") {
                LabeledContent("Persona", value: project.name)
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
                                 onSend: exportProject)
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
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .navigationDestination(for: String.self) { id in
            ChatThreadView(threadId: id)
        }
        .onChange(of: tour) { _, newValue in
            appState.setTour(newValue, forPersonaId: project.id)
        }
        .sheet(item: $readingDocument) { doc in
            DocumentTextSheet(documentId: doc.id, name: doc.name)
        }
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
                    exportProject()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(tour == nil ? "Export project" : "Send this tour") }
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

    private func exportProject() {
        do {
            var exported = project
            exported.tour = tour   // the stops as they are now, not as this screen was opened
            let url = try ProjectExporter.exportFile(persona: exported, store: documentStore)
            shareItem = ShareItem(items: [url])
        } catch {
            exportError = error.localizedDescription
        }
    }
}
