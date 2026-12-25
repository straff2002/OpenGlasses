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
    /// One file picker for both jobs: it replaces `replacingDocumentId`, or adds a document when
    /// that is nil. SwiftUI honours only one `fileImporter` on a view.
    @State private var importingFile = false
    @State private var pasting = false
    /// The document whose stops are being chosen, and one waiting for a closing sheet to be gone.
    @State private var placing: PlacedDocument?
    @State private var placingNext: PlacedDocument?
    @State private var sheetIsUp = false
    @State private var docRefresh = 0
    @State private var replaceMessage: String?
    @State private var confirmingRemove = false
    /// Plan OK P1: dating the trip, and its bookings. The one file picker reads a booking file when
    /// `pickingBookingFile` was set as it opened.
    @State private var tripSheet: TripSheet?
    @State private var bookingReview: BookingReviewItem?
    @State private var showingBookingId: String?
    @State private var documentAfterBooking: DocumentStore.DocumentRef?
    @State private var typingBooking = false
    @State private var pickingBookingFile = false
    /// Plan OK P2: the reminder settings, and what the calendar answered.
    @State private var showingReminders = false
    @State private var calendarMessage: String?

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
                                 onSend: { sending = true },
                                 onStartTrip: { tripSheet = .start }, onMoveTrip: { tripSheet = .move })
                TourBookingsSection(tour: binding.wrappedValue,
                                    onShow: { showingBookingId = $0.id },
                                    onFindInDocuments: findBookingsInDocuments,
                                    onAddFile: { pickingBookingFile = true; importingFile = true },
                                    onType: { typingBooking = true },
                                    onAddAllToCalendar: { Task { calendarMessage = await addToCalendar(tour?.bookings ?? []) } },
                                    onReminders: { showingReminders = true },
                                    hasDocuments: !documents.isEmpty)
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

            // What was kept for the trip (Plan OK P3). The wearer's own, whatever the tour's terms.
            if let plan = tour {
                TourMemorySection(tourId: project.id, plan: plan, memory: appState.userMemory)
            }

            documentsSection

            // What each import added to this tour, to take back as a group (Plan NZ P6).
            if let plan = tour, !signed {
                TourJoinGroupsSection(plan: plan) { joinId in
                    guard let current = tour, let removal = TourJoin.removing(joinId, from: current) else { return }
                    var updated = removal.plan
                    for id in removal.documentIds {
                        documentStore.forget(documentId: id)
                        updated.forgetDocument(id)
                    }
                    tour = updated
                    docRefresh += 1
                }
            }

            Section("Conversations (\(threads.count))") {
                if threads.isEmpty {
                    Text(tour == nil ? "No conversations in this project yet." : "No conversations in this tour yet.")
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
        // An update saved from its review changes the tour under this screen, whose older copy would
        // otherwise be saved over it by the next edit.
        .onReceive(appState.tourFiles.$stage) { stage in
            guard case .updated(let updated) = stage, updated.id == project.id else { return }
            tour = Config.savedPersonas.first { $0.id == project.id }?.tour
            docRefresh += 1
        }
        .sheet(item: $readingDocument, onDismiss: sheetClosed) { doc in
            DocumentTextSheet(documentId: doc.id, name: doc.name, canEdit: !signed,
                              onSave: { text in await replaceDocument(doc, text: text, sourceType: doc.sourceType) },
                              onReplaceFile: { replacingDocumentId = doc.id; pickingBookingFile = false; importingFile = true },
                              onChooseStops: tour == nil ? nil : { place(PlacedDocument(id: doc.id, name: doc.name)) })
        }
        .sheet(isPresented: $pasting, onDismiss: sheetClosed) {
            AddTextDocumentSheet { name, text in
                Task { await addDocument(name: name, text: text, sourceType: "text") }
            }
        }
        .sheet(item: $placing) { document in
            if let binding = Binding($tour) {
                TourDocumentPlacementSheet(documentId: document.id, name: document.name, tour: binding)
            }
        }
        .fileImporter(isPresented: $importingFile,
                      allowedContentTypes: pickingBookingFile ? BookingIntake.pickerTypes
                                                              : [.pdf, .plainText, .text, .commaSeparatedText],
                      allowsMultipleSelection: false) { result in
            if pickingBookingFile {
                pickingBookingFile = false
                pickedBookingFile(result)
            } else {
                pickedFile(result)
            }
        }
        .sheet(item: $tripSheet) { which in
            if let binding = Binding($tour) {
                switch which {
                case .start: TripStartSheet(tour: binding)
                case .move: TripMoveSheet(tour: binding)
                }
            }
        }
        .sheet(item: $bookingReview) { item in
            if let plan = tour {
                BookingReviewSheet(source: item.source, found: item.reading.bookings,
                                   incomplete: item.reading.incomplete, tour: plan,
                                   unread: item.unread, asker: appState.bookingModel) { bookings, start in
                    Task { await keepBookings(item, bookings: bookings, startingOn: start) }
                }
            }
        }
        .sheet(item: Binding(get: { showingBookingId.map(StopSheetID.init) },
                             set: { showingBookingId = $0?.id }),
               onDismiss: openDocumentAfterBooking) { item in
            if let plan = tour, let booking = plan.bookings.first(where: { $0.id == item.id }) {
                let document = booking.documentId.flatMap { id in documents.first { $0.id == id } }
                BookingDetailSheet(booking: booking, stopTitle: BookingPlacement.stop(for: booking, in: plan)?.title,
                                   documentName: document?.name,
                                   onSave: saveBooking,
                                   onDelete: { deleteBooking(booking, alsoFromCalendar: $0) },
                                   onOpenDocument: document.map { doc in { documentAfterBooking = doc } },
                                   onAddToCalendar: { await addToCalendar([booking]) })
            }
        }
        .sheet(isPresented: $typingBooking) {
            BookingEditorSheet { tour?.addBookings([$0]) }
        }
        .modifier(TourBookingExtras(showsReminders: $showingReminders, calendarMessage: $calendarMessage))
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
            Text("It leaves this phone, and what was remembered for the trip is forgotten. To use it again you would need it from its issuer.")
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

    /// The documents, and the buttons that add one. Adding is off on a signed tour.
    @ViewBuilder private var documentsSection: some View {
        // One snapshot for the rows and the swipe (see `ListDeletion`).
        let documents = expired ? [] : self.documents
        Section {
            if documents.isEmpty {
                Text(tour == nil
                     ? "No documents in this project yet. Attach files or scan documents from a chat in this project to ground answers here."
                     : "No documents in this tour yet. Add a PDF or text file, or paste text.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(documents) { doc in
                    Button { sheetIsUp = true; readingDocument = doc } label: {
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
                        tour?.forgetDocument(id)
                    }
                    // The document store isn't observed here, and a project that isn't a tour changes
                    // nothing else: without this the next swipe deletes the wrong document.
                    docRefresh += 1
                })
            }
            if !signed {
                Button { replacingDocumentId = nil; pickingBookingFile = false; importingFile = true } label: {
                    Label("Add a PDF or text file…", systemImage: "doc.badge.plus")
                }
                .accessibilityIdentifier("project.addFile")
                Button { sheetIsUp = true; pasting = true } label: {
                    Label("Paste text…", systemImage: "text.alignleft")
                }
                .accessibilityIdentifier("project.pasteText")
            }
        } header: {
            Text("Documents (\(documents.count))")
        } footer: {
            if signed {
                if !documents.isEmpty {
                    Text("Answers in this tour come from these documents and name them.")
                }
            } else if tour != nil {
                Text("Answers in this tour come from these documents and name them. To change which stops one belongs to, open it and use its menu.")
            } else if !documents.isEmpty {
                Text("Answers in this project are grounded in these documents and cite them. Local-only.")
            }
        }
    }

    /// A picked file becomes a new document, or the new text of the one being replaced.
    private func pickedFile(_ result: Result<[URL], Error>) {
        guard !signed, case let .success(urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let id = replacingDocumentId else {
            guard let text = DocumentFileText.text(from: url) else {
                replaceMessage = String(localized: "Couldn't read any text in \(url.lastPathComponent). A scanned PDF has none to read.")
                return
            }
            let name = url.deletingPathExtension().lastPathComponent
            Task { await addDocument(name: name, text: text, sourceType: "file") }
            return
        }
        guard let doc = documentStore.list(namespace: project.id).first(where: { $0.id == id }) else { return }
        guard let text = DocumentFileText.text(from: url) else {
            replaceMessage = String(localized: "Couldn't read any text in \(url.lastPathComponent). Nothing was changed.")
            return
        }
        Task { if await !replaceDocument(doc, text: text, sourceType: "file") {
            replaceMessage = String(localized: "Couldn't save the replacement. Nothing was changed.")
        } }
    }

    private struct StopSheetID: Identifiable { let id: String }

    private enum TripSheet: String, Identifiable {
        case start, move
        var id: String { rawValue }
    }

    /// Bookings read and waiting for their review, with the text to keep as a document beside them.
    private struct BookingReviewItem: Identifiable {
        let id = UUID()
        let source: String
        let reading: BookingReading
        let document: BookingIntake.Document?
        /// The documents no booking was read from, which the wearer's model may be asked about.
        let unread: [BookingModelReader.Document]
    }

    // MARK: - Bookings (Plan OK P1)

    /// Every document in the tour read for bookings, into one review.
    private func findBookingsInDocuments() {
        var reading = BookingReading()
        var unread: [BookingModelReader.Document] = []
        for doc in documents {
            guard let text = documentStore.fullText(documentId: doc.id) else { continue }
            let found = BookingIntake.read(documentText: text, documentId: doc.id)
            reading.bookings += found.bookings
            reading.incomplete += found.incomplete
            if found.bookings.isEmpty, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                unread.append(.init(id: doc.id, name: doc.name, text: text, documentId: doc.id, incomplete: found.incomplete))
            }
        }
        bookingReview = BookingReviewItem(source: String(localized: "This tour's documents"), reading: reading, document: nil,
                                          unread: unread)
    }

    /// A boarding pass, an email or a page picked for the tour, read into a review.
    private func pickedBookingFile(_ result: Result<[URL], Error>) {
        guard !signed, case let .success(urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= BookingIntake.maximumFileBytes, let data = try? Data(contentsOf: url) else {
            replaceMessage = BookingFileService.sentence(size > BookingIntake.maximumFileBytes ? .tooLarge : .unreadable)
            return
        }
        switch BookingIntake.read(data: data, fileName: url.lastPathComponent) {
        case .failure(let refusal):
            replaceMessage = BookingFileService.sentence(refusal)
        case .success(let found):
            bookingReview = BookingReviewItem(source: found.document?.name ?? url.lastPathComponent,
                                              reading: found.reading, document: found.document,
                                              unread: [found.unread].compactMap { $0 })
        }
    }

    /// Keeps the ticked bookings: an email's text is saved as the tour's document first, so each
    /// booking can open it, and nothing is kept if it can't be.
    private func keepBookings(_ item: BookingReviewItem, bookings: [TourBooking], startingOn start: Date?) async {
        guard !signed, let plan = tour else { return }
        let chosen = Set(bookings.map(\.id))
        var documentId: String?
        if let document = item.document,
           !BookingIntake.keeping(bookings, chosen: chosen, documentId: nil, on: plan).isEmpty {
            guard let ref = await documentStore.ingest(name: document.name, text: document.text, sourceType: "booking",
                                                       namespace: project.id) else {
                replaceMessage = String(localized: "The email couldn't be saved with the tour, so nothing was kept.")
                return
            }
            documentId = ref.id
            docRefresh += 1
        }
        guard var updated = tour else { return }
        updated.addBookings(BookingIntake.keeping(bookings, chosen: chosen, documentId: documentId, on: updated))
        if let start { updated = updated.dated(startingOn: start).plan }
        tour = updated
    }

    // MARK: - Calendar (Plan OK P2)

    /// Adds bookings to the wearer's calendar, asking for access here and never before. Gives what went
    /// wrong, or nil.
    private func addToCalendar(_ bookings: [TourBooking]) async -> String? {
        let outcome = await BookingCalendar.add(bookings, tourName: project.displayName, to: appState.eventKitStore)
        for (id, eventId) in outcome.added { tour?.setCalendarEvent(eventId, forBooking: id) }
        return outcome.problem
    }

    /// Saves a changed booking, and the event it was added as.
    private func saveBooking(_ booking: TourBooking) {
        tour?.replaceBooking(booking)
        guard booking.calendarEventId != nil else { return }
        Task {
            switch await BookingCalendar.update(booking, tourName: project.displayName, in: appState.eventKitStore) {
            case .inStep: break
            case .gone: tour?.setCalendarEvent(nil, forBooking: booking.id)
            case .failed: calendarMessage = String(localized: "The booking was changed, but its event in your calendar couldn't be.")
            }
        }
    }

    private func deleteBooking(_ booking: TourBooking, alsoFromCalendar: Bool) {
        tour?.removeBooking(id: booking.id)
        guard alsoFromCalendar else { return }
        Task {
            if await !BookingCalendar.remove(booking, from: appState.eventKitStore) {
                calendarMessage = String(localized: "The booking was deleted, but its event is still in your calendar.")
            }
        }
    }

    private func openDocumentAfterBooking() {
        guard let document = documentAfterBooking else { return }
        documentAfterBooking = nil
        sheetIsUp = true
        readingDocument = document
    }
    private struct PlacedDocument: Identifiable { let id: String; let name: String }

    /// Adds a document to the project. In a tour it starts as the whole trip's, and the next
    /// screen asks which stops it belongs to, so closing that screen loses nothing.
    private func addDocument(name: String, text: String, sourceType: String) async {
        guard !signed else { return }
        guard let added = await documentStore.ingest(name: name, text: text, sourceType: sourceType,
                                                     namespace: project.id) else {
            replaceMessage = String(localized: "Couldn't save \"\(name)\" — the text may be too short.")
            return
        }
        docRefresh += 1
        if tour != nil { place(PlacedDocument(id: added.id, name: name)) }
    }

    /// Asks where a document belongs, once any sheet that is closing has gone: one raised while
    /// another is still on the screen is dropped.
    private func place(_ document: PlacedDocument) {
        if sheetIsUp { placingNext = document } else { placing = document }
    }

    private func sheetClosed() {
        sheetIsUp = false
        guard let next = placingNext else { return }
        placingNext = nil
        placing = next
    }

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
