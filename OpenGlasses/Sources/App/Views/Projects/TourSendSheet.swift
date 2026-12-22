import SwiftUI

/// What "Send this tour" will send, before it is sent (Plan OG P1): the stops, every document
/// and booking with a switch to leave it out, a booking's reference with a switch that starts off, and
/// what the person who gets it can do with it. Then the share sheet.
struct TourSendSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let personaId: String
    @Binding var tour: TourPlan
    let store: DocumentStore
    var refusal: TourSharingPolicy.Refusal? = TourSharingPolicy.sending(medicalCompliance: Config.hipaaMode)

    @State private var leavingOut: Set<String> = []
    @State private var leavingOutBookings: Set<String> = []
    @State private var sendingReferences: Set<String> = []
    @State private var problem: String?
    @State private var sharing: ShareItem?

    private var documents: [DocumentStore.DocumentRef] { store.list(namespace: personaId) }

    var body: some View {
        NavigationStack {
            Form {
                if let refusal {
                    Section {
                        OGStatusLabel(refusal.sentence, kind: .warn)
                            .accessibilityIdentifier("tourSend.refused")
                    }
                } else {
                    sections
                }
            }
            .ogFormStyle()
            .navigationTitle("Send this tour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                let here = Set(documents.map(\.id))
                leavingOut = Set(tour.share?.leftOut ?? []).intersection(here)
                leavingOutBookings = Set(tour.share?.leftOutBookings ?? [])
                sendingReferences = Set(tour.share?.sentReferences ?? [])
            }
            .sheet(item: $sharing) { item in
                ShareSheet(items: item.items, onComplete: item.onComplete)
            }
        }
    }

    @ViewBuilder
    private var sections: some View {
        Section {
            ForEach(tour.stops) { stop in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: stop.title)
                    if let date = stop.date {
                        Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Stops (\(tour.stops.count))")
        }

        let documents = self.documents
        if !documents.isEmpty {
            Section {
                ForEach(documents) { document in
                    Toggle(isOn: Binding(
                        get: { !leavingOut.contains(document.id) },
                        set: { if $0 { leavingOut.remove(document.id) } else { leavingOut.insert(document.id) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: document.name)
                            Text(verbatim: TourDocumentUse.line(for: document.id, in: tour))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("tourSend.document")
                }
            } header: {
                Text("Documents (\(documents.count - leavingOut.count))")
            } footer: {
                Text("Switch off anything you don't want to send, such as a booking or a copy of a passport.")
            }
        }

        let bookings = TourSending.bookings(of: tour)
        if !bookings.isEmpty {
            Section {
                ForEach(bookings) { booking in
                    Toggle(isOn: included(booking.id, unless: $leavingOutBookings)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: BookingWording.title(booking))
                            Text(verbatim: BookingWording.detail(booking, stopTitle: BookingPlacement.stop(for: booking, in: tour)?.title))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("tourSend.booking")
                    if booking.reference != nil, !leavingOutBookings.contains(booking.id) {
                        Toggle(isOn: member(booking.id, of: $sendingReferences)) {
                            Text("Send its booking reference")
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityLabel(Text("Send the booking reference for \(BookingWording.title(booking))"))
                        .accessibilityIdentifier("tourSend.reference")
                    }
                }
            } header: {
                Text("Bookings (\(bookings.filter { !leavingOutBookings.contains($0.id) }.count))")
            } footer: {
                Text("A booking reference and a surname are often enough to change or cancel a booking, so send one only to someone you'd trust with that. A document you send can still have it in its text. Your seats are never sent. A booking with no name on it counts as theirs too: to say who one is for, change it on the tour's screen first.")
            }
        }

        Section {
            Button(action: send) {
                Text("Send").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.ogProminent)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .accessibilityIdentifier("tourSend.send")
            if let problem { OGStatusLabel(problem, kind: .error) }
        } footer: {
            Text("Anyone you send this to can read it, change it and send it on. Pictures in your PDFs don't travel, only their text. They open it in Avenkin, with an AI of their own.")
        }
    }

    /// On unless `id` is in `left`.
    private func included(_ id: String, unless left: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { !left.wrappedValue.contains(id) },
                set: { if $0 { left.wrappedValue.remove(id) } else { left.wrappedValue.insert(id) } })
    }

    private func member(_ id: String, of chosen: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { chosen.wrappedValue.contains(id) },
                set: { if $0 { chosen.wrappedValue.insert(id) } else { chosen.wrappedValue.remove(id) } })
    }

    private func send() {
        guard TourLock.canExport(tour) else {
            problem = ProjectExporter.ExportError.locked.localizedDescription
            return
        }
        let made = TourSending.file(name: name, plan: tour, documents: TourSending.sources(personaId: personaId, store: store),
                                    leavingOut: leavingOut, leavingOutBookings: leavingOutBookings,
                                    sendingReferences: sendingReferences)
        do {
            let (folder, url) = try TourSending.write(made.file)
            problem = nil
            sharing = ShareItem(items: [url]) { completed in
                try? FileManager.default.removeItem(at: folder)
                // A share that was cancelled isn't a new revision. The first one is remembered either
                // way: an app that says "cancelled" after sending would otherwise leave this tour with
                // another identity the next time, and a second copy on the other phone.
                if completed || tour.share == nil { tour.share = made.share }
                if completed { dismiss() }
            }
        } catch TourFileCodec.Refusal.tooLarge {
            problem = String(localized: "This tour is too large to send as one file. Leave out some of its documents.")
        } catch let refusal as TourFileCodec.Refusal {
            problem = refusal.sentence
        } catch {
            problem = String(localized: "The tour file couldn't be written. Try again.")
        }
    }
}
