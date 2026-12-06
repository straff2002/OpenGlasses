import Foundation

/// The edits the tour setup screens make (Plan NV P1), kept pure so each one is tested without a
/// screen. Every edit leaves the tour valid: a current stop that exists, or none when there are no
/// stops.
extension TourPlan {

    /// The title a new stop gets before the person names it, "Stop 3".
    static func defaultStopTitle(position: Int) -> String {
        String(localized: "Stop \(position)", comment: "Tour setup: the name a new stop gets until it is renamed. The number is its position.")
    }

    /// Adds a stop at the end and returns its id. The first stop added becomes the current one.
    @discardableResult
    mutating func addStop(title: String? = nil, date: Date? = nil) -> String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stop = TourStop(title: trimmed.isEmpty ? Self.defaultStopTitle(position: stops.count + 1) : trimmed,
                            date: date)
        stops.append(stop)
        if currentStopId == nil || !stops.contains(where: { $0.id == currentStopId }) {
            currentStopId = stops.first?.id
        }
        return stop.id
    }

    /// Removes a stop. When it was the current one, the stop that takes its place becomes current
    /// (the next, else the previous); with none left there is no current stop.
    mutating func removeStop(id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        let wasCurrent = currentStop?.id == id
        stops.remove(at: index)
        if wasCurrent {
            currentStopId = stops.indices.contains(index) ? stops[index].id : stops.last?.id
        }
    }

    /// Renames a stop. A blank name is refused and the old one kept.
    mutating func renameStop(id: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].title = trimmed
    }

    mutating func setDate(_ date: Date?, forStop id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].date = date
    }

    /// Makes a stop the current one. An id no stop has changes nothing.
    mutating func setCurrent(id: String) {
        guard stops.contains(where: { $0.id == id }) else { return }
        currentStopId = id
    }

    /// Puts a document in a stop. Attaching it twice leaves it once.
    mutating func attach(documentId: String, toStop id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }),
              !stops[index].documentIds.contains(documentId) else { return }
        stops[index].documentIds.append(documentId)
    }

    /// Takes a document out of one stop. It stays in the project and in any other stop.
    mutating func detach(documentId: String, fromStop id: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[index].documentIds.removeAll { $0 == documentId }
    }

    /// Takes a document out of every stop, as when it is deleted from the project.
    mutating func detachEverywhere(documentId: String) {
        for index in stops.indices { stops[index].documentIds.removeAll { $0 == documentId } }
    }

    /// The tour with its current stop moved by `delta` places, held at the first and last stop
    /// (it never wraps: "next" on the last stop is still the last stop).
    func stepped(by delta: Int) -> TourPlan {
        guard let current = currentStop, let index = stops.firstIndex(where: { $0.id == current.id }) else { return self }
        let target = min(max(index + delta, 0), stops.count - 1)
        var copy = self
        copy.currentStopId = stops[target].id
        return copy
    }

    var canStepBack: Bool { (currentPosition ?? 1) > 1 }
    var canStepForward: Bool { (currentPosition ?? stops.count) < stops.count }
}

extension Persona {
    /// A new tour project: a persona that answers as the built-in Travel Guide, with one empty stop
    /// to start from (Plan NV P1). Its wake phrase is "hey" and its name, which the person can
    /// change in the persona editor. `modelId` is the model in use now, as an installed mode gets.
    static func makeTour(named name: String, modelId: String, id: String = UUID().uuidString) -> Persona {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? String(localized: "My tour", comment: "Tour setup: the name a new tour gets when none is typed.") : trimmed
        var persona = Persona(id: id, name: title, wakePhrase: "hey " + title.lowercased(),
                              alternativeWakePhrases: [], modelId: modelId,
                              presetId: "preset-travel-guide", enabled: true)
        persona.icon = "map"
        var plan = TourPlan()
        plan.addStop()
        persona.tour = plan
        return persona
    }
}
