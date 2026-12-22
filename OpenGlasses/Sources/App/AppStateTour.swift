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
            // A signed tour keeps its stops, documents and terms: only where it is (the current
            // stop) may change, and it can't be turned back into an ordinary persona (Plan NV).
            if let saved = personas[index].tour, saved.provenance != nil {
                guard let plan, plan.sameContent(as: saved) else { return }
            }
            personas[index].tour = plan
            Config.setSavedPersonas(personas)
        }
        if activePersona?.id == id { activePersona?.tour = plan }
    }

    /// The language spoken where this persona's tour is now, or nil when it isn't a tour in use
    /// (a signed tour past its term is not).
    func tourSpokenLanguage(_ persona: Persona?) -> String? {
        guard let tour = persona?.tour, TourLock.isUsable(tour) else { return nil }
        return tour.currentSpokenLanguage
    }

    /// Moves the active tour's current stop by `delta` (-1 back, 1 next). Nothing happens when the
    /// active persona is not a tour.
    func stepTour(by delta: Int) {
        guard let persona = activePersona, let tour = persona.tour, TourLock.isUsable(tour) else { return }
        var moved = tour.stepped(by: delta)
        moved.markHandMoved()
        setTour(moved, forPersonaId: persona.id)
    }

    /// Makes today's planned stop current, unless the person moved it by hand today (Plan NV P2).
    /// Called as Home shows the tour and as a tour is put to use.
    func refreshTourForToday() {
        guard let persona = activePersona, let tour = persona.tour else { return }
        let now = Date()
        // Note the clock first, so a signed tour's term can't be revived by setting it back.
        let today = tour.advancingClock(to: now).applyingToday(now)
        if today != tour { setTour(today, forPersonaId: persona.id) }
    }

    /// Takes a tour off the phone with every document it holds and every fact kept for the trip
    /// (Plan OK P3), and stops using it if it was in use.
    /// Its conversations stay in History, and go back with it if it is sent here again.
    func removeTour(_ persona: Persona) {
        // Read from the saved copy: a screen's own may be from before it was first sent.
        RemovedTours.remember(Config.savedPersonas.first { $0.id == persona.id } ?? persona)
        if activePersona?.id == persona.id { activePersona = nil }
        ProjectExporter.removeTour(persona, from: documentStore)
        userMemory.forgetAll(namespace: persona.id)
        TripMemoryAnswers.save(nil, for: persona.id)
    }

    /// Stops using the active tour. The tour stays saved; the phone goes back to no persona.
    func stopUsingTour() {
        guard activePersona?.tour != nil else { return }
        activePersona = nil
    }

    /// Makes the tour with this persona id the active one, as "Use this tour now" does.
    func startTour(personaId id: String) {
        guard let persona = Config.enabledPersonas.first(where: { $0.id == id }), persona.tour != nil else { return }
        applyPersonaRouting(persona)
        llmService.refreshActiveModel()
        refreshTourForToday()
    }
}
