import Foundation

/// The models that turns are borrowing, kept apart from the model the wearer chose.
///
/// A turn often answers on a model other than the chosen one: a fallback candidate, the on-phone
/// model while there is no signal, a scheduled task's model, a vault's model for the length of a
/// job. Each of those used to write its model to the saved setting and write the old value back
/// afterwards. The borrowed model could then stay for good: the app was killed mid-turn, or two
/// turns overlapped and the second one's "old value" was the first one's borrowed model.
///
/// Here a borrower takes a token and hands it back. The newest borrow still out is the model in
/// use; with none out, the chosen model is. Tokens can come back in any order. None of this is
/// stored, so a relaunch starts on the chosen model.
///
/// A pick ends every borrow (`picked()`): the wearer's choice is in use from then on, and a turn
/// that hands its token back afterwards changes nothing.
///
/// Pure. `Store` is the one the app shares, behind a lock.
struct BorrowedModels {

    /// One borrow. Handing it back twice, or after a pick, does nothing.
    struct Token: Hashable, Sendable {
        fileprivate let serial: UInt64
    }

    private struct Borrow {
        let serial: UInt64
        let modelId: String
    }

    /// Oldest first.
    private var out: [Borrow] = []
    private var nextSerial: UInt64 = 0

    /// The borrowed model in use: the newest borrow not yet handed back. Nil with none out.
    var modelId: String? { out.last?.modelId }

    var isEmpty: Bool { out.isEmpty }

    /// `modelId` is in use until the token comes back, or a newer borrow is made.
    mutating func borrow(_ modelId: String) -> Token {
        nextSerial += 1
        out.append(Borrow(serial: nextSerial, modelId: modelId))
        return Token(serial: nextSerial)
    }

    /// Ends one borrow, wherever it is in the order. False when it had already ended.
    @discardableResult
    mutating func handBack(_ token: Token) -> Bool {
        guard let index = out.firstIndex(where: { $0.serial == token.serial }) else { return false }
        out.remove(at: index)
        return true
    }

    /// The wearer picked a model: every borrow ends, so the pick is in use now and stays.
    mutating func picked() {
        out.removeAll()
    }

    /// The model in use: the borrowed one while this phone still has it, else the chosen one.
    /// A borrowed model that was deleted mid-turn must not make the first saved model the answer.
    static func modelInUse(borrowed: String?, chosen: String, isSaved: (String) -> Bool) -> String {
        if let borrowed, isSaved(borrowed) { return borrowed }
        return chosen
    }

    func modelInUse(chosen: String, isSaved: (String) -> Bool = { _ in true }) -> String {
        Self.modelInUse(borrowed: modelId, chosen: chosen, isSaved: isSaved)
    }

    /// The app's borrows. `Config` owns the only one.
    final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var borrows = BorrowedModels()

        var modelId: String? {
            lock.lock()
            defer { lock.unlock() }
            return borrows.modelId
        }

        func borrow(_ modelId: String) -> Token {
            lock.lock()
            defer { lock.unlock() }
            return borrows.borrow(modelId)
        }

        @discardableResult
        func handBack(_ token: Token) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return borrows.handBack(token)
        }

        func picked() {
            lock.lock()
            defer { lock.unlock() }
            borrows.picked()
        }
    }
}
