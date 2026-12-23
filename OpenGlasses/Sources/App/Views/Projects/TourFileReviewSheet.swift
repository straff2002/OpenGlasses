import SwiftUI

/// Presents the review of a tour somebody sent, on whatever tab the app is (Plan OG P1). It
/// observes the service itself, for the reason `JobFileReviewHost` gives.
@MainActor
struct TourFileReviewHost: View {
    @ObservedObject var service: TourFileService
    @ObservedObject var appState: AppState

    var body: some View {
        Color.clear
            .sheet(isPresented: Binding(
                get: { service.stage != .idle },
                set: { if !$0 { service.dismiss() } })) {
                TourFileReviewSheet(
                    service: service,
                    start: { id in
                        appState.startTour(personaId: id)
                        appState.requestedTab = .voice
                    },
                    setUpAI: { appState.openSettings(.intelligence) })
                    .environmentObject(appState)
            }
    }
}

/// A tour somebody sent, in front of the person before anything is kept: what is in it, to read
/// first, and one button that adds it. Adding doesn't start it.
@MainActor
struct TourFileReviewSheet: View {
    @ObservedObject var service: TourFileService
    /// Makes the tour with this id the one in use.
    var start: (String) -> Void
    /// Opens the screen where an AI is set up.
    var setUpAI: () -> Void

    /// The tour opened from here, once it is on the phone.
    @State private var opened: Persona?
    @State private var confirmingReplace = false

    var body: some View {
        NavigationStack {
            Form {
                switch service.stage {
                case .idle:
                    EmptyView()
                case .review(let review):
                    reviewSections(review)
                case .refused(let message):
                    Section {
                        OGStatusLabel(message, kind: .error)
                            .accessibilityIdentifier("tourFile.refused")
                    } footer: {
                        Text("Nothing was added.")
                    }
                case .saving(let done, let total):
                    Section {
                        ProgressView(value: Double(done), total: Double(max(total, 1))) {
                            Text("Saving the tour's documents")
                        }
                    }
                case .partlySaved(let partial):
                    partialSections(partial)
                case .added(let added):
                    doneSections(added, message: "\(added.name) was added.", identifier: "tourFile.added")
                case .updated(let updated):
                    doneSections(updated, message: "\(updated.name) was updated.", identifier: "tourFile.updated")
                case .notUpdated:
                    Section {
                        OGStatusLabel("This tour's new documents couldn't be saved, so your copy wasn't changed.", kind: .error)
                            .accessibilityIdentifier("tourFile.notUpdated")
                    }
                }
            }
            .ogFormStyle()
            .navigationTitle("Tour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !service.isBusy {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(isReviewing ? "Not now" : "Close") { service.dismiss() }
                            .accessibilityIdentifier("tourFile.close")
                    }
                }
            }
            .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
                if let opened { ProjectDetailView(project: opened) }
            }
        }
        .interactiveDismissDisabled(service.isBusy)
        .confirmationDialog("Replace your copy?", isPresented: $confirmingReplace, titleVisibility: .visible) {
            Button("Replace mine with this one", role: .destructive) { Task { await service.update(.replacingMine) } }
        } message: {
            Text("Your changes to its stops, documents and bookings are lost. Documents and bookings you added and never sent stay, and so do your conversations.")
        }
    }

    private var isReviewing: Bool {
        if case .review = service.stage { return true }
        return false
    }

    // MARK: - The review

    @ViewBuilder
    private func reviewSections(_ review: TourFileService.Review) -> some View {
        let tour = review.tour
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: tour.name).font(.title3.weight(.semibold))
                Text(verbatim: TourFileWording.summary(tour))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tourFile.summary")
            if review.existing != nil {
                OGStatusLabel(TourFileWording.standing(review), kind: .warn)
                    .accessibilityIdentifier("tourFile.existing")
            }
            if let count = review.returning {
                OGStatusLabel(TourFileWording.returning(count), kind: .ok)
                    .accessibilityIdentifier("tourFile.returning")
            }
            if let language = tour.spokenLanguage {
                LabeledContent("Language spoken", value: SpokenLanguageCatalog.name(language))
                    .accessibilityIdentifier("tourFile.language")
            }
            OGStatusLabel("This file doesn't say who made it. Add it only if you know who sent it.", kind: .warn)
            if tour.replacedTitles > 0 {
                OGStatusLabel("A name in this file read like an instruction to your assistant, so it was replaced.", kind: .warn)
                    .accessibilityIdentifier("tourFile.replaced")
            }
        }

        if let update = review.update { changesSection(update) }

        if !tour.stops.isEmpty {
            Section("Stops") {
                ForEach(tour.stops) { stop in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: stop.title)
                        Text(verbatim: TourFileWording.detail(of: stop))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }

        if !tour.documents.isEmpty {
            let plan = tour.planForReading
            Section {
                ForEach(tour.documents) { document in
                    NavigationLink {
                        TourTextReader(name: document.name, text: document.text)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: document.name)
                            Text(verbatim: TourDocumentUse.line(for: document.id, in: plan))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("tourFile.document")
                }
            } header: {
                Text("Documents")
            } footer: {
                Text("Open any of them to read it first. Answers about this tour will come from them.")
            }
        }

        if !tour.bookings.isEmpty {
            Section("Bookings") {
                ForEach(tour.bookings.sorted(by: BookingPlacement.startsBefore)) { booking in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: BookingWording.title(booking))
                        Text(verbatim: [booking.traveller, BookingWording.time(booking.startsAt)].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("tourFile.booking")
                }
            }
        }

        if review.update == nil { Section {
            if let phrase = review.wakePhrase {
                Text("Say \u{201C}\(phrase)\u{201D} to start it once it's added.")
            } else {
                Text("Another persona already uses this tour's wake phrase, so it gets none. You can give it one in Settings › Assistant › Personas.")
                    .accessibilityIdentifier("tourFile.noPhrase")
            }
            if !review.canAnswer { Text(verbatim: TourFileWording.noAI) }
        } }

        Section {
            if let existing = review.existing, let update = review.update {
                Button { Task { await service.update(.keepingMine) } } label: {
                    Text(update.editedHere ? "Update and keep my changes" : "Update").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.ogProminent)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .accessibilityIdentifier("tourFile.update")
                if update.editedHere {
                    Button("Replace mine with this one", role: .destructive) { confirmingReplace = true }
                        .accessibilityIdentifier("tourFile.replace")
                }
                Button("Open the one you have") { open(existing.id) }
                    .accessibilityIdentifier("tourFile.openExisting")
                Button("Add this as a second copy") { Task { await service.add() } }
                    .accessibilityIdentifier("tourFile.add")
            } else if let existing = review.existing {
                Button { open(existing.id) } label: {
                    Text("Open the one you have").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.ogProminent)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .accessibilityIdentifier("tourFile.openExisting")
                Button("Add this as a second copy") { Task { await service.add() } }
                    .accessibilityIdentifier("tourFile.add")
            } else {
                Button { Task { await service.add() } } label: {
                    Text("Add this tour").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.ogProminent)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .accessibilityIdentifier("tourFile.add")
            }
        } footer: {
            Text(review.update == nil ? "Nothing is saved until you add it, and adding it doesn't start it."
                 : "Nothing changes until you choose.")
        }
    }

    private func changesSection(_ update: TourUpdate) -> some View {
        Section {
            ForEach(Array(update.changes.enumerated()), id: \.offset) { _, change in
                VStack(alignment: .leading, spacing: 2) {
                    if let name = TourFileWording.name(of: change), !name.isEmpty { Text(verbatim: name) }
                    Text(verbatim: TourFileWording.line(for: change.kind))
                        .font(TourFileWording.name(of: change) == nil ? .body : .footnote)
                        .foregroundStyle(TourFileWording.name(of: change) == nil ? .primary : .secondary)
                    if let detail = change.detail { Text(verbatim: detail).font(.footnote) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(change.kind.isAboutABooking ? "tourFile.change.booking" : "tourFile.change")
            }
        } header: {
            Text("What changes")
        } footer: {
            Text("Your conversations, and the documents and bookings you added yourself, stay as they are.")
        }
    }

    // MARK: - After the button

    @ViewBuilder
    private func partialSections(_ partial: TourFileService.Partial) -> some View {
        Section {
            OGStatusLabel("Some of this tour's documents couldn't be saved.", kind: .error)
                .accessibilityIdentifier("tourFile.partial")
            ForEach(Array(partial.failed.enumerated()), id: \.offset) { _, name in
                Text(verbatim: name)
            }
        }
        Section {
            Button("Add the tour without them") { service.keepTheRest() }
                .accessibilityIdentifier("tourFile.keepRest")
            Button("Remove it all", role: .destructive) { service.removeWhatWasSaved() }
                .accessibilityIdentifier("tourFile.removeAll")
        }
    }

    @ViewBuilder
    private func doneSections(_ added: TourFileService.Added, message: LocalizedStringKey, identifier: String) -> some View {
        Section {
            OGStatusLabel(message, kind: .ok)
                .accessibilityIdentifier(identifier)
            if let problem = added.calendarProblem { OGStatusLabel(problem, kind: .warn) }
            if !added.canAnswer { Text(verbatim: TourFileWording.noAI) }
        }
        Section {
            Button("Use this tour now") {
                service.dismiss()
                start(added.id)
            }
            .accessibilityIdentifier("tourFile.use")
            Button("Open the tour") { open(added.id) }
                .accessibilityIdentifier("tourFile.open")
            if !added.canAnswer {
                Button("Set up an AI") {
                    service.dismiss()
                    setUpAI()
                }
                .accessibilityIdentifier("tourFile.setUpAI")
            }
        }
    }

    private func open(_ id: String) {
        opened = Config.savedPersonas.first { $0.id == id }
    }
}

// MARK: - Wording

enum TourFileWording {
    /// "5 stops · 12–16 May · 7 documents".
    static func summary(_ tour: ReceivedTour, now: Date = Date(), calendar: Calendar = .current,
                        locale: Locale = .current) -> String {
        let stops = tour.stops.count
        let parts: [String?] = [
            stops == 1 ? String(localized: "1 stop") : String(localized: "\(stops) stops"),
            days(tour.stops.compactMap(\.date), now: now, calendar: calendar, locale: locale),
            documents(tour.documents.count),
            tour.bookings.isEmpty ? nil : bookings(tour.bookings.count),
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    static func standing(_ review: TourFileService.Review) -> String {
        if review.update != nil { return String(localized: "You already have this tour. This file would change it.") }
        if review.isNewerHere { return String(localized: "You already have this tour, and yours is newer.") }
        return String(localized: "You already have this tour.")
    }

    static func returning(_ conversations: Int) -> String {
        conversations == 1
            ? String(localized: "You had this tour before. Your conversation from it goes back with it.")
            : String(localized: "You had this tour before. Your \(conversations) conversations from it go back with it.")
    }

    /// What a change is about, shown above its line, or nil when the line says it all.
    static func name(of change: TourUpdate.Change) -> String? {
        if change.kind == .newLanguage {
            return change.name.isEmpty ? String(localized: "Not set") : SpokenLanguageCatalog.name(change.name)
        }
        return change.name.isEmpty ? nil : change.name
    }

    static func line(for change: TourUpdate.Change.Kind) -> String {
        switch change {
        case .newStop: return String(localized: "New stop")
        case .changedStop: return String(localized: "Changed stop")
        case .removedStop: return String(localized: "Removed stop")
        case .newOrder: return String(localized: "The stops are in a new order")
        case .newLanguage: return String(localized: "Language spoken")
        case .newDocument: return String(localized: "New document")
        case .changedDocument: return String(localized: "Changed document")
        case .removedDocument: return String(localized: "Removed document")
        case .newBooking: return String(localized: "New booking")
        case .changedBooking: return String(localized: "Changed booking")
        case .removedBooking: return String(localized: "Removed booking")
        case .bothBookings: return String(localized: "You both changed this booking. Yours stays as it is.")
        case .bothStops, .bothDocuments: return String(localized: "You both changed this. Yours stays and theirs is added beside it.")
        }
    }

    static func detail(of stop: ReceivedTour.Stop) -> String {
        let parts: [String?] = [
            stop.date?.formatted(date: .abbreviated, time: .omitted),
            documents(stop.documentIds.count),
            stop.spokenLanguage.map { SpokenLanguageCatalog.name($0) },
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private static func bookings(_ count: Int) -> String {
        count == 1 ? String(localized: "1 booking") : String(localized: "\(count) bookings")
    }

    private static func documents(_ count: Int) -> String {
        count == 1 ? String(localized: "1 document") : String(localized: "\(count) documents")
    }

    /// The days the stops cover, "12–16 May", with the year when it isn't this one.
    static func days(_ dates: [Date], now: Date, calendar: Calendar, locale: Locale) -> String? {
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let thisYear = calendar.isDate(first, equalTo: now, toGranularity: .year)
            && calendar.isDate(last, equalTo: now, toGranularity: .year)
        let formatter = DateIntervalFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateTemplate = thisYear ? "dMMM" : "dMMMy"
        return formatter.string(from: first, to: last)
    }

    static var noAI: String {
        String(localized: "You can read this tour and move through its stops now. To ask questions about it, set up an AI first.")
    }
}

private extension TourUpdate.Change.Kind {
    var isAboutABooking: Bool {
        switch self {
        case .newBooking, .changedBooking, .removedBooking, .bothBookings: return true
        case .newStop, .changedStop, .removedStop, .newOrder, .newLanguage, .newDocument, .changedDocument,
             .removedDocument, .bothStops, .bothDocuments: return false
        }
    }
}

private extension ReceivedTour {
    /// The tour under the file's own document ids, for saying which stops a document is for.
    var planForReading: TourPlan {
        let same = Dictionary(documents.map { ($0.id, $0.id) }, uniquingKeysWith: { first, _ in first })
        return plan(newIds: same, asSecondCopy: true)
    }
}

// MARK: - Reading a document that isn't on the phone yet

/// A document's text, drawn in pieces so a very long one doesn't hold up the screen.
private struct TourTextReader: View {
    let name: String
    let text: String

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(Array(TourTextPieces.split(text).enumerated()), id: \.offset) { _, piece in
                    Text(verbatim: piece)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .padding()
        }
        .navigationTitle(Text(verbatim: name))
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum TourTextPieces {
    /// `text` as pieces of whole lines, about `size` characters each. A line longer than that is cut.
    static func split(_ text: String, size: Int = 2_000) -> [String] {
        var pieces: [String] = []
        var current = ""
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if !current.isEmpty, current.count + line.count > size {
                pieces.append(current)
                current = ""
            }
            var rest = line
            while rest.count > size {
                pieces.append(String(rest.prefix(size)))
                rest = rest.dropFirst(size)
            }
            if !current.isEmpty { current += "\n" }
            current += String(rest)
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}
