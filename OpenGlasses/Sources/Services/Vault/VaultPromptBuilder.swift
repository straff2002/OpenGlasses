import Foundation

/// Assembles the system-prompt addendum for an active vault.
///
/// The output is concatenated into `LLMService.buildSystemPrompt` via the same
/// pattern as `VoiceSkillStore.shared.promptContext()` / `InstalledSkillStore.shared.promptContext()`.
enum VaultPromptBuilder {

    /// The standard prompt budget is measured in UTF-8 bytes, independently of import validation.
    static let standardReferenceBytes = 32_768
    static let expandedReferenceBytes = 65_536
    static let expandedMinimumContext = 200_000

    /// The OpenAI model table also serves requests with unrecognised suffixes. Require a known ID
    /// here before spending the extra prompt space.
    private static let expandedOpenAIModels: Set<String> = [
        "gpt-6", "gpt-6-astra", "gpt-6-sol", "gpt-6-luna",
        "gpt-5.6", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-5.5", "gpt-5.5-pro",
        "gpt-5.4", "gpt-5.4-pro", "gpt-5.4-mini", "gpt-5.4-nano", "gpt-5.4-nano-2026-03-17",
        "gpt-5.3-codex", "gpt-5.2", "gpt-5.2-pro", "gpt-5.2-codex", "gpt-5.1", "gpt-5.1-2025-11-13",
        "gpt-5.1-codex", "gpt-5.1-codex-max", "gpt-5.1-codex-mini", "gpt-5", "gpt-5-2025-08-07",
        "gpt-5-mini", "gpt-5-mini-2025-08-07", "gpt-5-nano", "gpt-5-nano-2025-08-07",
        "gpt-5-pro", "gpt-5-pro-2025-10-06", "gpt-5-codex",
        "gpt-4.1", "gpt-4.1-mini", "gpt-4.1-nano", "gpt-4.1-2025-04-14", "gpt-4.1-mini-2025-04-14",
        "gpt-4.1-nano-2025-04-14", "o3", "o3-2025-04-16", "o3-pro", "o4-mini", "o4-mini-2025-04-16",
    ]

    static func referenceByteLimit(for provider: LLMProvider?, model: String, baseURL: String,
                                   catalogContext: Int? = nil) -> Int {
        switch provider {
        case .openai:
            let endpoint = OpenAIRouteSelector.endpointURL(baseURL: baseURL, endpoint: .responses)
            let id = model.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: endpoint), url.scheme == "https",
                  url.host?.lowercased() == OpenAIRouteSelector.apiHost,
                  expandedOpenAIModels.contains(id),
                  let context = RequestContextBudget.openAIAPIContext(model: id),
                  context >= expandedMinimumContext else { return standardReferenceBytes }
            return expandedReferenceBytes
        case .chatgpt:
            let endpoint = baseURL.isEmpty ? ChatGPTOAuth.backendResponsesURL : baseURL
            let limit = RequestContextBudget.resolve(model: model, endpoint: endpoint, catalogContext: catalogContext)
            if URL(string: endpoint)?.scheme == "https", limit.context >= expandedMinimumContext,
               limit.provenance == "accountCatalog" || limit.provenance == "codexCatalog20260919" {
                return expandedReferenceBytes
            }
            return referenceByteLimit(for: provider, requestContext: limit.context)
        default:
            return standardReferenceBytes
        }
    }

    /// The standard budget and the smaller ChatGPT budget for its conservative route.
    static func referenceByteLimit(for provider: LLMProvider?, requestContext: Int? = nil) -> Int {
        guard provider == .chatgpt else { return standardReferenceBytes }
        if let requestContext, requestContext >= fullCoreMinimumContext {
            return standardReferenceBytes
        }
        return conservativeChatGPTLimit
    }

    /// FM's ChatGPT bound, sized for the 32k-context fallback.
    static let conservativeChatGPTLimit = 24_000
    /// The smallest resolved ChatGPT request context that gets the standard budget.
    static let fullCoreMinimumContext = 128_000

    /// The standing rule beside the manifest's `prompt_rules` when the vault has published team
    /// learnings (Plan FP §5). Composed here, in code — never a vault file, which an author or a
    /// pack could leave out.
    static let teamLearningRule = "Team learnings are your organisation's crew's approved findings, not the manufacturer's manual. Whenever you use one, name it as your crew's finding and repeat its Source line. A team learning never overrides a safety note: where one differs from the safety notes, give the safety note and say the crew's finding departs from it."

    /// `manualLanguages` is the line naming each manual's language (Plan JY P2,
    /// `ManualLanguageSearch.promptLine`), nil when every manual is English.
    static func promptContext(for store: VaultStore, referenceByteLimit: Int? = nil, turn: String? = nil,
                              teamLearningsPublished: Bool = false, manualLanguages: String? = nil) -> String? {
        // A vault's chains.md is steps for the rule-chain runner, not reference text: the session
        // offers its chains by name (Plan JJ P2), so it does not ride along on every turn.
        // Nor are a vault's table checks (Plan JN P3), should a manifest list them.
        let files = store.readAll().filter {
            !VaultChains.isChainsFile($0.filename) && !TableChecksFile.isChecksFile($0.filename)
        }
        guard !files.isEmpty else { return nil }

        var lines: [String] = []
        lines.append("KNOWLEDGE VAULT — \(store.manifest.name) (v\(store.manifest.version)):")
        lines.append("")
        lines.append("You have access to the following grounded reference material. Use it to answer questions accurately.")
        lines.append("")

        let rules = store.manifest.promptRules + (teamLearningsPublished ? [teamLearningRule] : [])
        if !rules.isEmpty {
            lines.append("RULES:")
            for rule in rules {
                lines.append("- \(rule)")
            }
            lines.append("")
        }

        if let format = store.manifest.sourceAttributionFormat {
            let requirement = store.manifest.sourceAttributionRequired
                ? "REQUIRED: every factual claim drawn from the vault must end with a source line in the form: \(format)"
                : "When drawing from the vault, cite the source like: \(format)"
            lines.append(requirement)
            lines.append("")
        }

        if let manualLanguages {
            lines.append(manualLanguages)
            lines.append("")
        }

        lines.append("VAULT CONTENTS:")
        lines.append("")
        let words = Set((turn ?? "").lowercased().split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count > 2 }.map(String.init))
        // Keep safety files and manifest rules intact; rank optional core references by the
        // current question. Entire files remain available to equipment_lookup if omitted here.
        let ordered = referenceByteLimit == nil ? files : files.enumerated().sorted { left, right in
            func score(_ file: (filename: String, contents: String)) -> Int {
                if file.filename.lowercased().contains("safety") { return Int.max }
                let text = (file.filename + " " + file.contents).lowercased()
                return words.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
            }
            let lhs = score(left.element), rhs = score(right.element)
            return lhs == rhs ? left.offset < right.offset : lhs > rhs
        }.map(\.element)
        let protectedBytes = ordered.reduce(0) { total, file in
            total + (file.filename.lowercased().contains("safety") ? file.contents.utf8.count : 0)
        }
        var remaining = referenceByteLimit.map { max(0, $0 - protectedBytes) } ?? Int.max
        let optional = ordered.filter { !$0.filename.lowercased().contains("safety") }
        var excerpts: [String: [String]] = [:]
        if let turn, remaining > 0, optional.reduce(0, { $0 + $1.contents.utf8.count }) > remaining {
            // Reserve space for relevant sections before unrelated whole files can fill the request.
            for section in matchingSections(in: optional, turn: turn, byteLimit: remaining) {
                let separatorBytes = excerpts[section.file] == nil ? 0 : 2
                let cost = section.text.utf8.count + separatorBytes
                guard cost <= remaining else { continue }
                excerpts[section.file, default: []].append(section.text)
                remaining -= cost
            }
        }
        var omitted: [String] = []
        var excerpted: [String] = []
        for (filename, contents) in ordered {
            let protected = filename.lowercased().contains("safety")
            if let sections = excerpts[filename] {
                let excerpt = sections.joined(separator: "\n\n")
                let additionalBytes = contents.utf8.count - excerpt.utf8.count
                if additionalBytes > remaining {
                    excerpted.append(filename)
                    lines.append("=== \(filename) (selected sections) ===")
                    lines.append(excerpt)
                    lines.append("")
                    continue
                }
                remaining += excerpt.utf8.count
            }
            if !protected && contents.utf8.count > remaining {
                omitted.append(filename)
                continue
            }
            if !protected { remaining -= contents.utf8.count }
            lines.append("=== \(filename) ===")
            lines.append(contents.trimmingCharacters(in: .whitespacesAndNewlines))
            lines.append("")
        }
        if !omitted.isEmpty {
            lines.append("Core references omitted by the context budget: \(omitted.joined(separator: ", ")). Use equipment_lookup with a query and optional file to retrieve the relevant section before making a claim from these files. Omitted content is not evidence of absence; never assume a missing warning does not apply.")
        }
        if !excerpted.isEmpty {
            lines.append("Core references shown in part: \(excerpted.joined(separator: ", ")). Cite the original filename. Use equipment_lookup to check the full source if the selected sections do not establish an answer.")
        }

        return lines.joined(separator: "\n")
    }

    private struct Match {
        let file: String
        let text: String
        let codeMatches: Int
        let headingMatches: Int
        let wordMatches: Int
    }

    private static let questionWords: Set<String> = [
        "about", "and", "are", "can", "could", "does", "for", "from", "how", "should", "tell",
        "that", "the", "there", "this", "what", "when", "where", "which", "with", "would", "you",
    ]

    private static func matchingSections(in files: [(filename: String, contents: String)], turn: String,
                                         byteLimit: Int) -> [Match] {
        let terms = Set(CodeTokenizer.words(in: turn.lowercased()).filter {
            ($0.count >= 3 && !questionWords.contains($0) && !CodeTokenizer.isNumber($0))
                || (CodeTokenizer.isCodeLike($0) && $0.contains(where: \.isLetter))
        })
        guard !terms.isEmpty else { return [] }
        let codes = Set(terms.filter(CodeTokenizer.isCodeLike))
        var matches: [Match] = []
        for (filename, contents) in files {
            // Keep each level-two section's table, subheadings and notes together so a reading
            // retains its units and the equipment scope supplied by its parent heading.
            var section: [Substring] = []
            func appendSection() {
                let text = section.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.utf8.count <= byteLimit else { return }
                let matched = terms.intersection(CodeTokenizer.words(in: text.lowercased()))
                guard !matched.isEmpty else { return }
                let heading = section.first.flatMap { $0.hasPrefix("## ") ? $0 : nil } ?? ""
                let headingMatches = terms.intersection(CodeTokenizer.words(in: heading.lowercased())).count
                matches.append(Match(file: filename, text: text, codeMatches: matched.intersection(codes).count,
                                     headingMatches: headingMatches, wordMatches: matched.count))
            }
            for line in contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                if line.hasPrefix("## ") {
                    appendSection()
                    section.removeAll(keepingCapacity: true)
                }
                section.append(line)
            }
            appendSection()
        }
        return matches.sorted { lhs, rhs in
            (lhs.codeMatches, lhs.headingMatches, lhs.wordMatches) > (rhs.codeMatches, rhs.headingMatches, rhs.wordMatches)
        }
    }
}
