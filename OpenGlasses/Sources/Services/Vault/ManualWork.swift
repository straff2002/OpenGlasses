import Foundation

/// One copy of a manual as editions see it (Plan NY P4): wherever it lives, keyed by its document
/// identity rather than its title, so the same PDF added twice is two copies with one title.
struct ManualCopy: Equatable {
    /// The key `DocumentEditions` answers in: a stored document id in the app; the title where
    /// titles are unique (the Mac eval runner).
    let id: String
    let title: String
    let kind: String?
    /// The edition a vault's author typed in its manifest.
    let edition: String?
    /// The revision printed on the manual (`PrintedRevision.read`), nil when not read yet.
    let printed: PrintedRevision?
    /// The hash of the text that was indexed: equal hashes are the same manual.
    let contentHash: String?
    /// A company pinned this copy: it answers for its work whatever is newer.
    let pinned: Bool

    init(id: String, title: String, kind: String? = nil, edition: String? = nil, printed: PrintedRevision? = nil,
         contentHash: String? = nil, pinned: Bool = false) {
        self.id = id
        self.title = title
        self.kind = kind
        self.edition = edition
        self.printed = printed
        self.contentHash = contentHash
        self.pinned = pinned
    }

    /// The revision this copy is ordered by: the manifest's `edition` when set, else the printed
    /// revision, else the last year in the title (the rule before printed revisions were read).
    var revision: PrintedRevision? {
        if let typed = edition?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
            return PrintedRevision.parse(label: typed)
        }
        if let printed, printed.hasRevision { return printed }
        return PrintedRevision.titleYear(title)
    }

    /// What a technician would call this copy's revision: the manifest's own words when it has
    /// them, else the printed label, else the title's year.
    var revisionLabel: String? {
        if let typed = edition?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty,
           PrintedRevision.parse(label: typed) != nil { return typed }
        return revision?.label
    }

    /// The printed part number, normalised; nil when none was printed.
    var partNumber: String? { printed?.partNumber.map(PrintedRevision.normalisedPart) }
}

/// "The same work" (Plan NY P4 item 3): what two copies must share to be one manual in two
/// revisions, or the same manual twice. Pure.
enum ManualWorkKey {

    /// The title with what varies between copies of one work taken out: edition words and labels,
    /// years, revision letters and numbers, copy markers ("(copy)", "(1)", "office copy") and a
    /// file extension. The words that are left, lowercased and sorted, so word order doesn't count.
    static func normalisedTitle(_ title: String, label: String? = nil) -> String {
        var t = " " + title.lowercased() + " "
        if let label = label?.lowercased(), !label.isEmpty { t = t.replacingOccurrences(of: label, with: " ") }
        let removals = [
            #"\.(pdf|docx?|md|markdown|txt|epub)(?=\s|$)"#,
            #"\((?:copy|\d{1,2})\)"#,
            #"(?<![\p{L}])(?:office\s+copy|copy\s+of|copy|duplicate|dup)(?![\p{L}])"#,
            #"(?<![\p{N}])(19|20)\d{2}(?![\p{N}])"#,
            #"(?<![\p{L}\p{N}])(\d+(st|nd|rd|th)\s+)?(edition|ed\.|revision|rev\.?|version|ver\.?|issue)(\s*(no\.?)?\s*[:#]?\s*([a-z]{1,2}|\d{1,3}))?(?![\p{L}\p{N}])"#,
        ]
        for pattern in removals {
            t = t.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        let words = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return Array(Set(words)).sorted().joined(separator: " ")
    }

    /// Words that say what kind of document a manual is, not which product it covers.
    static let genericWords: Set<String> = [
        "manual", "manuals", "service", "installation", "install", "installer", "instructions", "instruction",
        "guide", "owner", "owners", "user", "users", "operation", "operating", "operations", "operator", "parts",
        "part", "list", "wiring", "diagram", "diagrams", "technical", "tech", "data", "sheet", "maintenance",
        "product", "specifications", "specification", "specs", "quick", "start", "reference", "the", "and", "of",
        "for", "a", "an", "my", "handbook", "book", "document", "catalog", "catalogue", "brochure",
        "troubleshooting", "repair", "literature", "information", "info", "new", "old", "latest", "current",
        "previous", "manuel", "manual's", "bulletin", "notes", "note", "use", "care",
    ]

    /// A title that, its edition and copy words taken out, names no product: "Service Manual",
    /// "Installation Instructions". Two such titles are not one work by title alone; their part
    /// numbers or content have to say so.
    static func isGeneric(_ normalised: String) -> Bool {
        normalised.split(separator: " ").allSatisfy { genericWords.contains(String($0)) }
    }

    /// Whether two copies are one work. Their printed part numbers decide when both printed one
    /// (the same number, the same number apart from a revision suffix, or one superseding the
    /// other); otherwise the same kind and the same normalised title, unless that title is generic.
    static func sameWork(_ a: ManualCopy, _ b: ManualCopy) -> Bool {
        if let pa = a.printed, let pb = b.printed, pa.supersedes(pb) || pb.supersedes(pa) { return true }
        if let pa = a.partNumber, let pb = b.partNumber { return PrintedRevision.samePart(pa, pb) }
        guard (a.kind ?? "").lowercased() == (b.kind ?? "").lowercased() else { return false }
        let ta = normalisedTitle(a.title, label: a.edition), tb = normalisedTitle(b.title, label: b.edition)
        return !ta.isEmpty && ta == tb && !isGeneric(ta)
    }
}

extension DocumentEditions {

    /// Editions and duplicates among copies keyed by document identity (Plan NY P4, owner decision
    /// 2026-12-07: the newest by revision answers; a company can pin one).
    ///
    /// 1. The same content (equal hash) is one manual: one copy answers, the pinned one if any,
    ///    else the first listed.
    /// 2. The rest are grouped into works (`ManualWorkKey.sameWork`). In a work, copies at the same
    ///    revision (`PrintedRevision.compare` says the same) are duplicates: one answers, as above.
    /// 3. A work left with more than one revision is a work in editions when every copy has a
    ///    revision and they can all be ordered (a supersedes line wins over the printed revision).
    ///    The newest is the default, unless a copy is pinned: then the pinned copy is. A work that
    ///    cannot be ordered is left alone, every copy answering, as today.
    init(copies: [ManualCopy]) {
        var duplicates: [String: String] = [:]
        var labels: [String: String] = [:]
        for copy in copies { if let label = copy.revisionLabel { labels[copy.id] = label } }

        func keeper(_ group: [ManualCopy]) -> ManualCopy { group.first { $0.pinned } ?? group[0] }

        // 1. The same content.
        var live: [ManualCopy] = []
        var byHash: [String: [ManualCopy]] = [:]
        var hashOrder: [String] = []
        for copy in copies {
            guard let hash = copy.contentHash, !hash.isEmpty else { live.append(copy); continue }
            if byHash[hash] == nil { hashOrder.append(hash) }
            byHash[hash, default: []].append(copy)
        }
        for hash in hashOrder {
            let group = byHash[hash] ?? []
            let kept = keeper(group)
            for copy in group where copy.id != kept.id { duplicates[copy.id] = kept.id }
            live.append(kept)
        }
        live.sort { a, b in
            (copies.firstIndex { $0.id == a.id } ?? 0) < (copies.firstIndex { $0.id == b.id } ?? 0)
        }

        // 2. Works, by union over pairs.
        var parent = Array(live.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
        for i in live.indices {
            for j in live.indices where j > i && ManualWorkKey.sameWork(live[i], live[j]) {
                let ri = root(i), rj = root(j)
                if ri != rj { parent[max(ri, rj)] = min(ri, rj) }
            }
        }
        var groups: [Int: [ManualCopy]] = [:]
        var groupOrder: [Int] = []
        for i in live.indices {
            let r = root(i)
            if groups[r] == nil { groupOrder.append(r) }
            groups[r, default: []].append(live[i])
        }

        var works: [[Edition]] = []
        for r in groupOrder {
            let group = groups[r] ?? []
            guard group.count > 1 else { continue }
            let revisions = group.map(\.revision)
            guard revisions.allSatisfy({ $0 != nil }) else { continue }
            func newer(_ a: ManualCopy, _ b: ManualCopy) -> ComparisonResult? {
                if let pa = a.printed, let pb = b.printed {
                    if pa.supersedes(pb) { return .orderedDescending }
                    if pb.supersedes(pa) { return .orderedAscending }
                }
                guard let ra = a.revision, let rb = b.revision else { return nil }
                if let ordered = PrintedRevision.compare(ra, rb) { return ordered }
                // The two revisions say different kinds of thing ("Edition 26" and "January
                // 2021"). The years in the titles ordered these copies before printed revisions
                // were read, and still do: reading more must never recognise less.
                guard let ya = PrintedRevision.titleYear(a.title), let yb = PrintedRevision.titleYear(b.title) else { return nil }
                return PrintedRevision.compare(ya, yb)
            }
            // Same revision: duplicates of one copy.
            var distinct: [[ManualCopy]] = []
            for copy in group {
                if let index = distinct.firstIndex(where: { newer($0[0], copy) == .orderedSame }) {
                    distinct[index].append(copy)
                } else {
                    distinct.append([copy])
                }
            }
            var representatives: [ManualCopy] = []
            for same in distinct {
                let kept = keeper(same)
                for copy in same where copy.id != kept.id { duplicates[copy.id] = kept.id }
                representatives.append(kept)
            }
            guard representatives.count > 1 else { continue }
            // 3. Ordered, newest first, or not at all.
            var orderable = true
            for i in representatives.indices {
                for j in representatives.indices where j > i && newer(representatives[i], representatives[j]) == nil {
                    orderable = false
                }
            }
            guard orderable else { continue }
            let newestFirst = representatives.sorted { newer($0, $1) == .orderedDescending }
            var editions = newestFirst.enumerated().map { index, copy in
                Edition(title: copy.title, label: copy.revisionLabel ?? copy.title,
                        order: newestFirst.count - index, id: copy.id,
                        spoken: copy.revision?.spokenForms ?? [])
            }
            if let pinned = newestFirst.firstIndex(where: \.pinned), pinned > 0 {
                editions.insert(editions.remove(at: pinned), at: 0)
            }
            works.append(editions)
        }
        self.init(works: works)
        self.duplicates = duplicates
        self.labels = labels
        self.keyedByDocumentId = true
    }
}
