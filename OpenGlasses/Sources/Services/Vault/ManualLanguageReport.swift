import Foundation

/// The lines the support report and the Developer panel carry about documents' languages and
/// the search models for them (Plan JY P1): each document's detected profile, the model family
/// and script its passages are searched with, how many of its chunks have vectors, and whether
/// each script's model is on the phone. Counts and labels only — never a document's name or text
/// (Plan DM). Pure over its inputs.
enum ManualLanguageReport {

    /// Where one script's search model stands on this phone.
    struct ModelState: Equatable {
        enum State: String { case onPhone = "on the phone", downloading, unavailable, notRequested = "not requested" }
        let script: EmbeddingScript
        let state: State
    }

    /// At most this many per-document lines; the rest are counted.
    static let documentLineLimit = 12

    /// The counts alone, with nothing about any one document.
    struct Counts: Equatable {
        var documents = 0
        var manuals = 0
        var byWordsOnly = 0
        var byScript: [EmbeddingScript: Int] = [:]
        /// Plan JY P3: groups whose search values were not measured on both a parallel baseline
        /// and a technical document.
        var lessTested: [TermRule.Group: Int] = [:]
        var models: [ModelState] = []
    }

    static func counts(_ diagnostics: [DocumentStore.LanguageDiagnostic], models: [ModelState]) -> Counts {
        var counts = Counts(documents: diagnostics.count,
                            manuals: diagnostics.filter(\.isManual).count,
                            byWordsOnly: diagnostics.filter(\.searchesByWords).count,
                            models: models)
        for diagnostic in diagnostics {
            counts.byScript[diagnostic.script, default: 0] += 1
            let group = diagnostic.profile.termRule.group
            if group.isLessTested { counts.lessTested[group, default: 0] += 1 }
        }
        return counts
    }

    static func lines(_ counts: Counts) -> [String] {
        guard counts.documents > 0 else {
            return ["Document languages: none"] + (modelLine(counts.models).map { [$0] } ?? [])
        }
        let scripts = EmbeddingScript.allCases.compactMap { script in
            counts.byScript[script].map { "\(script.diagnosticLabel) \($0)" }
        }.joined(separator: ", ")
        var out = ["Document languages: \(counts.documents) documents (\(counts.manuals) manuals); by script \(scripts); words only \(counts.byWordsOnly)"]
        let lessTested = TermRule.Group.allCases.compactMap { group in
            counts.lessTested[group].map { "\(group.rawValue) \($0)" }
        }
        if !lessTested.isEmpty { out.append("Less tested: " + lessTested.joined(separator: ", ")) }
        if let models = modelLine(counts.models) { out.append(models) }
        return out
    }

    static func lines(_ diagnostics: [DocumentStore.LanguageDiagnostic], models: [ModelState],
                      limit: Int = documentLineLimit) -> [String] {
        var out = lines(counts(diagnostics, models: models))
        guard !diagnostics.isEmpty else { return out }
        for (index, diagnostic) in diagnostics.prefix(max(limit, 0)).enumerated() {
            out.append("Document \(index + 1): \(diagnostic.line)")
        }
        if diagnostics.count > limit { out.append("Documents not listed: \(diagnostics.count - limit)") }
        return out
    }

    /// "Search models: CJK on the phone, Cyrillic downloading", or nil when no script but Latin
    /// is involved.
    static func modelLine(_ models: [ModelState]) -> String? {
        guard !models.isEmpty else { return nil }
        return "Search models: " + models.map { "\($0.script.diagnosticLabel) \($0.state.rawValue)" }.joined(separator: ", ")
    }

    /// The scripts worth reporting a model for: those of the stored documents and of the phone's
    /// languages, Latin left out (its model is reported with Field Assist's search setting).
    static func reportedScripts(_ diagnostics: [DocumentStore.LanguageDiagnostic],
                                preferredLanguages: [String]) -> [EmbeddingScript] {
        let wanted = Set(diagnostics.map(\.script)).union(EmbeddingScript.aheadOfTime(preferredLanguages: preferredLanguages))
        return EmbeddingScript.allCases.filter { $0 != .latin && wanted.contains($0) }
    }

    /// The lines for the app's store as it is now.
    @MainActor
    static func current(store: DocumentStore, assets: ScriptModelAssets = .shared,
                        preferredLanguages: [String] = Locale.preferredLanguages) -> [String] {
        let diagnostics = store.languageDiagnostics()
        return lines(diagnostics, models: modelStates(for: diagnostics, assets: assets,
                                                      preferredLanguages: preferredLanguages))
    }

    /// The counts for the app's store as it is now.
    @MainActor
    static func currentCounts(store: DocumentStore, assets: ScriptModelAssets = .shared,
                              preferredLanguages: [String] = Locale.preferredLanguages) -> Counts {
        let diagnostics = store.languageDiagnostics()
        return counts(diagnostics, models: modelStates(for: diagnostics, assets: assets,
                                                       preferredLanguages: preferredLanguages))
    }

    @MainActor
    private static func modelStates(for diagnostics: [DocumentStore.LanguageDiagnostic],
                                    assets: ScriptModelAssets, preferredLanguages: [String]) -> [ModelState] {
        reportedScripts(diagnostics, preferredLanguages: preferredLanguages).map { script in
            // The asset's presence, not a loaded model: a report must not load a model it does
            // not search with.
            ModelState(script: script, state: assets.isReady(script) ? .onPhone
                       : assets.isDownloading(script) ? .downloading
                       : assets.lastFailed.contains(script) ? .unavailable : .notRequested)
        }
    }
}
