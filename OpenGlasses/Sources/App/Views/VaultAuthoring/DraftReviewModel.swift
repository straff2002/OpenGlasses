import SwiftUI
import UIKit

/// Plan LW P1 — the draft review screen's state for one manual: the phone's proposals and the
/// pasted rows, by layer, each checked against the manual (`DraftReview`), and what *Keep* wrote.
@MainActor
final class DraftReviewModel: ObservableObject {
    @Published private(set) var manual: LiveDraftPageText.Manual?
    @Published private(set) var proposals: [DraftLayer: [DraftReviewItem]] = [:]
    @Published private(set) var pasted: [DraftLayer: [DraftReviewItem]] = [:]
    @Published private(set) var unparsed: [DraftLayer: [ParsedDraft.Unparsed]] = [:]
    @Published var pasteText: [DraftLayer: String] = [:]
    @Published var message: String?
    @Published private(set) var promptCopied: DraftLayer?
    private(set) var template: TradeTemplate = .general
    private(set) var faultCodeResult: FaultCodeProposals.Result?
    /// One card per table of values with rows the app can't read (Plan MV P2), with its items' ids.
    @Published private(set) var annotationCards: [AnnotationCard] = []

    struct AnnotationCard {
        let card: FactAnnotationProposals.Card
        let ids: [UUID]
    }
    /// A re-lay for kept annotations is under way.
    @Published private(set) var isKeepingAnnotations = false
    /// The vault's words and models, which fact annotations are read with (Plan MV P2). Nil with
    /// the values switch off: then the screen has no annotation layer.
    private var factWords: DraftReview.FactWords?
    private var vaultId = ""

    /// The layers the screen offers: the annotations of tables of values only with the values switch on.
    var layers: [DraftLayer] { factWords == nil ? DraftLayer.allCases.filter { $0 != .factAnnotations } : DraftLayer.allCases }

    func load(vaultId: String, file: String, documentStore: DocumentStore?, fixture: LiveDraftPageText.Manual? = nil) {
        self.vaultId = vaultId
        if let manifest = VaultImporter.installedManifest(id: vaultId) { template = VaultAuthoring.template(for: manifest) }
        factWords = Config.manualFactsEnabled ? Self.factWords(vaultId: vaultId, template: template) : nil
        guard let found = fixture ?? documentStore.flatMap({ LiveDraftPageText.manual(vaultId: vaultId, file: file, documentStore: $0) }) else {
            manual = nil
            return
        }
        manual = found
        let made = DraftReview.proposals(text: found.pageText, tables: found.tables, template: template,
                                         manualTitle: found.title, facts: factWords)
        faultCodeResult = made.faultCodes
        for layer in DraftLayer.allCases {
            proposals[layer] = DraftReview.items(made.rows(layer).map { ($0.row, $0.copiedFromManual) },
                                                 origin: .proposal, in: found.pageText, words: annotationWords)
        }
        // The annotation items are the cards' rows in order, so each card takes the next of them.
        let items = proposals[.factAnnotations] ?? []
        var start = 0
        var cards: [AnnotationCard] = []
        for card in made.annotationCards {
            let end = min(items.count, start + card.rows.count)
            cards.append(AnnotationCard(card: card, ids: items[start..<end].map(\.id)))
            start = end
        }
        annotationCards = cards
    }

    /// The vault's words and models as a job reads its tables with them: its own files, its fact
    /// words and its company layer's. Nil when the vault isn't on the phone.
    static func factWords(vaultId: String, template: TradeTemplate) -> DraftReview.FactWords? {
        guard let store = VaultRegistry.shared.store(forId: vaultId) else { return nil }
        let data = store.factWordsData()
        func words(_ data: Data?) -> VaultFactWords? { data.flatMap { try? VaultFactWords.decode($0).get() } }
        let set = ManualFactSet(vaultName: store.manifest.name, files: store.readAll(), template: template,
                                vaultWords: words(data.vault), companyWords: words(data.company))
        return DraftReview.FactWords(vocabulary: set.vocabulary, models: set.models)
    }

    /// Whether an annotation's models and conditions are the vault's own words and models.
    private var annotationWords: DraftReview.AnnotationWords? {
        guard let factWords else { return nil }
        let headings = FactHeadingReader(vocabulary: factWords.vocabulary, models: factWords.models)
        return { row in
            let annotation = VaultFactWords.Annotation(table: row.table, row: row.row, models: row.models,
                                                       conditions: row.conditions)
            return FactAnnotations.reading(annotation, headings: headings) != nil
        }
    }

    func items(_ layer: DraftLayer, _ origin: DraftReviewItem.Origin) -> [DraftReviewItem] {
        (origin == .proposal ? proposals[layer] : pasted[layer]) ?? []
    }

    // MARK: - Paste and check

    func prompt(_ layer: DraftLayer) -> String {
        PromptKit.prompt(for: layer, template: template, manualTitle: manual?.title)
    }

    func copyPrompt(_ layer: DraftLayer) {
        UIPasteboard.general.string = prompt(layer)
        promptCopied = layer
    }

    func checkPaste(_ layer: DraftLayer) {
        guard let manual else { return }
        let read = DraftReview.pasted(pasteText[layer] ?? "", layer: layer, in: manual.pageText, words: annotationWords)
        pasted[layer] = read.items
        unparsed[layer] = read.unparsed
    }

    // MARK: - Keep, edit, skip

    private func update(_ id: UUID, _ layer: DraftLayer, _ transform: (inout DraftReviewItem) -> Void) {
        if var list = proposals[layer], let index = list.firstIndex(where: { $0.id == id }) {
            transform(&list[index]); proposals[layer] = list
        } else if var list = pasted[layer], let index = list.firstIndex(where: { $0.id == id }) {
            transform(&list[index]); pasted[layer] = list
        }
    }

    private func item(_ id: UUID, _ layer: DraftLayer) -> DraftReviewItem? {
        (proposals[layer] ?? []).first { $0.id == id } ?? (pasted[layer] ?? []).first { $0.id == id }
    }

    func keep(_ id: UUID, layer: DraftLayer) {
        if layer == .factAnnotations { return keepAnnotations([id]) }
        guard let manual, let item = item(id, layer), item.state == .open, let page = item.keepPage else { return }
        do {
            let kept = try VaultAuthoring.keep(item.row, key: manual.key, page: page, labels: manual.pageText.labels,
                                               inManualsWords: item.inManualsWords, vaultId: vaultId)
            update(id, layer) { $0.state = .kept; $0.kept = kept }
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    /// Keeps every open, checked row of one card, and no other.
    func keepAllChecked(_ layer: DraftLayer, _ origin: DraftReviewItem.Origin) {
        let ids = DraftReview.keepAllChecked(items(layer, origin))
        if layer == .factAnnotations { return keepAnnotations(ids) }
        for id in ids { keep(id, layer: layer) }
    }

    /// The proposals of one table's card (Plan MV P2).
    func items(of card: AnnotationCard) -> [DraftReviewItem] {
        card.ids.compactMap { item($0, .factAnnotations) }
    }

    /// Keeps every open, checked row of one table's card, and no other.
    func keepAllChecked(_ card: AnnotationCard) {
        keepAnnotations(DraftReview.keepAllChecked(items(of: card)))
    }

    /// Writes the open, checked annotations of `ids` into the vault's `facts.json`, in one re-lay,
    /// each at the page it was checked on.
    private func keepAnnotations(_ ids: [UUID]) {
        guard let manual, !isKeepingAnnotations else { return }
        let open = ids.compactMap { item($0, .factAnnotations) }.filter { $0.state == .open && $0.keepPage != nil }
        let rows: [FactAnnotationRow] = open.compactMap { item in
            guard let page = item.keepPage,
                  case .factAnnotation(let row) = DraftReview.row(item.row, onPage: page, labels: manual.pageText.labels)
            else { return nil }
            return row
        }
        guard !rows.isEmpty, rows.count == open.count else { return }
        isKeepingAnnotations = true
        let target = self.vaultId
        Task {
            do {
                let kept = try await VaultAuthoring.keepAnnotations(rows, document: manual.title, vaultId: target)
                for (item, row) in zip(open, kept) {
                    update(item.id, .factAnnotations) { $0.state = .kept; $0.kept = row }
                }
                message = nil
            } catch {
                message = error.localizedDescription
            }
            isKeepingAnnotations = false
        }
    }

    func skip(_ id: UUID, layer: DraftLayer) {
        update(id, layer) { $0.state = .skipped }
    }

    func reopen(_ id: UUID, layer: DraftLayer) {
        update(id, layer) { if $0.state == .skipped { $0.state = .open } }
    }

    func takeFoundPage(_ id: UUID, layer: DraftLayer) {
        guard let manual else { return }
        update(id, layer) { $0 = DraftReview.takingFoundPage($0, in: manual.pageText, words: annotationWords) }
    }

    func edit(_ id: UUID, layer: DraftLayer, to row: DraftRow) {
        guard let manual else { return }
        update(id, layer) { $0 = DraftReview.editing($0, to: row, in: manual.pageText, words: annotationWords) }
    }

    // MARK: - What each card says

    /// The card's question: *"Found 3 fault-code tables on pages 41–44. Add 38 codes?"*.
    func summary(_ layer: DraftLayer) -> String? {
        let rows = proposals[layer] ?? []
        guard !rows.isEmpty else { return nil }
        switch layer {
        case .faultCodes:
            let result = faultCodeResult
            let tables = result?.tableCount ?? 0
            let pages = DraftReview.pageList(result?.pages ?? [])
            return tables == 1
                ? String(localized: "Found 1 fault-code table on page \(pages). Add \(rows.count) codes?")
                : String(localized: "Found \(tables) fault-code tables on pages \(pages). Add \(rows.count) codes?")
        case .modelMap:
            return rows.count == 1
                ? String(localized: "This manual names 1 model. Add it to the map?")
                : String(localized: "This manual names \(rows.count) models. Add them to the map?")
        case .symptoms:
            let numbers = Set(rows.compactMap { $0.row.symptomPage })
            let pages = DraftReview.pageList(Array(numbers))
            return numbers.count == 1
                ? String(localized: "Found troubleshooting on page \(pages). Draft \(rows.count) symptoms?")
                : String(localized: "Found troubleshooting on pages \(pages). Draft \(rows.count) symptoms?")
        case .factAnnotations:
            return nil
        }
    }

    /// A table's card question: *"Table 39: 3 rows I couldn't read. Check their models and conditions?"*.
    func summary(_ card: FactAnnotationProposals.Card) -> String {
        card.rows.count == 1
            ? String(localized: "\(card.table): 1 row I couldn't read. Check its models and conditions?")
            : String(localized: "\(card.table): \(card.rows.count) rows I couldn't read. Check their models and conditions?")
    }
}

private extension DraftRow {
    var symptomPage: Int? {
        if case .symptom(let row) = self { return row.page.physical ?? Int(row.page.cited) }
        return nil
    }
}
