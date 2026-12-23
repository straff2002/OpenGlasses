import SwiftUI

/// The sheet for a boarding pass or booking email opened from Wallet, Mail, Files or the share sheet
/// (Plan OK P1): which tour it goes on, then what was read, and one button that keeps it.
struct BookingFileHost: View {
    @ObservedObject var service: BookingFileService
    @ObservedObject var appState: AppState

    var body: some View {
        Color.clear
            .sheet(isPresented: Binding(get: { service.stage != .idle },
                                        set: { if !$0 { service.dismiss() } })) {
                BookingFileSheet(service: service)
                    .environmentObject(appState)
            }
    }
}

@MainActor
struct BookingFileSheet: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var service: BookingFileService
    @State private var chosenTour: Persona?
    @State private var opened: Persona?

    private var tours: [Persona] { BookingFileService.tours(in: Config.savedPersonas) }

    var body: some View {
        NavigationStack {
            Form {
                switch service.stage {
                case .idle:
                    EmptyView()
                case .refused(let sentence):
                    Section {
                        OGStatusLabel(sentence, kind: .error)
                            .accessibilityIdentifier("bookingFile.refused")
                    }
                case .reviewing(let review):
                    chooser(review)
                case .kept(let kept):
                    Section {
                        OGStatusLabel(kept.count == 1 ? "1 booking was added to \(kept.tourName)."
                                      : "\(kept.count) bookings were added to \(kept.tourName).", kind: .ok)
                            .accessibilityIdentifier("bookingFile.kept")
                        Button("Open the tour") {
                            opened = Config.savedPersonas.first { $0.id == kept.personaId }
                        }
                        .accessibilityIdentifier("bookingFile.open")
                    }
                }
            }
            .ogFormStyle()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(service.stage == .idle || isDone ? "Done" : "Cancel") { service.dismiss() }
                        .disabled(service.isBusy)
                        .accessibilityIdentifier("bookingFile.close")
                }
            }
            .navigationDestination(isPresented: Binding(get: { chosenTour != nil }, set: { if !$0 { chosenTour = nil } })) {
                if let persona = chosenTour, case .reviewing(let review) = service.stage, let tour = persona.tour {
                    BookingReviewForm(source: source(review), found: review.found.reading.bookings,
                                      incomplete: review.found.reading.incomplete, tour: tour,
                                      unread: [review.found.unread].compactMap { $0 }, asker: appState.bookingModel,
                                      onKeep: { bookings, start in
                                          Task {
                                              await service.keep(bookings, startingOn: start, onto: persona,
                                                                 store: appState.documentStore,
                                                                 save: { plan, id in appState.setTour(plan, forPersonaId: id) })
                                              chosenTour = nil
                                          }
                                      },
                                      isBusy: service.isBusy)
                }
            }
            .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
                if let opened { ProjectDetailView(project: opened) }
            }
        }
        .interactiveDismissDisabled(service.isBusy)
    }

    private var isDone: Bool {
        if case .kept = service.stage { return true }
        if case .refused = service.stage { return true }
        return false
    }

    private var title: LocalizedStringKey {
        if case .reviewing(let review) = service.stage, review.found.kind == .walletPass { return "Boarding pass" }
        return "Booking"
    }

    private func source(_ review: BookingFileService.Review) -> String {
        review.found.document?.name ?? review.fileName
    }

    /// Whether the wearer's model may look for a booking in a file none was read from.
    private func canAsk(_ review: BookingFileService.Review) -> Bool {
        guard review.found.unread != nil, case .available = appState.bookingModel.availability() else { return false }
        return true
    }

    @ViewBuilder private func chooser(_ review: BookingFileService.Review) -> some View {
        let count = review.found.reading.bookings.count
        Section {
            Text(verbatim: source(review))
            Text(count == 0 ? "No booking was read from it."
                 : count == 1 ? "1 booking was read from it." : "\(count) bookings were read from it.")
                .accessibilityIdentifier("bookingFile.summary")
        }
        if count > 0 || canAsk(review) {
            if tours.isEmpty {
                Section {
                    Text("Bookings go on a tour, and there's no tour on this phone that can be changed. Make one in Personas, then open this again.")
                        .accessibilityIdentifier("bookingFile.noTour")
                }
            } else {
                Section {
                    ForEach(tours) { persona in
                        Button { chosenTour = persona } label: {
                            HStack {
                                Text(verbatim: persona.displayName).foregroundStyle(Color(.label))
                                Spacer()
                                Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bookingFile.tour")
                    }
                } header: {
                    Text("Add to which tour?")
                } footer: {
                    Text(count > 0 ? "Nothing is kept until you choose what to keep on the next screen. Everything stays on this phone."
                         : "On the next screen your AI model can look for a booking in it. Nothing is sent or kept until you choose to.")
                }
            }
        } else if review.found.reading.incomplete > 0 {
            Section {
                Text("Something in it looked like a booking but was missing what it needs. You can type it in on the tour's screen.")
            }
        }
    }
}
