import Foundation

/// Plan NN §4 — a company default that names a vault not yet on this phone, kept on the enrolment
/// record until the vault arrives. Then it is written once, through the starting-value path, so
/// `priors`, `wrote` and `lastWritten` are what they would be had the vault been there.
struct HeldDefaultVault: Codable, Equatable, Sendable {
    var vaultId: String
    /// What was stored when the hold began; nil when nothing was.
    var storedWhenHeld: ProfileValue?
    /// The company's first default here, which replaces a choice made before it. A later one
    /// follows `StartingValueFollow`. Kept if the company names another vault before this one
    /// arrives, because its first default still hasn't been written.
    var replacesEarlierChoice: Bool
    /// The person chose a vault while this was held. Recorded rather than read off the stored
    /// value, since they may have chosen the vault that was stored already.
    var personChose: Bool

    enum Landing: Equatable, Sendable {
        /// Write the company's default over what was there before it.
        case replace
        /// Let `StartingValueFollow` decide.
        case follow
        /// The person's choice stays.
        case keep
    }

    /// What happens when the vault arrives.
    func landing(stored: ProfileValue?) -> Landing {
        if stored == .string(vaultId) { return .follow }
        if personChose || (replacesEarlierChoice && stored != storedWhenHeld) { return .keep }
        return replacesEarlierChoice ? .replace : .follow
    }

    /// Whether no other vault may stand in for this one while it is awaited: whether its arrival
    /// would make it the default as things stand now.
    func takesPriority(stored: ProfileValue?, lastWritten: ProfileValue?, wroteBefore: Bool) -> Bool {
        switch landing(stored: stored) {
        case .replace: return true
        case .keep: return false
        case .follow:
            // Already the stored choice: it left the phone and is on its way back.
            if stored == .string(vaultId) { return true }
            if case .write = StartingValueFollow.decide(profileValue: .string(vaultId), lastWritten: lastWritten,
                                                        wroteBefore: wroteBefore, stored: stored) { return true }
            return false
        }
    }
}

/// Whether the company's vault list names a vault, for a default waiting for it.
enum CompanyVaultListing: Equatable, Sendable {
    /// No verified list as new as the profile asks for, so it can't be ruled out yet.
    case unknown(problem: String?)
    /// Listed. `status` is its row's line: why it isn't here, or that it is installing.
    case listed(name: String, status: String?)
    case notListed
}
