import Foundation

/// Moves saved Mistral Medium models to Mistral 5 Flash, once, when the app updates.
///
/// Mistral deprecated Medium 3.5, which `mistral-medium-latest` points to, on 31 October 2026 and
/// retires it on 30 April 2027; the earlier Mediums are already retired (models page, read
/// 2027-01-01). Once only, for two reasons: the wearer may pick Medium again while it lasts, and
/// Mistral could later point `mistral-medium-latest` at a newer model. Pure: no storage but the
/// flag.
enum MistralMediumRetirement {
    static let doneKey = "mistralMediumMovedToFlash.v1"
    static let replacement = "mistral-5-flash"
    static let replacementName = "Mistral 5 Flash"

    /// Every Medium ID on Mistral's models page, plus the short forms the app has listed.
    static let retiredIDs: Set<String> = [
        "mistral-medium-latest", "mistral-medium-3-5", "mistral-medium-3-5-26-04",
        "mistral-medium-2508", "mistral-medium-3-1-25-08",
        "mistral-medium-2505", "mistral-medium-3-25-05", "mistral-medium-3",
        "mistral-medium-2312", "mistral-medium",
    ]

    static func isDue(in defaults: UserDefaults) -> Bool { !defaults.bool(forKey: doneKey) }

    /// Called once the moved list is stored, and not before.
    static func markDone(in defaults: UserDefaults) { defaults.set(true, forKey: doneKey) }

    /// Moves every Medium on Mistral's own service, except `companyModelID`: a company's model
    /// follows its profile, which would put Medium back. Returns whether it changed anything.
    ///
    /// The id, key, address and reasoning level stay, so whatever uses the model still does
    /// (`ReasoningPolicy` maps a level Flash doesn't take to the nearest one).
    static func move(_ models: inout [ModelConfig], companyModelID: String?) -> Bool {
        var changed = false
        for index in models.indices where models[index].id != companyModelID && isRetired(models[index]) {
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

    private static func isRetired(_ config: ModelConfig) -> Bool {
        config.llmProvider == .mistral && isMistralsOwn(config.baseURL)
            && retiredIDs.contains(config.model.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Another server behind the Mistral provider has its own model names and dates.
    private static func isMistralsOwn(_ baseURL: String) -> Bool {
        guard let host = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else {
            return false
        }
        return host == "mistral.ai" || host.hasSuffix(".mistral.ai")
    }

    /// A label that names Medium would now be wrong. Any other label is left as it is.
    static func renamed(_ name: String) -> String {
        name.replacingOccurrences(of: #"\bmistral[ -]medium\b([ -](latest|[0-9]+([.-][0-9]+)*))?"#,
                                  with: replacementName, options: [.regularExpression, .caseInsensitive])
    }
}
