import Foundation

/// One line a wearer might keep, read out of what another assistant knew about them (Plan NZ).
///
/// A candidate is data, never an instruction: nothing in this folder shows one to a model, speaks
/// it or acts on it. It becomes a fact only through `ImportApplier`, after the wearer ticked it on
/// the review and `MemoryWriteGate` kept it.
struct ImportCandidate: Equatable, Hashable, Sendable {

    /// Where the line was read from.
    enum Source: String, CaseIterable, Sendable {
        /// Text the wearer pasted (an old assistant's "everything you remember about me").
        case pasted
        /// A ChatGPT export's custom instructions (`user_editable_context`).
        case chatGPTCustomInstructions
        /// A Claude export's memory file (`conversations_memory`, `memory_files`).
        case claudeMemory
    }

    /// The line as kept: list markers, a leading date and surrounding space removed, at most
    /// `maximumCharacters` long.
    let text: String
    /// The heading the line sat under, as written ("Work"), when it had one.
    let category: String?
    /// The day the old assistant said it saved the line, as `yyyy-MM-dd`, when the line said.
    /// `[unknown]` reads as nil.
    let savedOn: String?
    /// The line's number, from 1, in the piece of text it was read from.
    let lineNumber: Int
    let source: Source
    /// Whether the line was longer than `maximumCharacters` and cut.
    let wasCut: Bool
    /// Which piece of text, from 0, the line was read from (`PastedMemoryParser.parse(_:)`): one
    /// paste, or one field of an export. `ImportReview` reads a block of custom instructions as a
    /// whole by it.
    let pieceIndex: Int

    init(text: String, category: String?, savedOn: String?, lineNumber: Int, source: Source,
         wasCut: Bool, pieceIndex: Int = 0) {
        self.text = text
        self.category = category
        self.savedOn = savedOn
        self.lineNumber = lineNumber
        self.source = source
        self.wasCut = wasCut
        self.pieceIndex = pieceIndex
    }

    /// Plan NZ decision 5: each candidate is cut to this many characters.
    static let maximumCharacters = 300
    /// Plan NZ decision 5: at most this many candidates from one import.
    static let maximumPerImport = 200
}
