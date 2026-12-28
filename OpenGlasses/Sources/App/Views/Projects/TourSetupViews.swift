import SwiftUI
import UniformTypeIdentifiers

// Setting up a tour on the phone (Plan NV P1): the stops on a project's screen, one stop's
// documents, the sheet that starts a new tour, and the card on Home that moves between stops.

// MARK: - Stops on the project screen

/// The "Stops" section of a tour project. Edits go to the binding; `ProjectDetailView` saves every
/// change through `AppState.setTour`, so the Home card and the search follow at once.
struct TourStopsSection: View {
    @EnvironmentObject var appState: AppState
    let project: Persona
    @Binding var tour: TourPlan
    /// The stop whose editor is open. The project screen owns the sheet; a sheet on a Section
    /// does not present reliably inside a List.
    @Binding var editingStopId: String?
    var onSend: () -> Void
    /// "Trip starts on" and "Move the trip" (Plan OK P1). The project screen owns their sheets.
    var onStartTrip: () -> Void = {}
    var onMoveTrip: () -> Void = {}

    private var isInUse: Bool { appState.activePersona?.id == project.id }

    /// Saves at once: the list covers the project screen, whose own saving waits for Back.
    private var spokenLanguageChoice: Binding<String?> {
        Binding(get: { tour.spokenLanguage }, set: { language in
            var plan = tour
            plan.spokenLanguage = language
            tour = plan
            appState.setTour(plan, forPersonaId: project.id)
        })
    }

    var body: some View {
        Section {
            ForEach(tour.stops) { stop in
                Button { editingStopId = stop.id } label: { row(for: stop) }
                    .buttonStyle(.plain)
            }
            .onMove { tour.stops.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { offsets in
                for id in offsets.map({ tour.stops[$0].id }) { tour.removeStop(id: id) }
            }

            Button {
                editingStopId = tour.addStop()
            } label: {
                Label("Add a stop", systemImage: "plus")
            }
            if !tour.stops.isEmpty {
                Button(action: onStartTrip) {
                    Label("Trip starts on…", systemImage: "calendar")
                }
                .accessibilityIdentifier("tour.tripStarts")
            }
            if tour.stops.contains(where: { $0.date != nil }) {
                Button(action: onMoveTrip) {
                    Label("Move the trip…", systemImage: "calendar.badge.clock")
                }
                .accessibilityIdentifier("tour.moveTrip")
            }
        } header: {
            Text("Stops (\(tour.stops.count))")
        } footer: {
            Text("A stop is a day or a site. Give each its own documents, and questions are answered from the current stop's first. Drag to reorder with Edit.")
        }

        Section {
            SpokenLanguageLink(title: "Language spoken", selection: spokenLanguageChoice,
                               noneTitle: String(localized: "Not set"),
                               noneDetail: String(localized: "Captions use your Translation settings"))
        } footer: {
            Text("While you use this tour, captions listen for this language and translate it. A stop can have its own. Download it before you travel.")
        }

        Section {
            if isInUse {
                Label("This tour is in use", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    appState.applyPersonaRouting(project.withTour(tour))
                    appState.llmService.refreshActiveModel()
                    appState.refreshTourForToday()
                } label: {
                    Label("Use this tour now", systemImage: "play.circle")
                }
            }
            Button(action: onSend) {
                Label("Send this tour", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("Using a tour makes it the active persona, so its card appears on Home and questions are answered from its documents. Sending it makes one file with the stops and the documents you choose. The other person opens it in Avenkin and looks through it before adding it.")
        }
    }

    private func row(for stop: TourStop) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(stop.title).foregroundStyle(Color(.label)).lineLimit(1)
                    if stop.id == tour.currentStop?.id { OGBadge(text: String(localized: "Current")) }
                }
                Text(detail(for: stop)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        // A plain button answers only where something is drawn, and the middle of the row is empty.
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(for stop: TourStop) -> String {
        let docs = stop.documentIds.count
        let documents = docs == 1 ? String(localized: "1 document") : String(localized: "\(docs) documents")
        let count = tour.bookings.filter { BookingPlacement.stop(for: $0, in: tour)?.id == stop.id }.count
        let bookings = count == 0 ? nil : count == 1 ? String(localized: "1 booking") : String(localized: "\(count) bookings")
        let parts = [stop.date.map { $0.formatted(date: .abbreviated, time: .omitted) }, documents, bookings]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

private extension Persona {
    func withTour(_ plan: TourPlan) -> Persona { var copy = self; copy.tour = plan; return copy }
}

// MARK: - One stop

/// One stop: its name, its day, whether it is the current stop, and which of the project's
/// documents belong to it. A file or pasted text added here goes into the project and into this
/// stop in one step.
struct TourStopEditor: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let project: Persona
    @Binding var tour: TourPlan
    let stopId: String

    @State private var importing = false
    @State private var pasting = false
    @State private var refresh = 0
    @State private var message: String?

    private var index: Int? { tour.stops.firstIndex { $0.id == stopId } }
    private var documents: [DocumentStore.DocumentRef] {
        _ = refresh
        return appState.documentStore.list(namespace: project.id).sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let index {
                    Section {
                        TextField("Name", text: Binding(get: { tour.stops[index].title },
                                                        set: { tour.stops[index].title = $0 }))
                        Toggle("Planned for a day", isOn: Binding(
                            get: { tour.stops[index].date != nil },
                            set: { tour.setDate($0 ? (tour.stops[index].date ?? Date()) : nil, forStop: stopId) }))
                        if let date = tour.stops[index].date {
                            DatePicker("Date", selection: Binding(get: { date },
                                                                 set: { tour.setDate($0, forStop: stopId) }),
                                       displayedComponents: .date)
                        }
                        SpokenLanguageLink(title: "Language spoken", selection: $tour.stops[index].spokenLanguage,
                                           noneTitle: String(localized: "Same as the tour"),
                                           noneDetail: tour.spokenLanguage.map { SpokenLanguageCatalog.name($0) }
                                               ?? String(localized: "Not set"))
                        if tour.currentStop?.id == stopId {
                            Label("This is the current stop", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.secondary)
                        } else {
                            Button("Make this the current stop") {
                                tour.setCurrent(id: stopId)
                                tour.markHandMoved()
                            }
                        }
                    }

                    Section {
                        if documents.isEmpty {
                            Text("No documents in this tour yet. Add a PDF or text file, or paste text.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(documents) { doc in
                            Toggle(isOn: Binding(
                                get: { tour.stops[index].documentIds.contains(doc.id) },
                                set: { on in
                                    if on { tour.attach(documentId: doc.id, toStop: stopId) }
                                    else { tour.detach(documentId: doc.id, fromStop: stopId) }
                                })) {
                                Text(doc.name).lineLimit(2)
                            }
                        }
                        Button { importing = true } label: {
                            Label("Add a PDF or text file…", systemImage: "doc.badge.plus")
                        }
                        Button { pasting = true } label: {
                            Label("Paste text…", systemImage: "text.alignleft")
                        }
                    } header: {
                        Text("Documents for this stop")
                    } footer: {
                        Text("Switch on the documents that belong to this stop. A document can belong to more than one. Everything stays on this phone.")
                    }

                    Section {
                        Button("Delete this stop", role: .destructive) {
                            tour.removeStop(id: stopId)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(index.map { tour.stops[$0].title } ?? TourStopWords.unnamed)
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $pasting) {
                AddTextDocumentSheet { name, text in
                    Task { await add(name: name, text: text, sourceType: "text") }
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.pdf, .plainText, .text, .commaSeparatedText],
                          allowsMultipleSelection: false) { result in
                handleImport(result)
            }
            .alert("Tour", isPresented: .constant(message != nil)) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
        }
        .onDisappear {
            // A stop must have a name: a blank one gets its default back.
            if let index, tour.stops.indices.contains(index),
               tour.stops[index].title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                tour.stops[index].title = TourPlan.defaultStopTitle(position: index + 1)
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let url = urls.first else {
            if case let .failure(error) = result { message = error.localizedDescription }
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let text = DocumentFileText.text(from: url) else {
            message = String(localized: "Couldn't read any text in \(url.lastPathComponent). A scanned PDF has none to read.")
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        Task { await add(name: name, text: text, sourceType: "file") }
    }

    private func add(name: String, text: String, sourceType: String) async {
        guard let ref = await appState.documentStore.ingest(name: name, text: text, sourceType: sourceType,
                                                            namespace: project.id) else {
            message = String(localized: "Couldn't save \"\(name)\" — the text may be too short.")
            return
        }
        tour.attach(documentId: ref.id, toStop: stopId)
        refresh += 1
    }
}

// MARK: - A new tour

/// Names a new tour. It is created as a persona (Plan AN's project) with one empty stop, and the
/// project screen opens for the stops.
struct TourCreateSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onCreate: (String) -> Void
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                } header: {
                    Text("Tour name")
                } footer: {
                    Text("For example, Rome in January. You'll add its days and sites next, and each can have its own documents.")
                }
            }
            .navigationTitle("New tour")
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { onCreate(name); dismiss() }
                }
            }
        }
    }
}

// MARK: - Home card

/// When the Home screen shows the tour card. Pure: a tour with a current stop is in use, and the
/// card yields the zone the way the day card does (to a reply being worked out, to captions).
enum TourHomeCardRule {
    static func shows(tour: TourPlan?, surfaceFree: Bool) -> Bool {
        guard let tour, tour.currentStop != nil else { return false }
        return surfaceFree
    }
}

/// The active tour on Home: its name, the current stop, and back and next. A press on the name
/// opens the tour's project screen.
struct TourHomeCard: View {
    let name: String
    let tour: TourPlan
    var onBack: () -> Void
    var onNext: () -> Void
    var onOpen: () -> Void

    @Environment(\.appAccent) private var accent
    @ObservedObject private var languages = SpokenLanguageStore.shared

    private var position: String {
        guard let stop = tour.currentStop, let place = tour.currentPosition else { return "" }
        return String(localized: "Stop \(place) of \(tour.stops.count) · \(stop.title)")
    }

    var body: some View {
        OGCard {
            HStack(spacing: 8) {
                Button(action: onOpen) {
                    HStack(spacing: 12) {
                        Image(systemName: "map")
                            .font(.title3)
                            .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                            Text(position).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the tour")

                Button(action: onBack) {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(!tour.canStepBack)
                .accessibilityLabel("Previous stop")

                Button(action: onNext) {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(!tour.canStepForward)
                .accessibilityLabel("Next stop")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: OGMetrics.minTouchTarget)
            if let language = tour.currentSpokenLanguage, !languages.isInstalled(language) {
                TourLanguageDownloadRow(language: language)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - Tours on the Field Assist tab

/// Which personas are tours the wearer can use from the Field Assist tab. Pure.
enum TourListRule {
    /// Enabled personas that carry a tour with at least one stop, in the order they are saved.
    static func usable(in personas: [Persona]) -> [Persona] {
        personas.filter { $0.enabled && ($0.tour?.stops.isEmpty == false) }
    }
}

/// A "Tours" section for the Field Assist tab, drawn whether or not the other modes are (the
/// technician's view hides those). It uses and steps a tour only: setting one up, and every other
/// persona, stay where they were, so the organisation's choice of persona is not reopened. Field
/// Assist stays on.
struct FieldAssistToursSection: View {
    @ObservedObject var appState: AppState

    var body: some View {
        let tours = TourListRule.usable(in: Config.enabledPersonas)
        if !tours.isEmpty {
            Section {
                ForEach(tours) { saved in
                    let isActive = appState.activePersona?.id == saved.id
                    // The active copy is the one the Home card and the voice tool move.
                    let persona = isActive ? (appState.activePersona ?? saved) : saved
                    if let plan = persona.tour {
                        row(persona: persona, plan: plan, isActive: isActive)
                    }
                }
            } header: {
                Text("Tours")
            } footer: {
                Text("Pick a tour to answer from its documents, then move between its stops here or by voice. Field Assist stays on.")
            }
        }
    }

    @ViewBuilder
    private func row(persona: Persona, plan: TourPlan, isActive: Bool) -> some View {
        let usable = TourLock.isUsable(plan)
        Button {
            guard !isActive, usable else { return }
            appState.applyPersonaRouting(persona)
            appState.llmService.refreshActiveModel()
            appState.refreshTourForToday()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isActive ? "checkmark.circle.fill" : "map")
                    .font(.title3)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(persona.displayName).font(.body.weight(.medium)).foregroundStyle(Color(.label))
                    Text(usable ? stopLine(plan) : (TourLock.summary(of: plan) ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if usable, TourLock.isSigned(plan), let term = TourLock.summary(of: plan) {
                        Text(term).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if TourLock.isSigned(plan) {
                    Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                        .accessibilityLabel("Signed tour")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)

        if isActive && usable {
            HStack {
                Button { appState.stepTour(by: -1) } label: {
                    Label("Previous stop", systemImage: "chevron.left")
                }
                .disabled(!plan.canStepBack)
                Spacer()
                Button { appState.stepTour(by: 1) } label: {
                    Label("Next stop", systemImage: "chevron.right").labelStyle(.titleAndIcon)
                }
                .disabled(!plan.canStepForward)
            }
            .buttonStyle(.bordered)
            Button("Stop using this tour", role: .destructive) { appState.stopUsingTour() }
        }
    }

    private func stopLine(_ plan: TourPlan) -> String {
        guard let stop = plan.currentStop, let place = plan.currentPosition else { return "" }
        return String(localized: "Stop \(place) of \(plan.stops.count) · \(stop.title)")
    }
}

// MARK: - Which stops use a document, and reading one

/// Which stops of a tour a document belongs to, in words. Pure.
enum TourDocumentUse {
    static func line(for documentId: String, in tour: TourPlan) -> String {
        let places = tour.stops.enumerated().filter { $0.element.documentIds.contains(documentId) }.map { $0.offset + 1 }
        guard !places.isEmpty else { return String(localized: "For the whole trip: in no stop, so answers use it anywhere.") }
        let titles = places.map { tour.stops[$0 - 1].title }
        return String(localized: "In: \(titles.joined(separator: ", "))")
    }
}

/// A document's text. Read only on a signed tour; on your own it can be edited in place or replaced
/// by a file, and the new text is searched at once.
struct DocumentTextSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let documentId: String
    let name: String
    var canEdit = false
    /// Saves edited text as the document, in place of the old one.
    var onSave: ((String) async -> Bool)?
    /// Asks the screen to pick a replacement file.
    var onReplaceFile: (() -> Void)?
    /// Asks the screen which stops the document belongs to. Only a tour has stops.
    var onChooseStops: (() -> Void)?

    @State private var editing = false
    @State private var draft = ""
    @State private var saving = false
    @State private var failed = false

    private var current: String {
        appState.documentStore.fullText(documentId: documentId) ?? String(localized: "This document's text isn't available.")
    }

    var body: some View {
        NavigationStack {
            Group {
                if editing {
                    TextEditor(text: $draft).padding(.horizontal)
                } else {
                    ScrollView {
                        Text(current).font(.body).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if editing {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            saving = true
                            Task {
                                let ok = await onSave?(draft) ?? false
                                saving = false
                                if ok { dismiss() } else { failed = true }
                            }
                        }
                        .disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    if canEdit {
                        ToolbarItem(placement: .primaryAction) {
                            Menu {
                                Button { draft = current; editing = true } label: {
                                    Label("Edit text", systemImage: "pencil")
                                }
                                Button { dismiss(); onReplaceFile?() } label: {
                                    Label("Replace with a file…", systemImage: "doc.badge.arrow.up")
                                }
                                if let onChooseStops {
                                    Button { onChooseStops(); dismiss() } label: {
                                        Label("Choose where it belongs…", systemImage: "mappin.and.ellipse")
                                    }
                                }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .accessibilityLabel("Change this document")
                        }
                    }
                }
            }
            .alert("Couldn't save", isPresented: $failed) {
                Button("OK") {}
            } message: { Text("The text may be too short. Nothing was changed.") }
        }
    }
}

// MARK: - A signed tour's screens

/// The sections of a signed tour: who issued it and how long it has, its stops read only, and the
/// one thing the person can do with it, take it off the phone.
struct SignedTourSections: View {
    let project: Persona
    let plan: TourPlan
    @Binding var readingStopId: String?
    var onRemove: () -> Void

    var body: some View {
        let expired = !TourLock.isUsable(plan)
        Section {
            if let provenance = plan.provenance {
                LabeledContent("Issued by", value: provenance.issuer)
            }
            if let language = plan.spokenLanguage {
                LabeledContent("Language spoken", value: SpokenLanguageCatalog.name(language))
            }
            if let term = TourLock.summary(of: plan) {
                Label(term, systemImage: expired ? "clock.badge.exclamationmark" : "clock")
                    .foregroundStyle(expired ? Color.red : Color.secondary)
            }
        } header: {
            Label("Signed tour", systemImage: "lock.fill")
        } footer: {
            Text(expired
                 ? "This tour's time has ended. Its documents can't be read or searched. You can remove it."
                 : "This tour belongs to its issuer. You can use it and read it, but not change it or send it on.")
        }

        if !expired {
            Section {
                ForEach(plan.stops) { stop in
                    Button { readingStopId = stop.id } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(stop.title).foregroundStyle(Color(.label)).lineLimit(1)
                                    if stop.id == plan.currentStop?.id { OGBadge(text: String(localized: "Current")) }
                                }
                                Text(stop.documentIds.count == 1 ? String(localized: "1 document")
                                     : String(localized: "\(stop.documentIds.count) documents"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Stops (\(plan.stops.count))")
            }
        }

        Section {
            Button("Remove this tour", role: .destructive, action: onRemove)
        }
    }
}

/// One stop of a signed tour: its name, day and documents, read only.
struct SignedStopView: View {
    @Environment(\.dismiss) private var dismiss
    let plan: TourPlan
    let stopId: String
    var onOpenDocument: (DocumentStore.DocumentRef) -> Void
    @EnvironmentObject private var appState: AppState

    var body: some View {
        NavigationStack {
            Form {
                if let stop = plan.stops.first(where: { $0.id == stopId }) {
                    Section {
                        if let date = stop.date {
                            LabeledContent("Date", value: date.formatted(date: .complete, time: .omitted))
                        }
                        if let language = stop.spokenLanguage {
                            LabeledContent("Language spoken", value: SpokenLanguageCatalog.name(language))
                        }
                        if plan.currentStop?.id == stop.id {
                            Label("This is the current stop", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Section("Documents for this stop") {
                        let refs = appState.documentStore.list().filter { stop.documentIds.contains($0.id) }
                        if refs.isEmpty {
                            Text("No documents for this stop.").foregroundStyle(.secondary)
                        }
                        ForEach(refs) { ref in
                            Button { dismiss(); onOpenDocument(ref) } label: {
                                Text(ref.name).foregroundStyle(Color(.label)).lineLimit(2)
                            }
                        }
                    }
                }
            }
            .navigationTitle(plan.stops.first { $0.id == stopId }?.title ?? TourStopWords.unnamed)
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// "Stop" is also the word on every button that ends something, so the place has a key of its own.
private enum TourStopWords {
    static var unnamed: String {
        String(localized: "Stop (on a tour)", defaultValue: "Stop", comment: "A place on a tour, shown when it has no name (a noun). The English is only the word Stop.")
    }
}
