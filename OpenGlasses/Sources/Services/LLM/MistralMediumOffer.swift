import Foundation

/// Mistral is retiring Medium, and saved Medium models stay on it unless the wearer says otherwise
/// (owner, 2027-01-01). This says so once and offers Mistral 5 Flash: **Switch to Flash** moves the
/// saved models, **Not now** leaves them, and neither is asked again.
///
/// Every dependency is a parameter, so the rules are testable without the Keychain.
@MainActor
final class MistralMediumOffer: ObservableObject {
    struct Seams {
        var defaults: UserDefaults = .standard
        var loadModels: () -> [ModelConfig] = { Config.savedModels }
        /// False when the list could not be stored.
        var saveModels: ([ModelConfig]) -> Bool = { Config.setSavedModels($0) }
        /// The company's own model follows its profile, which would put Medium back.
        var companyModelID: () -> String? = { OrgProfileManager.loadStoredRecord()?.modelConfigId }
        var today: () -> Date = { Date() }
    }

    static let answeredKey = "mistralMediumOfferAnswered"

    /// The day Medium stops, while the offer is up.
    @Published private(set) var ending: ModelShutdown?

    private let seams: Seams

    init(seams: Seams = Seams()) { self.seams = seams }

    /// Show the offer, or take it down: answered, or no saved Medium any more.
    func refresh() {
        let day = seams.defaults.bool(forKey: Self.answeredKey)
            ? nil
            : MistralMediumRetirement.lastDay(of: seams.loadModels(), except: seams.companyModelID())
        if day != ending { ending = day }
    }

    func notNow() { finish() }

    /// Moves the saved Medium models. False, with the offer still up, when the list can't be stored.
    @discardableResult
    func switchToFlash() -> Bool {
        var models = seams.loadModels()
        if MistralMediumRetirement.move(&models, except: seams.companyModelID()) {
            guard seams.saveModels(models) else { return false }
        }
        finish()
        return true
    }

    private func finish() {
        seams.defaults.set(true, forKey: Self.answeredKey)
        ending = nil
    }

    // MARK: - Words

    var title: String {
        hasEnded ? String(localized: "Mistral Medium has ended") : String(localized: "Mistral Medium is ending")
    }

    var message: String {
        guard let ending else { return "" }
        return hasEnded
            ? String(localized: "Mistral switched it off on \(ending.displayDate). Switch to Mistral 5 Flash with the same key, or choose another model in Settings.")
            : String(localized: "Mistral switches it off on \(ending.displayDate). Switch to Mistral 5 Flash with the same key, or choose another model in Settings.")
    }

    private var hasEnded: Bool { ending?.hasPassed(on: seams.today()) ?? false }
}

/// Which saved models are Mistral Medium, when each stops, and how one becomes Mistral 5 Flash.
/// Dates from Mistral's models page, read 2027-01-01. Pure.
enum MistralMediumRetirement {
    static let replacement = "mistral-5-flash"
    static let replacementName = "Mistral 5 Flash"

    static func lastDay(of id: String) -> ModelShutdown? {
        switch id.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "mistral-medium-latest", "mistral-medium-3-5": return ModelShutdown(year: 2027, month: 4, day: 30)
        case "mistral-medium-3", "mistral-medium-2508", "mistral-medium-2505":
            return ModelShutdown(year: 2026, month: 8, day: 31)
        default: return nil
        }
    }

    /// The latest day among the saved Mediums, so one that still answers is never called ended. Nil
    /// when there is none.
    static func lastDay(of models: [ModelConfig], except companyModelID: String?) -> ModelShutdown? {
        models.filter { isMedium($0, except: companyModelID) }
            .compactMap { lastDay(of: $0.model) }
            .max { $0.date < $1.date }
    }

    /// Moves every saved Medium. The id, key, address and reasoning level stay, so whatever uses the
    /// model still does (`ReasoningPolicy` maps a level Flash doesn't take to the nearest one).
    /// Returns whether it changed anything.
    static func move(_ models: inout [ModelConfig], except companyModelID: String?) -> Bool {
        var changed = false
        for index in models.indices where isMedium(models[index], except: companyModelID) {
            let old = models[index]
            models[index].model = replacement
            models[index].name = renamed(old.name)
            // The editor saves its Vision toggle even when nobody touched it. One that only repeats
            // what the old model could do goes back to following the model.
            if old.supportsVision == ModelConfig.inferredSupportsVision(provider: .mistral, model: old.model,
                                                                        baseURL: old.baseURL) {
                models[index].supportsVision = nil
            }
            changed = true
        }
        return changed
    }

    /// Medium on Mistral's own service. Another server behind the Mistral provider has its own
    /// model names and dates.
    private static func isMedium(_ config: ModelConfig, except companyModelID: String?) -> Bool {
        guard config.id != companyModelID, config.llmProvider == .mistral, lastDay(of: config.model) != nil,
              let host = URL(string: config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?
                .host?.lowercased() else { return false }
        return host == "mistral.ai" || host.hasSuffix(".mistral.ai")
    }

    /// A label that names Medium would be wrong after the move. Any other label is left as it is.
    static func renamed(_ name: String) -> String {
        name.replacingOccurrences(of: #"\bmistral[ -]medium\b([ -](latest|[0-9]+([.-][0-9]+)*))?"#,
                                  with: replacementName, options: [.regularExpression, .caseInsensitive])
    }
}
