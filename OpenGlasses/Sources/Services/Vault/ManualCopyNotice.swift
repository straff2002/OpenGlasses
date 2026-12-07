import Foundation

/// When to tell the wearer, once, on the phone, that a manual they added is older than another
/// copy they can use, or the same manual as one (Plan NY P4 item 7).
///
/// Pure over copies: the wearer's own manuals (My Manuals) and the copies in the vaults this phone
/// can use, each with where it is. Never spoken and never shown during a job: My Manuals lists it
/// beside the book, and it stays until the wearer dismisses it, once per pair
/// (`ManualCopyNoticeRecord`).
struct ManualCopyNotice: Equatable, Identifiable {
    enum Kind: String, Equatable {
        /// Another copy of the same work has a newer revision.
        case older
        /// Another copy is the same manual: the same text, or the same revision of the same work.
        case duplicate
    }

    /// The wearer's manual the notice is about (`PersonalManualLibrary.Manual.id`).
    let manualId: String
    let kind: Kind
    /// The other copy's document id.
    let otherId: String
    let otherTitle: String
    /// The other copy's revision, when known.
    let otherRevision: String?
    /// Where the other copy is: "My Manuals", or a vault's name.
    let otherPlace: String

    var id: String { pairKey }

    /// The pair, as it is remembered once said.
    var pairKey: String { "\(kind.rawValue)|\(manualId)|\(otherId)" }

    /// What the row says.
    var text: String {
        let other = otherRevision.map { String(localized: "\(otherTitle) (\($0))") } ?? otherTitle
        switch kind {
        case .older:
            return String(localized: "A newer copy of this manual is in \(otherPlace): \(other).")
        case .duplicate:
            return String(localized: "This is the same manual as \(other) in \(otherPlace).")
        }
    }

    struct Own: Equatable {
        let manualId: String
        let copy: ManualCopy
    }

    struct Other: Equatable {
        let copy: ManualCopy
        let place: String
    }

    /// One notice per wearer's manual at most: the one to say, unless its pair was said already.
    /// Copies elsewhere are listed first, so of two copies of the same text the wearer's is the one
    /// called the duplicate; among their own manuals, the one added first is kept.
    static func notices(own: [Own], others: [Other], said: Set<String>) -> [ManualCopyNotice] {
        let ownIds = Set(own.map(\.copy.id))
        let all = others.map(\.copy).filter { !ownIds.contains($0.id) } + own.map(\.copy)
        let editions = DocumentEditions(copies: all)
        var place: [String: String] = [:]
        for other in others { place[other.copy.id] = other.place }
        for mine in own { place[mine.copy.id] = myManuals }
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var out: [ManualCopyNotice] = []
        for mine in own {
            let id = mine.copy.id
            var notice: ManualCopyNotice?
            if let kept = editions.duplicates[id], let other = byId[kept] {
                notice = ManualCopyNotice(manualId: mine.manualId, kind: .duplicate, otherId: kept, otherTitle: other.title,
                                          otherRevision: editions.labels[kept], otherPlace: place[kept] ?? myManuals)
            } else if let work = editions.work(of: id), let edition = work.first(where: { $0.id == id }),
                      let newest = work.filter({ $0.order > edition.order }).max(by: { $0.order < $1.order }) {
                notice = ManualCopyNotice(manualId: mine.manualId, kind: .older, otherId: newest.id, otherTitle: newest.title,
                                          otherRevision: newest.label, otherPlace: place[newest.id] ?? myManuals)
            }
            if let notice, !said.contains(notice.pairKey) { out.append(notice) }
        }
        return out
    }

    static var myManuals: String { String(localized: "My Manuals") }
}

/// The pairs already said, kept as a list of keys in the app's preferences. A key names two
/// copies by their identities, never a title or a word of a manual.
enum ManualCopyNoticeRecord {
    static let key = "manualCopyNoticesSaid"
    /// Enough for any library; the oldest go first.
    static let limit = 500

    static func said(in defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    static func markSaid(_ notice: ManualCopyNotice, in defaults: UserDefaults = .standard) {
        var list = defaults.stringArray(forKey: key) ?? []
        guard !list.contains(notice.pairKey) else { return }
        list.append(notice.pairKey)
        if list.count > limit { list.removeFirst(list.count - limit) }
        defaults.set(list, forKey: key)
    }
}
