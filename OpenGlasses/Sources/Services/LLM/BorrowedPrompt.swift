import Foundation

/// One borrow of a prompt (`Config.borrowPrompt`), handed back with `Config.returnPrompt`.
///
/// Prompts are borrowed by the rules models are (`BorrowedModels`): the newest borrow still out is
/// the prompt in use, with none out the wearer's choice is, and nothing is stored. Its own type,
/// so a prompt can never be handed back as a model: the two are counted apart, and a model's token
/// would end whichever prompt borrow happened to share its number.
struct BorrowedPrompt: Hashable, Sendable {
    let token: BorrowedModels.Token
}
