import Foundation

/// The versioned bundled catalog of local models (Plan DZ, P0 item 4; sizes corrected under FC P0).
///
/// Before this existed, the model list was a hard-coded array of `RecommendedModel` inside
/// `LocalLLMService`, mixing display copy with the facts the runtime needs. The catalog owns both
/// halves now and `LocalLLMService.recommendedModels` / `visionModelIds` / `expectedDownloadBytes`
/// are **compatibility projections** of it — same values, same order, no call site changed.
///
/// Sizes used to be authored as display strings ("1.5 GB") and parsed back into bytes with a
/// gibibyte multiplier. That made every number wrong twice over: the unit was misnamed, and one
/// entry (SmolVLM2 2.2B) was understated threefold. Each entry now carries a
/// ``VerifiedSnapshot`` of exact byte counts read from the model host's API, and the display
/// string is derived from those bytes — there is no authored size left to drift.
///
/// It stays Swift rather than the JSON resource the plan sketches, because a JSON entry's whole
/// point is the per-file size/digest/revision triple, and no MLX entry has digests: these are hub
/// *snapshots*, fetched whole by repository id. The JSON catalog arrives with the acquisition
/// pipeline that can populate the per-file half.
///
/// No MLX import: pure, headless-testable, and safe to consult before any runtime exists.
enum LocalModelCatalog {

    /// Bumped when the catalog's *shape* changes, so a stored record can say what it was built from.
    static let version = 1

    // MARK: - Verified snapshots

    /// Exact, measured facts about one hub repository at one revision.
    ///
    /// **Provenance.** Every value below was read from the Hugging Face model API
    /// (`GET https://huggingface.co/api/models/<repository>?blobs=true`) on its `verifiedOn` day, summing
    /// the `size` of every file the repository lists at the recorded `sha`. The MLX download path
    /// fetches the whole snapshot by repository id (`LocalLLMService.downloadModel` →
    /// `downloadSnapshot(of:)`, no file filter), so the repository total *is* the download.
    ///
    /// `revision` is recorded as provenance — the sha these numbers were measured at — and is
    /// deliberately **not** used as the descriptor's revision. Pinning it would flip
    /// `LocalModelDescriptor.installationFaults()` and `LocalModelFitReport`'s
    /// `.unresolvedRevision` blocker, which are exactly what stop the acquisition pipeline
    /// accepting an unpinned MLX entry today, while the legacy download path would still fetch
    /// `main`. Claiming a pin the downloader does not honour belongs to the acquisition work, not
    /// to a metadata correction.
    struct VerifiedSnapshot: Equatable, Sendable {
        /// The commit these byte counts were measured at. Provenance only — see the note above.
        let revision: String
        /// Every file in the repository at `revision`, summed. This is what a fresh install pulls.
        let totalBytes: Int64
        /// `model.safetensors` alone — the weights that become resident when the model loads.
        let weightsBytes: Int64
        /// How many files the repository listed, so a silently truncated re-verification shows up.
        let fileCount: Int
        /// ISO day the measurement was taken.
        let verifiedOn: String
    }

    /// A catalog entry: the runtime-facing descriptor, the verified artifact facts, and the copy
    /// the picker renders.
    struct Entry: Equatable, Sendable {
        let descriptor: LocalModelDescriptor
        /// Measured artifact facts. The single source for every byte count this entry reports.
        let snapshot: VerifiedSnapshot
        let notes: String
        /// Minimum device RAM (GB) to offer this model. 0 = no restriction.
        let minimumRAMGB: Double
        /// What backs this entry's capability claims (Plan MQ P0) — the GGUF catalog's rule, applied
        /// here too: `.vision` and `.toolFriendly` reach the descriptor only on `deviceVerified`.
        let evidence: Evidence
        /// What the entry would claim once a device run backs it. Not a claim: the descriptor's
        /// capabilities are this, filtered by `evidence` (`claimedCapabilities(_:evidence:)`).
        let pendingClaims: Set<LocalModelCapability>
        /// The publisher's recommended sampling (Plan MQ H1), or nil for the global set.
        var sampling: LocalModelSampling? = nil
        /// The dated qualification record in `reports/` that backs `deviceVerified` (decision 8),
        /// as a path from the repository root. A test fails when it names a file git does not track.
        var evidenceRecord: String? = nil

        var id: LocalModelID { descriptor.id }

        /// The download size as the picker shows it. Derived from ``VerifiedSnapshot/totalBytes``,
        /// never authored — the accessor keeps its old name so `RecommendedModel` and the two
        /// picker screens are unchanged, but the value can no longer disagree with the bytes.
        var estimatedSize: String { formattedDownloadSize(snapshot.totalBytes) }
    }

    // MARK: - Authoritative capability claims

    /// Model ids whose checkpoints declare a vision tree. Factual, asserted here rather than
    /// inferred from the name, and the single source `LocalLLMService.visionModelIds` projects.
    /// It decides which factory loads a model and where a photo turn goes, so it is unchanged by
    /// Plan MQ: what changed is that the *badge* (`.vision` on the descriptor) now waits for device
    /// evidence like every other claim.
    ///
    /// It is a superset of the catalog's vision entries: both hub casings of the Gemma 4 E-series
    /// appear in the wild, and a user who typed the other one must still get the VLM factory.
    static let visionCapableModelIDs: Set<String> = [
        "mlx-community/SmolVLM2-2.2B-Instruct-mlx",
        "mlx-community/SmolVLM2-500M-Video-Instruct-mlx",
        "mlx-community/gemma-4-e2b-it-4bit",
        "mlx-community/gemma-4-E2B-it-4bit",
        "mlx-community/gemma-4-e4b-it-4bit",
        "mlx-community/Qwen3.5-0.8B-4bit",
        "prism-ml/Ternary-Bonsai-2-4B-mlx-2bit",
    ]

    /// Models whose chat template opens a `<think>` block unless it is told not to (Plan PG). A
    /// spoken answer can't wait for thousands of thinking tokens, and a photo turn's 512 would be
    /// spent before the first word, so every turn tells them not to. Not
    /// `LocalModelBudget.reasoningModelIds`, whose templates think whatever they are told.
    static let toldNotToThinkModelIDs: Set<String> = [
        "prism-ml/Ternary-Bonsai-2-4B-mlx-2bit",
    ]

    /// The entries that would wear the tool badge once a device run backs it: the checkpoints that
    /// were trained for tool calls and were listed as tool-capable before Plan MQ. A wish list, not
    /// a claim — `claimedCapabilities` lets `.toolFriendly` through only on `deviceVerified`
    /// evidence, and no MLX entry has any. Qwen 2.5 0.5B is left off on purpose: tool calling at
    /// 4-bit collapses at 1B and below, so it needs a device run before it is even a candidate.
    /// What a phone under the default model's RAM floor is offered at first run, best first
    /// (`OfflineModelOffer.catalogCandidates`). Tool candidates that answer without a reasoning
    /// pause come first: Qwen 2.5 3B, then LFM2.5, which thinks before every answer. The rest of the
    /// catalog follows in picker order. The picker order itself is unchanged.
    static let smallPhonePreference: [LocalModelID] = [
        LocalModelID("mlx-community/Qwen2.5-3B-Instruct-4bit"),
        LocalModelID("LiquidAI/LFM2.5-2.6B-MLX-4bit"),
    ]

    static let toolCandidateModelIDs: Set<String> = [
        "mlx-community/gemma-4-e2b-it-4bit",
        "mlx-community/gemma-4-e4b-it-4bit",
        "LiquidAI/LFM2.5-2.6B-MLX-4bit",
        "mlx-community/Qwen2.5-3B-Instruct-4bit",
    ]

    /// The capabilities an entry may carry: `.text`, plus whatever it would claim when the claim is
    /// backed by a device run. The GGUF catalog's rule (`validationError(for: GGUFEntry)`), applied
    /// by construction to the MLX entries.
    static func claimedCapabilities(_ pending: Set<LocalModelCapability>,
                                    evidence: Evidence) -> Set<LocalModelCapability> {
        evidence == .deviceVerified ? pending.union([.text]) : [.text]
    }

    /// Why an MLX entry may not ship as built. Nil means it may. The same badge rule the GGUF
    /// catalog enforces: a capability beyond `.text` needs device evidence.
    static func validationError(for entry: Entry) -> String? {
        guard entry.descriptor.runtime == .mlx else { return "runtime is not mlx" }
        guard entry.descriptor.capabilities.contains(.text) else { return "no text capability" }
        if entry.evidence != .deviceVerified {
            let badged = entry.descriptor.capabilities.subtracting([.text])
            guard badged.isEmpty else {
                return "claims \(badged.map(\.rawValue).sorted().joined(separator: ", "))"
                    + " without device evidence"
            }
        } else if let reason = evidenceRecordError(entry.evidenceRecord) {
            return reason
        }
        if let reason = entry.sampling?.validationError(supportsPresencePenalty: true) { return reason }
        return nil
    }

    /// Decision 8: device evidence names its dated record in `reports/`. Nil when `record` is a
    /// JSON file under `reports/`; that git tracks it is `LocalModelCatalogTests`' check.
    static func evidenceRecordError(_ record: String?) -> String? {
        guard let record, !record.isEmpty else { return "device evidence names no qualification record" }
        guard record.hasPrefix("reports/"), record.hasSuffix(".json"), !record.contains("..") else {
            return "the qualification record must be a JSON file under reports/"
        }
        return nil
    }

    /// Whether a downloaded model has earned the Field Assist tool set (Plan MQ decision 6): its
    /// catalog entry, MLX or GGUF, claims tool calls on device evidence. An uncatalogued model never
    /// has. Until a model has, it keeps the everyday local tools and nothing more.
    static func qualifiesForFieldAssistTools(_ id: LocalModelID,
                                             ggufEntries: [GGUFEntry] = bundledGGUFEntries()) -> Bool {
        if let entry = entry(for: id) {
            return entry.evidence == .deviceVerified && entry.descriptor.supportsTools
        }
        if let entry = ggufEntries.first(where: { $0.id == id }) {
            return entry.evidence == .deviceVerified && entry.descriptor.supportsTools
        }
        return false
    }

    /// The badges a row may show for `descriptor` today. An installation record keeps the
    /// capabilities it was written with, and a record from before Plan MQ still says `.vision` and
    /// `.toolFriendly`; the claim comes from the current catalog instead. An MLX model the catalog
    /// doesn't know claims text alone. A GGUF descriptor keeps its own: the bundled catalog already
    /// refused any badge without device evidence, and an import never grants one.
    static func currentClaims(for descriptor: LocalModelDescriptor) -> Set<LocalModelCapability> {
        switch descriptor.runtime {
        case .mlx: return entry(for: descriptor.id)?.descriptor.capabilities ?? [.text]
        case .llamaCpp: return descriptor.capabilities
        }
    }

    /// What the picker's capability filter reads. The vision filter answers "which models can look
    /// at photos" — an architectural fact (`visionCapableModelIDs`, the set that sends a photo turn
    /// to the vision factory), not a badge — so it keeps listing those models while their vision
    /// badge waits for device evidence.
    static func filterCapabilities(for descriptor: LocalModelDescriptor) -> Set<LocalModelCapability> {
        var capabilities = currentClaims(for: descriptor)
        if descriptor.runtime == .mlx, visionCapableModelIDs.contains(descriptor.id.rawValue) {
            capabilities.insert(.vision)
        }
        // A GGUF model looks at photos through a separate file, listed with it (Plan PG P3).
        if descriptor.visionFile != nil { capabilities.insert(.vision) }
        return capabilities
    }

    // MARK: - Entries

    /// The recommended models, in the order the picker shows them.
    ///
    /// Order is part of the contract: `LocalModelManagerView` and `AgenticFeaturesView` render this
    /// array directly, and the first entry is the one first-run offers.
    ///
    /// The copy carries no qualification claim. Nothing in this repository records a device test
    /// for any of these checkpoints, so the notes describe what a model *is* and what it costs,
    /// and leave "works well on your phone" to the device-qualification pass that can measure it.
    static let entries: [Entry] = [
        // Gemma 4 — the on-device agent pair
        entry(id: "mlx-community/gemma-4-e2b-it-4bit",
              displayName: "Gemma 4 E2B (Agent)",
              snapshot: VerifiedSnapshot(revision: "238767527555cb75a05732a84dff5d6ba0dd6809",
                                         totalBytes: 3_583_088_661,
                                         weightsBytes: 3_550_670_554,
                                         fileCount: 10,
                                         verifiedOn: "2026-09-15"),
              quantization: "4bit",
              notes: String(localized: "On-device agent — tool calling, 140+ languages, vision. Uses about 4 GB of memory while running."),
              minimumRAMGB: 8,
              sampling: gemma4Sampling),
        entry(id: "mlx-community/gemma-4-e4b-it-4bit",
              displayName: "Gemma 4 E4B (Agent+)",
              snapshot: VerifiedSnapshot(revision: "475b9088d29754a3379866cf5aeb6b41acd313c2",
                                         totalBytes: 5_179_241_512,
                                         weightsBytes: 5_146_800_534,
                                         fileCount: 10,
                                         verifiedOn: "2026-09-15"),
              quantization: "4bit",
              notes: String(localized: "Bigger Gemma 4 — tool calling and vision with more room for quality. Needs a high-memory device (12 GB)."),
              minimumRAMGB: 12,
              sampling: gemma4Sampling),
        // Vision models (can see photos from glasses)
        // Plan PG: the two below are quantized, and smaller than the SmolVLM2 of about their size.
        entry(id: "prism-ml/Ternary-Bonsai-2-4B-mlx-2bit",
              displayName: "Bonsai 2 4B (Vision)",
              snapshot: VerifiedSnapshot(revision: "dff2caaa23fa8706164c44c10f1b58feb405f76a",
                                         totalBytes: 1_952_310_672,
                                         weightsBytes: 1_871_365_704,
                                         fileCount: 27,
                                         verifiedOn: "2026-12-29"),
              quantization: "2bit",
              notes: String(localized: "Vision model — sees photos. A 4B model packed to 2 bits, so it needs less than half the memory of SmolVLM2 2.2B."),
              minimumRAMGB: 6,
              sampling: bonsai2Sampling),
        entry(id: "mlx-community/Qwen3.5-0.8B-4bit",
              displayName: "Qwen 3.5 0.8B (Vision)",
              snapshot: VerifiedSnapshot(revision: "da28692b5f139cb0ec58a356b437486b7dac7462",
                                         totalBytes: 652_029_391,
                                         weightsBytes: 625_229_487,
                                         fileCount: 12,
                                         verifiedOn: "2026-12-29"),
              quantization: "4bit",
              notes: String(localized: "The smallest model that sees photos. Good for simple questions about a photo."),
              sampling: qwen35SmallSampling),
        entry(id: "mlx-community/SmolVLM2-2.2B-Instruct-mlx",
              displayName: "SmolVLM2 2.2B (Vision)",
              snapshot: VerifiedSnapshot(revision: "844516024a1c4400d34489b89ee067d794e432ed",
                                         totalBytes: 4_498_568_233,
                                         weightsBytes: 4_493_651_795,
                                         fileCount: 14,
                                         verifiedOn: "2026-09-15"),
              quantization: nil,
              notes: String(localized: "Vision model — sees photos and video frames. Its weights are unquantized, so both the download and the memory it needs are large for its parameter count."),
              // 4.5 GB of unquantized weights, read whole into memory, is more than a 6 GB iPhone
              // lets the app hold: `MemoryHeadroom.canLoad` refuses it there after the download.
              // Without a floor it was the first-run fallback on every 6 GB phone (build 858).
              minimumRAMGB: 8),
        entry(id: "mlx-community/SmolVLM2-500M-Video-Instruct-mlx",
              displayName: "SmolVLM2 500M (Vision)",
              snapshot: VerifiedSnapshot(revision: "fa57db46815177fbdfd65cc85a2b3416a8332268",
                                         totalBytes: 1_019_926_804,
                                         weightsBytes: 1_015_023_993,
                                         fileCount: 14,
                                         verifiedOn: "2026-09-15"),
              quantization: nil,
              notes: String(localized: "Small vision model — basic photo understanding.")),
        // Text-only MLX models
        entry(id: "LiquidAI/LFM2.5-2.6B-MLX-4bit",
              displayName: "LFM2.5 2.6B (Reasoning)",
              snapshot: VerifiedSnapshot(revision: "04efa23776ce61ec34ec95ec34c859854c89542b",
                                         totalBytes: 1_601_123_632,
                                         weightsBytes: 1_583_152_892,
                                         fileCount: 10,
                                         verifiedOn: "2026-09-15"),
              quantization: "4bit",
              notes: String(localized: "Liquid AI hybrid reasoning model — thinks before every answer (expect a pause before speech starts), then answers with tool use and instruction following."),
              sampling: lfm25Sampling),
        entry(id: "mlx-community/Qwen2.5-3B-Instruct-4bit",
              displayName: "Qwen 2.5 3B",
              snapshot: VerifiedSnapshot(revision: "4f83f8f146fdf28b512a06562b671d7af4fab457",
                                         totalBytes: 1_747_851_324,
                                         weightsBytes: 1_736_293_090,
                                         fileCount: 11,
                                         verifiedOn: "2026-09-15"),
              quantization: "4bit",
              notes: String(localized: "General reasoning and tool use.")),
        // (Gemma 2 2B was retired from this list in favour of the Gemma 4 pair above —
        // vision + tools at comparable footprints. Already-downloaded copies keep working:
        // loading is by id, its `LocalModelBudget` entry remains, and the legacy migration
        // gives it a compatibility descriptor.)
        entry(id: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
              displayName: "Qwen 2.5 0.5B",
              snapshot: VerifiedSnapshot(revision: "a5339a4131f135d0fdc6a5c8b5bbed2753bbe0f3",
                                         totalBytes: 289_601_064,
                                         weightsBytes: 278_064_920,
                                         fileCount: 11,
                                         verifiedOn: "2026-09-15"),
              quantization: "4bit",
              notes: String(localized: "Ultra-light, basic capability.")),
    ]

    // MARK: - Publishers' sampling (Plan MQ H1)

    /// Google's Gemma 4 model cards (E2B and E4B instruction-tuned), "Best Practices" › "1. Sampling
    /// Parameters": one standardized configuration "across all use cases". The cards give no min-p,
    /// no repetition penalty and nothing specific to tool calls, so those stay global. Read
    /// 2026-11-22.
    static let gemma4Sampling = LocalModelSampling(
        general: .init(temperature: 1.0, topP: 0.95, topK: 64),
        source: "Gemma 4 E2B/E4B model cards, Best Practices: Sampling Parameters (temperature 1.0, top-p 0.95, top-k 64), read 2026-11-22")

    /// Liquid AI's LFM2.5 2.6B model card, "Model Details" › "Generation parameters". The values
    /// `LocalLLMService.generateParameters(for:)` hard-coded for reasoning models before H1, moved
    /// here. The card states no top-p, so the global top-p applies (it was the library's 1.0).
    /// Read 2026-11-22.
    static let lfm25Sampling = LocalModelSampling(
        general: .init(temperature: 0.1, topK: 50, repetitionPenalty: 1.1),
        source: "LFM2.5 2.6B model card, Model Details: Generation parameters (temperature 0.1, top-k 50, repetition penalty 1.1), read 2026-11-22")

    /// Prism ML's Bonsai 2 4B model card, the sampling settings it recommends, "Non-thinking mode":
    /// the app asks this model not to think (`toldNotToThinkModelIDs`). Read 2026-12-29.
    static let bonsai2Sampling = LocalModelSampling(
        general: .init(temperature: 0.7, topP: 0.8, topK: 20, minP: 0, repetitionPenalty: 1.0, presencePenalty: 1.5),
        source: "Ternary Bonsai 2 4B model card, recommended sampling settings, non-thinking mode (temperature 0.7, top-p 0.80, top-k 20, min-p 0, presence penalty 1.5, repetition penalty 1.0), read 2026-12-29")

    /// Qwen's Qwen3.5 0.8B model card, "Non-thinking mode for VL tasks". The card has another set for
    /// text; one set covers every turn here, and this model is in the catalog for its photos. Read
    /// 2026-12-29.
    static let qwen35SmallSampling = LocalModelSampling(
        general: .init(temperature: 0.7, topP: 0.8, topK: 20, minP: 0, repetitionPenalty: 1.0, presencePenalty: 1.5),
        source: "Qwen3.5-0.8B model card, non-thinking mode for VL tasks (temperature 0.7, top-p 0.80, top-k 20, min-p 0, presence penalty 1.5, repetition penalty 1.0), read 2026-12-29")

    /// Build an entry, deriving every runtime fact from the one place that already owns it —
    /// context window from `LocalModelBudget`, working set from `MemoryHeadroom`, capabilities from
    /// the asserted sets above, and every byte count from the verified snapshot. Nothing is
    /// inferred from the id string, and nothing is parsed back out of display copy.
    ///
    /// Weights and download are deliberately different numbers: `estimatedWeightsBytes` is what
    /// becomes resident (`model.safetensors`), while the download is the whole snapshot. The two
    /// differ by only the tokenizer and configs here, but they are not the same fact.
    private static func entry(id rawID: String,
                              displayName: String,
                              snapshot: VerifiedSnapshot,
                              quantization: String?,
                              notes: String,
                              minimumRAMGB: Double = 0,
                              evidence: Evidence = .fileMetadataOnly,
                              evidenceRecord: String? = nil,
                              sampling: LocalModelSampling? = nil) -> Entry {
        let weights = snapshot.weightsBytes
        let working = MemoryHeadroom.workingOverheadBytes
        var pending: Set<LocalModelCapability> = [.text]
        if visionCapableModelIDs.contains(rawID) { pending.insert(.vision) }
        if toolCandidateModelIDs.contains(rawID) { pending.insert(.toolFriendly) }
        let capabilities = claimedCapabilities(pending, evidence: evidence)

        let descriptor = LocalModelDescriptor(
            id: LocalModelID(rawID),
            displayName: displayName,
            runtime: .mlx,
            repositoryID: rawID,
            // Honest: the MLX path fetches whatever `main` holds. The snapshot records the sha its
            // byte counts were measured at, but the descriptor stays unpinned, because
            // `installationFaults()` refuses to *download* an unpinned descriptor precisely so a
            // revision nothing actually requests cannot quietly become the new normal.
            revision: LocalModelDescriptor.floatingRevision,
            files: [],
            quantization: quantization,
            capabilities: capabilities,
            contextLength: LocalModelBudget.contextWindow(for: rawID),
            estimatedWeightsBytes: weights,
            estimatedWorkingBytes: working,
            minimumHeadroomBytes: weights + working,
            license: .unverified)
        return Entry(descriptor: descriptor,
                     snapshot: snapshot,
                     notes: notes,
                     minimumRAMGB: minimumRAMGB,
                     evidence: evidence,
                     pendingClaims: pending,
                     sampling: sampling,
                     evidenceRecord: evidenceRecord)
    }

    // MARK: - Lookup

    static func entry(for id: LocalModelID) -> Entry? {
        entries.first { $0.id == id }
    }

    static func descriptor(for id: LocalModelID) -> LocalModelDescriptor? {
        entry(for: id)?.descriptor
    }

    /// Exact bytes a fresh install of this model pulls, or `nil` for an id the catalog does not
    /// know. Never a guess: an uncatalogued id has no size, and callers must treat `nil` as
    /// "unknown" rather than substituting a number.
    static func downloadBytes(for id: LocalModelID) -> Int64? {
        entry(for: id)?.snapshot.totalBytes
    }

    /// Every catalogued id, as raw strings.
    static var catalogedModelIDs: Set<String> { Set(entries.map(\.id.rawValue)) }

    /// A descriptor for a model this build has never heard of — a user-typed id, or a catalog entry
    /// retired after the user downloaded it (Gemma 2 2B is the live example).
    ///
    /// Deliberately conservative and never inventive: MLX runtime (the only runtime that could have
    /// produced an existing installation), the id as its own display name, `.text` alone, and the
    /// context window `LocalModelBudget` already applies to unknown ids. No capability, size or
    /// licence is guessed. (A vision checkpoint still loads through the vision factory: that reads
    /// `visionCapableModelIDs`, not this descriptor. The `.vision` claim it used to carry waits for
    /// device evidence, as every MLX badge does since Plan MQ P0.)
    static func compatibilityDescriptor(forLegacyMLXModelID rawID: String) -> LocalModelDescriptor {
        let capabilities: Set<LocalModelCapability> = [.text]
        return LocalModelDescriptor(
            id: LocalModelID(rawID),
            displayName: rawID,
            runtime: .mlx,
            repositoryID: rawID,
            revision: LocalModelDescriptor.floatingRevision,
            files: [],
            quantization: nil,
            capabilities: capabilities,
            contextLength: LocalModelBudget.contextWindow(for: rawID),
            estimatedWeightsBytes: 0,
            estimatedWorkingBytes: MemoryHeadroom.workingOverheadBytes,
            minimumHeadroomBytes: 0,
            license: .unverified)
    }

    /// Resolve a saved MLX model string to a descriptor: the bundled entry when it is catalogued,
    /// a compatibility descriptor otherwise. Never fails — no saved configuration may become
    /// invalid because of this plan.
    static func resolveDescriptor(forLegacyMLXModelID rawID: String) -> LocalModelDescriptor {
        descriptor(for: LocalModelID(rawID)) ?? compatibilityDescriptor(forLegacyMLXModelID: rawID)
    }

    // MARK: - Size formatting

    /// The one way a *download or storage* size is written for a person, in decimal gigabytes —
    /// the same units the model host quotes and iOS reports free space in, so the number in the
    /// picker is the number the user sees their disk lose.
    ///
    /// (Memory is a different fact and stays in binary units: `LocalModelPresentation.formatBytes`
    /// draws working-set and headroom figures, which are counted the way the allocator counts.)
    ///
    /// The rule, in full: one decimal place from 1 GB up ("4.5 GB"), two below it so a small model
    /// is not rounded into "0.3 GB" ("0.29 GB"), and whole decimal megabytes under 100 MB. Zero or
    /// negative bytes are not silently drawn as "0.0 GB" — an absent measurement says so.
    static func formattedDownloadSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return String(localized: "Unknown size") }
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 0.995 { return String(format: "%.1f GB", gb) }
        if gb >= 0.0995 { return String(format: "%.2f GB", gb) }
        return String(format: "%.0f MB", Double(bytes) / 1_000_000)
    }
}
