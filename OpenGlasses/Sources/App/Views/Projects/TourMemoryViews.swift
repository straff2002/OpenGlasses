import SwiftUI

// A tour's memory on the phone (Plan OK P3): what was kept for the trip, on the tour's screen, and
// the one question asked when the trip is over.

struct TourMemorySection: View {
    @EnvironmentObject private var appState: AppState
    let tourId: String
    let plan: TourPlan
    @ObservedObject var memory: SemanticMemoryStore
    @State private var confirmingForget = false

    /// How many facts the section shows itself; the rest are one tap away.
    private static let shown = 5

    var body: some View {
        let facts = memory.entries(namespace: tourId).map(SemanticFactSource.fact(for:))
        if !facts.isEmpty || Config.userMemoryEnabled {
            Section {
                if facts.isEmpty {
                    Text("Nothing yet. While this tour is in use, say \u{201C}remember our room is 412\u{201D}.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(facts.prefix(Self.shown)) { fact in
                    Text(verbatim: fact.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tourMemory.fact")
                }
                if isWaiting(facts.count) {
                    Button { appState.keepTripMemory(tourId: tourId) } label: {
                        Label("Keep these with the tour", systemImage: "checkmark.circle")
                    }
                    .accessibilityIdentifier("tourMemory.keep")
                    Button(role: .destructive) { confirmingForget = true } label: {
                        Label("Forget these", systemImage: "trash")
                    }
                    .accessibilityIdentifier("tourMemory.forget")
                    .confirmationDialog("Forget what was kept for this trip?", isPresented: $confirmingForget, titleVisibility: .visible) {
                        Button("Forget these", role: .destructive) { appState.forgetTripMemory(tourId: tourId) }
                    } message: {
                        Text("The tour, its documents and its conversations stay.")
                    }
                }
                if !facts.isEmpty {
                    NavigationLink {
                        MemoryView(model: appState.memoryFacts.makeScreenModel(trip: tourId))
                    } label: {
                        Label("Correct or forget one…", systemImage: "brain.head.profile")
                    }
                    .accessibilityIdentifier("tourMemory.all")
                }
            } header: {
                Text("Remembered for this trip (\(facts.count))")
            } footer: {
                if isWaiting(facts.count) {
                    Text("This trip is over. Keep these, or forget them. Facts about you are kept separately and stay.")
                } else {
                    Text("Kept only for this trip, on this phone. Facts about you, like an allergy, are kept for every conversation.")
                }
            }
        }
    }

    private func isWaiting(_ count: Int) -> Bool {
        TripMemoryEnd.isWaiting(plan: plan, factCount: count, answer: TripMemoryAnswers.answer(for: tourId), now: Date())
    }
}

/// Asks once, as the app comes to the front after a trip, what to do with what was kept for it.
struct TripMemoryHost: View {
    @ObservedObject var appState: AppState
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Color.clear
            .onAppear { appState.checkForEndedTrips() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { appState.checkForEndedTrips() }
            }
            .alert(Text("Your trip is over"),
                   isPresented: Binding(get: { appState.tripMemoryQuestion != nil },
                                        set: { if !$0 { appState.tripMemoryQuestion = nil } }),
                   presenting: appState.tripMemoryQuestion) { question in
                Button("Keep them") { appState.keepTripMemory(tourId: question.tourId) }
                Button("Forget them", role: .destructive) { appState.forgetTripMemory(tourId: question.tourId) }
                Button("Decide later", role: .cancel) {}
            } message: { question in
                Text(verbatim: TripMemoryLines.question(question))
            }
    }
}

extension TripMemoryLines {
    static func question(_ question: TripMemoryQuestion) -> String {
        guard question.factCount != 1 else {
            return String(localized: "One fact was kept for \(question.tourName). Keep it with the tour, or forget it? Facts about you stay either way.",
                          comment: "Alert after a trip ends, when one fact was remembered for the trip. The value is the tour's name.")
        }
        return String(localized: "\(question.factCount) facts were kept for \(question.tourName). Keep them with the tour, or forget them? Facts about you stay either way.",
               comment: "Alert after a trip ends. The first value is how many facts were remembered for the trip, the second is the tour's name.")
    }
}
