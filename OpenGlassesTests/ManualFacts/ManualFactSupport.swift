import XCTest
@testable import OpenGlasses

/// What the manual fact tests share (Plan MV P0): the Lennox example vault's own files, and small
/// vaults with invented models.
enum ManualFactSupport {

    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // ManualFacts
        .deletingLastPathComponent()   // OpenGlassesTests
        .deletingLastPathComponent()   // repo root

    static let lennoxDirectory = repoRoot.appendingPathComponent("examples/vaults/lennox-slp99", isDirectory: true)

    // The Lennox builders below read and parse the whole example vault, about 0.9 s a book on CI,
    // and the manual fact suites call them per assertion. Their inputs are read-only files and
    // their results are value types with `let` storage, so each is built once per run and shared.

    /// The example vault's core files, in its manifest's order.
    static func lennoxFiles() throws -> [(filename: String, contents: String)] {
        try lennoxFilesResult.get()
    }

    private static let lennoxFilesResult = Result { try readLennoxFiles() }

    private static func readLennoxFiles() throws -> [(filename: String, contents: String)] {
        let manifest = try JSONDecoder().decode(
            VaultManifest.self, from: Data(contentsOf: lennoxDirectory.appendingPathComponent("manifest.json")))
        return try manifest.files.map { file in
            (file, try String(contentsOf: lennoxDirectory.appendingPathComponent(file), encoding: .utf8))
        }
    }

    static func lennoxWords() throws -> VaultFactWords {
        try lennoxWordsResult.get()
    }

    private static let lennoxWordsResult = Result {
        try VaultFactWords.decode(
            Data(contentsOf: lennoxDirectory.appendingPathComponent(VaultFactWords.fileName))).get()
    }

    static func lennox() throws -> ManualFactSet {
        try lennoxResult.get()
    }

    private static let lennoxResult = Result {
        ManualFactSet(vaultName: "Lennox SLP99 Furnace Service", files: try lennoxFiles(), template: .hvacR,
                      vaultWords: try lennoxWords())
    }

    static func words(_ json: String) throws -> VaultFactWords {
        try VaultFactWords.decode(Data(json.utf8)).get()
    }

    /// Two invented models that share no series.
    static let inventedModels = """
    # Models

    ## QX4100A (QX-4100A)

    - An invented unit.

    ## ZT5200B (ZT-5200B)

    - Another.
    """

    /// The facts of `values.md`, beside the invented models.
    static func invented(_ values: String, words: String? = nil) throws -> ManualFactSet {
        let files: [(filename: String, contents: String)] = [("models.md", inventedModels), ("values.md", values)]
        return ManualFactSet(vaultName: "Invented", files: files, template: .hvacR,
                             vaultWords: try words.map { try Self.words($0) })
    }

    static func identity(_ stated: String, in index: VaultModelIndex) -> EquipmentIdentity {
        EquipmentRecognition.identity(stated: stated, resolution: EquipmentRecognition.resolve(stated: stated, index: index),
                                      source: .spoken)
    }

    static func lennoxIndex() throws -> VaultModelIndex {
        try lennoxIndexResult.get()
    }

    private static let lennoxIndexResult = Result {
        VaultModelIndex(vaultName: "Lennox SLP99 Furnace Service", files: try lennoxFiles())
    }

    static func lennoxUnit(_ stated: String) throws -> EquipmentIdentity {
        identity(stated, in: try lennoxIndex())
    }
}

extension ManualFact {
    /// "firing rate=low fire fuel=LP", for comparing in one go.
    var conditionText: String { conditions.map { "\($0.name)=\($0.value)" }.joined(separator: " ") }
}

extension FactScope {
    /// The reading of the part that names models, else "all", "unstated" or "unread".
    var summary: String {
        if isUnread { return "unread" }
        for part in parts {
            switch part.reading {
            case .only(let names): return "only " + names.joined(separator: ", ")
            case .allExcept(let names): return "all except " + names.joined(separator: ", ")
            case .unstated, .all, .unread: continue
            }
        }
        return parts.contains { $0.reading == .all } ? "all" : "unstated"
    }
}

// MARK: - Books and turns (Plan MV P1)

extension ManualFactSupport {

    /// The example vault, as a job has it.
    static func lennoxBook() throws -> ManualFactBook {
        try lennoxBookResult.get()
    }

    private static let lennoxBookResult = Result {
        ManualFactBook(vaultName: "Lennox SLP99 Furnace Service", files: try lennoxFiles(), template: .hvacR,
                       vaultWords: try lennoxWords())
    }

    static func book(_ files: [(filename: String, contents: String)], words: String? = nil) throws -> ManualFactBook {
        ManualFactBook(vaultName: "Invented", files: files, template: .hvacR,
                       vaultWords: try words.map { try Self.words($0) })
    }

    /// Every Field Assist tool, as a manual question is told apart from a job action.
    static func routing(procedure: Bool = false) -> LocalTurnRouter.Context {
        LocalTurnRouter.Context(offered: Set(FieldAssistLocalToolSet.priority), procedureActive: procedure,
                                procedureAwaitsConfirmation: false, procedures: [], stepReplies: [])
    }

    /// A turn's source over `book`, with a conversation of its own kept in `state`.
    @MainActor
    static func source(_ book: ManualFactBook, equipment: EquipmentIdentity? = nil, state: TurnState,
                       passages: [VaultRetriever.Passage] = []) -> LocalManualTurnSource {
        LocalManualTurnSource(
            book: book, rules: ["Never fabricate.", "Cite the source."], equipment: equipment, routing: routing(),
            lookUp: { said, turn in
                let place = FactConversation.Place(job: state.job, book: state.book, unit: equipment?.modelToken)
                let outcome = state.conversation.resolve(said: said, turn: turn, place: place, equipment: equipment,
                                                         in: book.facts)
                switch outcome {
                case .fact(let fact, let answer):
                    return .init(outcome: outcome, reply: book.reply(for: fact, answer).at(state.place))
                case .question(let question): return .init(outcome: outcome, reply: .init(question.spoken))
                case .disputed(let facts): return .init(outcome: outcome, reply: book.disputed(facts).at(state.place))
                case .nothing(let reason):
                    return .init(outcome: outcome, reply: .init(
                        book.miss(reason, quantity: book.quantitiesWithValues(in: said).first)))
                }
            },
            refusal: { _ in state.refusal }, search: { _ in passages }, isStillOpen: { state.isOpen },
            noteSource: { source, _ in
                state.noted = source
                return nil
            },
            place: { _ in state.place }, safetyNotes: { state.asked == $0 ? state.notes : nil },
            gave: { state.given.append($0) })
    }

    /// What a test changes between turns.
    final class TurnState {
        var conversation = FactConversation()
        var job = "job"
        var book = "book"
        var refusal: String?
        var isOpen = true
        var noted: LocalManualReader.Source?
        var place: ManualSafetyNotes.Place?
        /// The turn that asks for the safety notes, and what they are.
        var asked: String?
        var notes: ManualReply?
        var given: [ManualReply] = []
    }

    /// A reader's reply.
    static func reading(_ answer: String, quote: String, passage: String = "p1", found: Bool = true) -> String {
        let object: [String: Any] = ["found": found, "answer": answer, "passage": passage, "quote": quote]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
