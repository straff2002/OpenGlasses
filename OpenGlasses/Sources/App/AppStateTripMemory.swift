import Foundation

/// The end of a trip, asked about once (Plan OK P3).
struct TripMemoryQuestion: Identifiable, Equatable {
    let tourId: String
    let tourName: String
    let factCount: Int
    var id: String { tourId }
}

/// A tour's memory (Plan OK P3): what was kept for the trip, and what happens to it afterwards.
extension AppState {

    /// Raises the end-of-trip notice for the first tour that is due one. Called as the app comes to
    /// the front; a second tour is asked about the next time.
    func checkForEndedTrips(now: Date = Date()) {
        guard tripMemoryQuestion == nil, Config.userMemoryEnabled else { return }
        for persona in Config.savedPersonas {
            guard let plan = persona.tour else { continue }
            let facts = userMemory.entries(namespace: persona.id).count
            guard TripMemoryEnd.isDue(plan: plan, factCount: facts,
                                      answer: TripMemoryAnswers.answer(for: persona.id), now: now) else { continue }
            tripMemoryQuestion = TripMemoryQuestion(tourId: persona.id, tourName: persona.displayName, factCount: facts)
            // Shown once, whatever becomes of it. Unanswered, it waits on the tour's own screen.
            recordTripMemory(.asked, tourId: persona.id, plan: plan)
            return
        }
    }

    /// The facts stay with the tour, and it isn't asked about again unless its dates move.
    func keepTripMemory(tourId: String) {
        guard let plan = Config.savedPersonas.first(where: { $0.id == tourId })?.tour else { return }
        recordTripMemory(.kept, tourId: tourId, plan: plan)
        objectWillChange.send()
    }

    /// Lets go of everything kept for the trip. The tour, its documents and conversations stay.
    @discardableResult
    func forgetTripMemory(tourId: String) -> Int {
        userMemory.forgetAll(namespace: tourId)
    }

    private func recordTripMemory(_ state: TripMemoryEnd.Answer.State, tourId: String, plan: TourPlan) {
        guard let last = TripMemoryEnd.lastDay(of: plan) else { return }
        TripMemoryAnswers.save(.init(lastDay: last, state: state), for: tourId)
    }
}
