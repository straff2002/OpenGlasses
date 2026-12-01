import Foundation

/// Plan NN §6: the built-in vaults a Solo phone shows for jobs, which its user adds and hides.
///
/// A new phone shows none, so the vault its user sets up is the one jobs start in. A phone that had
/// Field Assist on before this list existed keeps every one it had. This is only what is shown:
/// what a purchase unlocks doesn't change, hiding a vault keeps the edits made to it, and a company
/// phone doesn't use the list at all.
enum ReferenceVaults {
    static let key = "fieldAssistReferenceVaults"

    /// What to record: what is there already, else everything for a phone that was using Field
    /// Assist, else nothing.
    static func initial(previous: Set<String>?, fieldAssistOn: Bool, builtIn: Set<String>) -> Set<String> {
        previous ?? (fieldAssistOn ? builtIn : [])
    }

    /// Nil until this build's first launch records it.
    static func load(_ defaults: UserDefaults = .standard) -> Set<String>? {
        defaults.stringArray(forKey: key).map(Set.init)
    }

    static func save(_ ids: Set<String>, _ defaults: UserDefaults = .standard) {
        defaults.set(ids.sorted(), forKey: key)
    }
}
