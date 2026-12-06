import Foundation

/// Saving a tour's changes and keeping the active copy in step (Plan NV P1).
///
/// The persona list in `Config` is what the document tool reads and what a bundle exports; the
/// active persona is the copy the prompt builders and the Home card read. A change has to reach
/// both, or the Home card would say one stop while a search used another.
extension AppState {

    /// Saves `plan` as the tour of the persona with `id` (nil makes it an ordinary persona again),
    /// and mirrors it onto the active persona when that is the one.
    func setTour(_ plan: TourPlan?, forPersonaId id: String) {
        var personas = Config.savedPersonas
        if let index = personas.firstIndex(where: { $0.id == id }) {
            personas[index].tour = plan
            Config.setSavedPersonas(personas)
        }
        if activePersona?.id == id { activePersona?.tour = plan }
    }

    /// Moves the active tour's current stop by `delta` (-1 back, 1 next). Nothing happens when the
    /// active persona is not a tour.
    func stepTour(by delta: Int) {
        guard let persona = activePersona, let tour = persona.tour else { return }
        var moved = tour.stepped(by: delta)
        moved.markHandMoved()
        setTour(moved, forPersonaId: persona.id)
    }

    /// Makes today's planned stop current, unless the person moved it by hand today (Plan NV P2).
    /// Called as Home shows the tour and as a tour is put to use.
    func refreshTourForToday() {
        guard let persona = activePersona, let tour = persona.tour else { return }
        let today = tour.applyingToday(Date())
        if today != tour { setTour(today, forPersonaId: persona.id) }
    }
}
