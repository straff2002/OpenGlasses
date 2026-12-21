import Foundation

/// Which shared tours were removed from this phone, so one that is sent again goes back with the
/// conversations it left in History (Plan OG P2). Two ids each: the tour's and the project's. No
/// name and nothing of what either held.
enum RemovedTours {
    private static let key = "removedSharedTours"
    private static let limit = 100

    static func remember(_ persona: Persona, in defaults: UserDefaults = .standard) {
        // A signed tour comes back from its issuer, and a tour never shared can't come back at all.
        guard let tour = persona.tour, !TourLock.isSigned(tour), let tourId = tour.share?.tourId else { return }
        let others = pairs(in: defaults).filter { $0[0] != tourId }
        defaults.set(Array((others + [[tourId, persona.id]]).suffix(limit)), forKey: key)
    }

    /// The id the project had, whose conversations still carry it.
    static func projectId(ofTour tourId: String, in defaults: UserDefaults = .standard) -> String? {
        pairs(in: defaults).first { $0[0] == tourId }?[1]
    }

    static func forget(tour tourId: String, in defaults: UserDefaults = .standard) {
        defaults.set(pairs(in: defaults).filter { $0[0] != tourId }, forKey: key)
    }

    private static func pairs(in defaults: UserDefaults) -> [[String]] {
        (defaults.array(forKey: key) as? [[String]] ?? []).filter { $0.count == 2 }
    }
}

/// An update being saved, kept until it is finished. If the app doesn't live to finish it, the next
/// launch either takes back the documents it had saved or forgets the ones it replaced.
struct UnfinishedTourUpdate: Equatable {
    let projectId: String
    /// The version of the tour it was bringing in.
    let version: String
    /// Every document the project held before.
    let before: [String]
    /// The ones to forget once the tour is switched.
    let outgoing: [String]

    private static let key = "tourFileUnfinishedUpdate"

    static func saved(in defaults: UserDefaults = .standard) -> UnfinishedTourUpdate? {
        guard let stored = defaults.dictionary(forKey: key) as? [String: [String]],
              let projectId = stored["project"]?.first, let version = stored["version"]?.first else { return nil }
        return UnfinishedTourUpdate(projectId: projectId, version: version,
                                    before: stored["before"] ?? [], outgoing: stored["outgoing"] ?? [])
    }

    static func save(_ update: UnfinishedTourUpdate?, in defaults: UserDefaults = .standard) {
        defaults.set(update.map {
            ["project": [$0.projectId], "version": [$0.version], "before": $0.before, "outgoing": $0.outgoing]
        }, forKey: key)
    }
}
