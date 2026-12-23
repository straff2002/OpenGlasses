import SwiftUI
import UIKit

// A tour's bookings on the phone (Plan OK P1): the Bookings section of the tour's screen, the
// review of what was read before anything is kept, one booking's screen, and the form for typing
// one in. The project screen owns every sheet (a sheet on a Section does not present reliably
// inside a List); these views only ask for them.

// MARK: - The section

struct TourBookingsSection: View {
    let tour: TourPlan
    var onShow: (TourBooking) -> Void
    var onFindInDocuments: () -> Void
    var onAddFile: () -> Void
    var onType: () -> Void
    var onAddAllToCalendar: () -> Void
    var onReminders: () -> Void
    var hasDocuments: Bool

    var body: some View {
        let placed = BookingPlacement.placed(tour)
        let notInCalendar = tour.bookings.filter { $0.calendarEventId == nil }.count
        Section {
            if placed.isEmpty {
                Text("No bookings yet. Add a boarding pass or a booking email, find them in this tour's documents, or type one in.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(placed, id: \.booking.id) { item in
                Button { onShow(item.booking) } label: {
                    BookingRow(booking: item.booking, stopTitle: item.stopId.flatMap { id in tour.stops.first { $0.id == id }?.title })
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tourBookings.booking")
            }
            if hasDocuments {
                Button(action: onFindInDocuments) {
                    Label("Find bookings in this tour's documents", systemImage: "doc.text.magnifyingglass")
                }
                .accessibilityIdentifier("tourBookings.find")
            }
            Button(action: onAddFile) {
                Label("Add a boarding pass or booking email…", systemImage: "wallet.pass")
            }
            .accessibilityIdentifier("tourBookings.addFile")
            Button(action: onType) {
                Label("Type in a booking…", systemImage: "square.and.pencil")
            }
            .accessibilityIdentifier("tourBookings.type")
            if !placed.isEmpty {
                if notInCalendar > 0 {
                    Button(action: onAddAllToCalendar) {
                        Label(notInCalendar == placed.count ? "Add all bookings to Calendar" : "Add the other bookings to Calendar",
                              systemImage: "calendar.badge.plus")
                    }
                    .accessibilityIdentifier("tourBookings.calendar")
                }
                Button(action: onReminders) {
                    Label("Trip reminders…", systemImage: "bell")
                }
                .accessibilityIdentifier("tourBookings.reminders")
            }
        } header: {
            Text("Bookings (\(placed.count))")
        } footer: {
            Text("Each booking sits on the stop dated for its day, at the place it happens. Times are as booked, on that place's clock. While this tour is in use, today's bookings or the next one, and the next for anyone else you've named, go to your AI model with your questions, without references or seats.")
        }
    }
}

struct BookingRow: View {
    let booking: TourBooking
    let stopTitle: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: BookingWording.symbol(for: booking))
                .foregroundStyle(.secondary)
                .frame(minWidth: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: BookingWording.title(booking)).foregroundStyle(Color(.label))
                Text(verbatim: BookingWording.detail(booking, stopTitle: stopTitle))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: BookingWording.kindName(booking) + ", " + BookingWording.title(booking)
                                 + ", " + BookingWording.detail(booking, stopTitle: stopTitle)))
    }
}

// MARK: - Review

/// What was read, before anything is kept: each booking with the day it lands on, ticked to keep.
/// A booking already on the tour is shown and can't be kept twice. When the tour has no dates and a
/// flight is among them, it offers to start the trip on the day the flight lands.
struct BookingReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let source: String
    let found: [TourBooking]
    let incomplete: Int
    let tour: TourPlan
    var unread: [BookingModelReader.Document] = []
    var asker: BookingModelAsker?
    var onKeep: ([TourBooking], Date?) -> Void

    var body: some View {
        NavigationStack {
            BookingReviewForm(source: source, found: found, incomplete: incomplete, tour: tour,
                              unread: unread, asker: asker,
                              onKeep: { bookings, start in
                                  onKeep(bookings, start)
                                  dismiss()
                              },
                              onCancel: { dismiss() })
        }
    }
}

/// The review's form, inside a sheet's own navigation: the tour's screen puts it in a sheet, and a
/// file opened from outside pushes it after its tour is chosen.
struct BookingReviewForm: View {
    let source: String
    let tour: TourPlan
    /// The documents no booking was read from. The wearer's model may be asked about each (Plan OK P4).
    let unread: [BookingModelReader.Document]
    let asker: BookingModelAsker?
    /// Keeps the ticked bookings, and starts the trip on the day given.
    var onKeep: ([TourBooking], Date?) -> Void
    var onCancel: (() -> Void)?
    var isBusy = false

    @State private var found: [TourBooking]
    @State private var incomplete: Int
    @State private var chosen: Set<String>
    @State private var startsTrip = false
    @State private var checks: [String: [BookingModelReader.Check]] = [:]
    @State private var asking: BookingModelReader.Document?
    /// What came of each document asked about, by its id.
    @State private var asked: [String: BookingModelFlow.Outcome] = [:]

    init(source: String, found: [TourBooking], incomplete: Int, tour: TourPlan,
         unread: [BookingModelReader.Document] = [], asker: BookingModelAsker? = nil,
         onKeep: @escaping ([TourBooking], Date?) -> Void, onCancel: (() -> Void)? = nil, isBusy: Bool = false) {
        self.source = source
        self.tour = tour
        self.unread = unread
        self.asker = asker
        self.onKeep = onKeep
        self.onCancel = onCancel
        self.isBusy = isBusy
        _found = State(initialValue: found.sorted(by: BookingPlacement.startsBefore))
        _incomplete = State(initialValue: incomplete)
        _chosen = State(initialValue: Set(found.filter { !tour.keeps($0) }.map(\.id)))
    }

    private var suggestedStart: Date? {
        var plan = tour
        plan.addBookings(found.filter { chosen.contains($0.id) })
        guard let day = BookingPlacement.suggestedStart(for: plan) else { return nil }
        return TourDay.date(from: day.dayString)
    }

    var body: some View {
        Form {
            Section {
                if found.isEmpty {
                    Text("No booking was found. A flight is kept only with its number, both airports and a date, and nothing less is guessed.")
                        .accessibilityIdentifier("bookingReview.none")
                }
                ForEach(found) { booking in
                    let kept = tour.keeps(booking)
                    let open = checks[booking.id] ?? []
                    Toggle(isOn: Binding(get: { chosen.contains(booking.id) },
                                         set: { if $0 { chosen.insert(booking.id) } else { chosen.remove(booking.id) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: BookingWording.kindName(booking) + " · " + BookingWording.title(booking))
                            Text(verbatim: BookingWording.detail(booking, stopTitle: BookingPlacement.stop(for: booking, in: tour)?.title))
                                .font(.caption).foregroundStyle(.secondary)
                            if kept {
                                Text("Already on this tour").font(.caption).foregroundStyle(.secondary)
                            } else {
                                // By position: a flight's two airports can need the same check.
                                ForEach(open.indices, id: \.self) { index in
                                    Text(verbatim: BookingModelWording.check(open[index])).font(.caption).foregroundStyle(Color(.label))
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .disabled(kept)
                    .accessibilityIdentifier("bookingReview.booking")
                }
            } header: {
                Text(verbatim: source)
            } footer: {
                if incomplete > 0 {
                    Text(incomplete == 1
                         ? "One more looked like a booking but was missing something it needs, so it wasn't read. You can type it in."
                         : "\(incomplete) more looked like bookings but were missing something they need, so they weren't read. You can type them in.")
                }
            }

            unreadSection

            if let start = suggestedStart {
                Section {
                    Toggle(isOn: $startsTrip) {
                        Text("Start the trip on \(start.formatted(date: .complete, time: .omitted))")
                    }
                    .accessibilityIdentifier("bookingReview.startTrip")
                } footer: {
                    Text("The day the first flight lands. Every stop is dated from it, and you can change it later.")
                }
            }
        }
        .ogFormStyle()
        .navigationTitle("Bookings found")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onCancel {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Keep") {
                    onKeep(found.filter { chosen.contains($0.id) && !tour.keeps($0) },
                           startsTrip ? suggestedStart : nil)
                }
                .disabled(chosen.isEmpty || isBusy)
                .accessibilityIdentifier("bookingReview.keep")
            }
        }
        .navigationDestination(item: $asking) { document in
            if let asker {
                BookingModelAskView(document: document, asker: asker) { take($0, from: document) }
            }
        }
    }

    // MARK: Asking the wearer's model (Plan OK P4)

    @ViewBuilder private var unreadSection: some View {
        if let asker, !unread.isEmpty {
            Section {
                switch asker.availability() {
                case .refused(let refusal):
                    Text(verbatim: BookingModelWording.refusal(refusal))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("bookingReview.modelRefused")
                case .available:
                    ForEach(unread) { document in
                        Button { asking = document } label: { UnreadDocumentRow(document: document, outcome: asked[document.id]) }
                            .buttonStyle(.plain)
                            .disabled(isDone(document))
                            .accessibilityIdentifier("bookingReview.unread")
                    }
                }
            } header: {
                Text("Nothing read from")
            } footer: {
                if case .available = asker.availability() {
                    Text("Your AI model can look for bookings in one document at a time. You see what is sent before anything is.")
                }
            }
        }
    }

    /// A document that was read is asked about once; one whose model didn't answer may be tried again.
    private func isDone(_ document: BookingModelReader.Document) -> Bool {
        switch asked[document.id] {
        case .found, .nothing: return true
        case .noAnswer, .refused, nil: return false
        }
    }

    /// Puts what the model found into the review. One the document leaves open is not ticked.
    private func take(_ outcome: BookingModelFlow.Outcome, from document: BookingModelReader.Document) {
        asked[document.id] = outcome
        guard case .found(let acceptance) = outcome else { return }
        let new = acceptance.bookings.filter { booking in !found.contains { $0.details.sameTrip(as: booking.details) } }
        found = (found + new).sorted(by: BookingPlacement.startsBefore)
        incomplete = max(0, incomplete - document.incomplete)
        for booking in new {
            checks[booking.id] = acceptance.checks[booking.id]
            if checks[booking.id] == nil, !tour.keeps(booking) { chosen.insert(booking.id) }
        }
    }
}

private struct UnreadDocumentRow: View {
    let document: BookingModelReader.Document
    let outcome: BookingModelFlow.Outcome?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: document.name).foregroundStyle(Color(.label))
                if let outcome {
                    Text(verbatim: BookingModelWording.outcome(outcome) ?? String(localized: "Bookings were found in it."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One document, what asking about it sends and to whom, and the button that asks (Plan OK P4). It
/// goes back to the review when a booking was found, and says so here when none was.
struct BookingModelAskView: View {
    @Environment(\.dismiss) private var dismiss
    let document: BookingModelReader.Document
    let asker: BookingModelAsker
    var onOutcome: (BookingModelFlow.Outcome) -> Void

    @State private var isAsking = false
    @State private var outcome: BookingModelFlow.Outcome?

    var body: some View {
        let availability = asker.availability()
        Form {
            Section {
                switch availability {
                case .available(let provider, let onDevice):
                    if let sent = BookingModelReader.sent(for: document, onDevice: onDevice) {
                        Text(verbatim: BookingModelWording.disclosure(provider: provider, onDevice: onDevice, sent: sent))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("bookingModel.disclosure")
                        if let cut = BookingModelWording.cut(sent) {
                            Text(verbatim: cut).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if outcome != .nothing {
                        Button { ask(availability) } label: {
                            HStack {
                                Text(verbatim: TourDraftWording.workItOutButton(provider: provider))
                                    .fixedSize(horizontal: false, vertical: true)
                                if isAsking {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isAsking)
                        .accessibilityIdentifier("bookingModel.ask")
                    }
                case .refused(let refusal):
                    Text(verbatim: BookingModelWording.refusal(refusal)).fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text(verbatim: document.name)
            }
            if let outcome, let words = BookingModelWording.outcome(outcome) {
                Section {
                    OGStatusLabel(words, kind: .warn)
                        .accessibilityIdentifier("bookingModel.outcome")
                }
            }
        }
        .ogFormStyle()
        .navigationTitle("Find a booking")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isAsking)
        .interactiveDismissDisabled(isAsking)
    }

    private func ask(_ disclosed: BookingModelReader.Availability) {
        isAsking = true
        outcome = nil
        Task {
            let result = await BookingModelFlow.workItOut(document, disclosed: disclosed, asker: asker)
            isAsking = false
            outcome = result
            onOutcome(result)
            if case .found = result { dismiss() }
        }
    }
}

// MARK: - One booking

struct BookingDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let booking: TourBooking
    let stopTitle: String?
    let documentName: String?
    var onSave: (TourBooking) -> Void
    /// Deletes the booking, and its calendar event too when that was chosen.
    var onDelete: (_ alsoFromCalendar: Bool) -> Void
    var onOpenDocument: (() -> Void)?
    /// Adds the booking to the calendar, and gives what went wrong, if anything did.
    var onAddToCalendar: () async -> String?

    @State private var confirmingDelete = false
    @State private var isAddingToCalendar = false
    @State private var calendarProblem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(BookingWording.kindName(booking)) {
                        Text(verbatim: BookingWording.title(booking))
                    }
                    LabeledContent("Day of the trip") {
                        Text(verbatim: stopTitle ?? String(localized: "On no stop's day"))
                    }
                    if let traveller = booking.traveller {
                        LabeledContent("Who it's for") { Text(verbatim: traveller) }
                            .accessibilityIdentifier("bookingDetail.traveller")
                    }
                }
                details
                if let reference = booking.reference {
                    Section {
                        LabeledContent("Booking reference") { Text(verbatim: reference).textSelection(.enabled) }
                    } footer: {
                        Text("Said only when you ask about this booking, and never sent with every question.")
                    }
                }
                calendarSection
                Section {
                    if let documentName, let onOpenDocument {
                        Button {
                            dismiss()
                            onOpenDocument()
                        } label: {
                            Label("Open \(documentName)", systemImage: "doc.text")
                        }
                    }
                    NavigationLink {
                        BookingEditorView(draft: BookingDraft(booking), existing: booking) { changed in
                            onSave(changed)
                            dismiss()
                        }
                    } label: {
                        Label("Change", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("bookingDetail.change")
                    Button("Delete this booking", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("bookingDetail.delete")
                } footer: {
                    Text(origin)
                }
            }
            .ogFormStyle()
            .navigationTitle(BookingWording.kindName(booking))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete this booking?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                if booking.calendarEventId == nil {
                    Button("Delete", role: .destructive) { delete(alsoFromCalendar: false) }
                } else {
                    Button("Delete here and in Calendar", role: .destructive) { delete(alsoFromCalendar: true) }
                    Button("Delete here only", role: .destructive) { delete(alsoFromCalendar: false) }
                }
            } message: {
                Text("The document it was read from stays in the tour.")
            }
        }
    }

    private func delete(alsoFromCalendar: Bool) {
        onDelete(alsoFromCalendar)
        dismiss()
    }

    private var calendarSection: some View {
        Section {
            if booking.calendarEventId != nil {
                Label("Added to your calendar", systemImage: "calendar")
                    .accessibilityIdentifier("bookingDetail.inCalendar")
            } else {
                Button {
                    isAddingToCalendar = true
                    Task {
                        calendarProblem = await onAddToCalendar()
                        isAddingToCalendar = false
                    }
                } label: {
                    Label("Add to Calendar", systemImage: "calendar.badge.plus")
                }
                .disabled(isAddingToCalendar)
                .accessibilityIdentifier("bookingDetail.addToCalendar")
            }
            if let calendarProblem { OGStatusLabel(calendarProblem, kind: .warn) }
        } footer: {
            Text(booking.calendarEventId != nil
                 ? "Changing the booking here changes the event too."
                 : "The event has the times, the place and the tour's name, without the booking reference or your seat.")
        }
    }

    private var origin: String {
        switch booking.origin {
        case .walletPass: return String(localized: "Read from a boarding pass.")
        case .emailMarkup: return String(localized: "Read from a booking email.")
        case .text: return String(localized: "Read from a document's text.")
        case .model: return String(localized: "Found in a document by your AI model.")
        case .typed: return String(localized: "Typed in.")
        case .received: return String(localized: "Came with the tour somebody sent you.")
        }
    }

    @ViewBuilder private var details: some View {
        switch booking.details {
        case .flight(let flight):
            Section {
                LabeledContent("Flight") { FlightNumberText(designator: flight.designator) }
                if let airline = flight.airlineName { LabeledContent("Airline") { Text(verbatim: airline) } }
                timeRow("Leaves", flight.departure, airport: flight.departureAirport)
                if let terminal = flight.departureTerminal { LabeledContent("Terminal") { Text(verbatim: terminal) } }
                if let arrival = flight.arrival { timeRow("Lands", arrival, airport: flight.arrivalAirport) }
                if let gate = flight.gate { LabeledContent("Gate") { Text(verbatim: gate) } }
                if let seat = flight.seat { LabeledContent("Seat") { Text(verbatim: seat) } }
                if let group = flight.boardingGroup { LabeledContent("Boarding group") { Text(verbatim: group) } }
            } footer: {
                Text("Times are as booked. Tap the flight number for its status from Apple, where your phone offers it, and check your airline for changes.")
            }
        case .stay(let stay):
            Section {
                if let address = stay.address { LabeledContent("Address") { Text(verbatim: address) } }
                timeRow("Check-in", stay.checkIn, airport: nil)
                if let checkOut = stay.checkOut { timeRow("Check-out", checkOut, airport: nil) }
            }
        case .groundTransport(let transport):
            Section {
                if let name = transport.operatorName { LabeledContent("Operated by") { Text(verbatim: name) } }
                if let from = transport.from { LabeledContent("Leaves from") { Text(verbatim: from) } }
                if let to = transport.to { LabeledContent("Goes to") { Text(verbatim: to) } }
                timeRow("Leaves", transport.departure, airport: nil)
                if let arrival = transport.arrival { timeRow("Arrives", arrival, airport: nil) }
            }
        case .ticket(let ticket):
            Section {
                if let place = ticket.place { LabeledContent("Where") { Text(verbatim: place) } }
                timeRow("Date and time", ticket.time, airport: nil)
            }
        }
    }

    private func timeRow(_ title: LocalizedStringKey, _ time: BookingTime, airport: String?) -> some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: BookingWording.time(time))
                Text(verbatim: BookingWording.clock(time, airport: airport)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// A flight number the system's data detection reads, so a tap opens Apple's flight card where the
/// phone offers one (decision 1, option 2). On the screen only; nothing is looked up by the app.
struct FlightNumberText: UIViewRepresentable {
    let designator: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = [.flightNumber]
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textAlignment = .right
        view.setContentHuggingPriority(.required, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != designator { view.text = designator }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? .greatestFiniteMagnitude
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

// MARK: - Typing one in

/// The form for a booking typed in, or one being changed. Its own sheet for a new one; pushed from a
/// booking's screen to change it.
struct BookingEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onSave: (TourBooking) -> Void

    var body: some View {
        NavigationStack {
            BookingEditorView(draft: BookingDraft(), existing: nil) { booking in
                onSave(booking)
                dismiss()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

struct BookingEditorView: View {
    @State var draft: BookingDraft
    let existing: TourBooking?
    var onSave: (TourBooking) -> Void

    private var problems: [BookingDraft.Problem] { draft.problems() }

    var body: some View {
        Form {
            if existing == nil {
                Section {
                    Picker("Kind", selection: $draft.kind) {
                        Text("Flight").tag(TourBooking.Kind.flight)
                        Text("Stay").tag(TourBooking.Kind.stay)
                        Text("Train, bus, ferry or car").tag(TourBooking.Kind.groundTransport)
                        Text("Ticket").tag(TourBooking.Kind.ticket)
                    }
                    .accessibilityIdentifier("bookingEditor.kind")
                }
            }
            fields
            Section {
                TextField("Who it's for, like Mum (optional)", text: $draft.traveller)
                    .accessibilityIdentifier("bookingEditor.traveller")
            } footer: {
                Text("Leave it empty for your own. The name is in this booking's reminders, and goes to your AI model with it.")
            }
            Section {
                TextField("Booking reference (optional)", text: $draft.reference)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            } footer: {
                Text("Said only when you ask about this booking.")
            }
            if let problem = problems.first {
                Section {
                    OGStatusLabel(message(for: problem), kind: .warn)
                        .accessibilityIdentifier("bookingEditor.problem")
                }
            }
        }
        .ogFormStyle()
        .navigationTitle(existing == nil ? "New booking" : "Change booking")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if let booking = draft.booking(replacing: existing) { onSave(booking) }
                }
                .disabled(!problems.isEmpty)
                .accessibilityIdentifier("bookingEditor.save")
            }
        }
    }

    @ViewBuilder private var fields: some View {
        switch draft.kind {
        case .flight:
            Section {
                TextField("Flight number, like NZ 123", text: $draft.flightNumber)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                TextField("From airport code, like AKL", text: $draft.from)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                TextField("To airport code", text: $draft.to)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
            }
            times(start: "Leaves", end: "Lands", endToggle: "Landing time known")
        case .stay:
            Section {
                TextField("Name of the place", text: $draft.name)
                TextField("Address (optional)", text: $draft.place)
            }
            times(start: "Check-in", end: "Check-out", endToggle: "Check-out day known")
        case .groundTransport:
            Section {
                Picker("Kind", selection: $draft.mode) {
                    Text("Train").tag(TourBooking.GroundTransport.Mode.train)
                    Text("Bus").tag(TourBooking.GroundTransport.Mode.bus)
                    Text("Ferry").tag(TourBooking.GroundTransport.Mode.ferry)
                    Text("Car hire").tag(TourBooking.GroundTransport.Mode.carHire)
                    Text("Other").tag(TourBooking.GroundTransport.Mode.other)
                }
                TextField("Operator (optional)", text: $draft.name)
                TextField("Train number or service (optional)", text: $draft.service)
                TextField("Leaves from", text: $draft.from)
                TextField("Goes to", text: $draft.to)
            }
            times(start: "Leaves", end: "Arrives", endToggle: "Arrival time known")
        case .ticket:
            Section {
                TextField("What it's for", text: $draft.name)
                TextField("Where (optional)", text: $draft.place)
            }
            times(start: "Date and time", end: nil, endToggle: nil)
        }
    }

    private func times(start: LocalizedStringKey, end: LocalizedStringKey?, endToggle: LocalizedStringKey?) -> some View {
        Section {
            DatePicker(start, selection: $draft.start,
                       displayedComponents: Self.components(draft.startHasTime))
            Toggle("Time of day known", isOn: $draft.startHasTime)
            if let end, let endToggle {
                Toggle(endToggle, isOn: $draft.hasEnd)
                if draft.hasEnd {
                    DatePicker(end, selection: $draft.end,
                               displayedComponents: Self.components(draft.endHasTime))
                    Toggle("Time of day known", isOn: $draft.endHasTime)
                }
            }
        } footer: {
            Text(draft.kind == .flight
                 ? "Times as on the booking, on each airport's clock. The phone's own time zone doesn't change them."
                 : "Times as on the booking, on the clock where it happens.")
        }
    }

    private static func components(_ withTime: Bool) -> DatePickerComponents {
        withTime ? [.date, .hourAndMinute] : .date
    }

    private func message(for problem: BookingDraft.Problem) -> LocalizedStringKey {
        switch problem {
        case .flightNumber: return "A flight number is the airline's two characters and up to four digits, like NZ 123."
        case .airport: return "Both airports are three-letter codes, like AKL, and they are different."
        case .name: return "Give it a name."
        case .endBeforeStart: return "It ends before it starts."
        }
    }
}
