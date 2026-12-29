import Foundation

/// Backend-neutral identity and request/response shapes for on-device inference
/// (docs/plans/DZ-local-gguf-and-durable-agent-runtime.md, "Core data contracts").
///
/// Nothing here imports MLX, llama, Metal or UIKit: the whole file is pure Swift so the seam can be
/// exercised headlessly. The MLX runtime keeps living in `LocalLLMService`; `MLXLocalInferenceBackend`
/// is what adapts it to these shapes.

// MARK: - Runtime and model identity

/// Which native runtime executes a model. A model's identity is separate from the engine that runs
/// it, so an id never has to change when a second runtime appears.
enum LocalModelRuntime: String, Codable, Sendable, CaseIterable {
    case mlx
    case llamaCpp
}

/// App-owned stable model identity. Stable across display-name and repository-URL changes — the
/// thing saved configurations and installed-model directories are keyed by.
///
/// For every model that exists today the raw value *is* the hub repository id
/// (`mlx-community/gemma-4-e2b-it-4bit`). That is deliberate: it makes the legacy migration a
/// no-op rename and keeps pre-DZ saved configurations decodable without a lookup table.
struct LocalModelID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    let rawValue: String

    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }

    var description: String { rawValue }

    /// Encoded as a bare string, not as `{"rawValue": …}` — the manifest is meant to stay readable
    /// and a future hand-authored catalog entry should not need the wrapper object.
    init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// Directory-safe rendering of the id, for `installed/<percent-encoded stable model ID>/`.
    ///
    /// Percent-encodes everything outside an explicit allowlist, so `/` (every hub id has one)
    /// can never introduce a path component and `.`/`..` can never name a parent. Reversible via
    /// `init(storageComponent:)`, which is what makes a directory scan able to recover the id.
    var storageComponent: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_")
        return rawValue.addingPercentEncoding(withAllowedCharacters: allowed) ?? rawValue
    }

    /// Recover an id from a `storageComponent`. Returns nil when the component is not decodable,
    /// which is how a foreign directory under `installed/` is ignored rather than guessed at.
    init?(storageComponent: String) {
        guard let decoded = storageComponent.removingPercentEncoding, !decoded.isEmpty else { return nil }
        self.init(rawValue: decoded)
    }
}

/// What a model can factually do. Never inferred from a name (invariant: "A model is never
/// inferred to be vision-capable from its name") — every value is asserted by the bundled catalog
/// or by a load that actually succeeded.
enum LocalModelCapability: String, Codable, Sendable, CaseIterable {
    case text
    case vision
    case toolFriendly
}

/// License facts shown before installation.
///
/// PR1 ships `.unverified` for every entry: the MLX models in the catalog are already installable
/// today with no acceptance step, and inventing a license name for them would be asserting
/// something nobody checked. Curated per-model license text arrives with the catalog work.
struct LocalModelLicenseSummary: Codable, Hashable, Sendable {
    let displayName: String
    let summary: String
    /// Whether installation must record an explicit acceptance before the files are usable.
    let requiresAcceptance: Bool
    /// Revision of the license text this summary describes; `nil` when unverified.
    let revision: String?

    static let unverified = LocalModelLicenseSummary(
        displayName: "See the model card",
        summary: "License terms are published on the model's repository page and have not been "
            + "summarized in the app yet.",
        requiresAcceptance: false,
        revision: nil)
}

/// One file belonging to a model, identified precisely enough to be re-fetched and verified.
struct LocalModelFile: Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable {
        case weights, projector, tokenizer, config, auxiliary
    }

    let relativePath: String
    let byteCount: Int64
    /// Lowercase hex SHA-256. Empty only for a legacy MLX installation discovered on disk, whose
    /// files were fetched before per-file digests were recorded — see `LocalModelRepository`.
    let sha256: String
    let role: Role

    /// A file whose digest was never recorded. Such a file can be *reported*, but it can never
    /// satisfy the integrity check a fresh download must pass.
    var hasVerifiedDigest: Bool { !sha256.isEmpty }
}

/// A model's identity plus everything needed to decide whether it can run here — separate from the
/// question of whether its files are currently on disk (that is `InstalledLocalModel`).
struct LocalModelDescriptor: Codable, Hashable, Sendable {
    let id: LocalModelID
    let displayName: String
    let runtime: LocalModelRuntime
    let repositoryID: String
    /// Exact immutable revision. `LocalModelDescriptor.floatingRevision` marks a legacy MLX entry
    /// that was fetched before revisions were pinned; it is never valid for a *new* download.
    let revision: String
    let files: [LocalModelFile]
    let quantization: String?
    let capabilities: Set<LocalModelCapability>
    let contextLength: Int
    let estimatedWeightsBytes: Int64
    let estimatedWorkingBytes: Int64
    let minimumHeadroomBytes: Int64
    let license: LocalModelLicenseSummary

    /// Sentinel revision for a model whose exact revision is unknown because it predates pinning.
    /// Named rather than blank so "we never knew" is distinguishable from "the field is missing".
    static let floatingRevision = "unpinned-legacy"

    var isRevisionPinned: Bool { revision != Self.floatingRevision && !revision.isEmpty }

    var supportsVision: Bool { capabilities.contains(.vision) }
    var supportsTools: Bool { capabilities.contains(.toolFriendly) }

    /// The separate vision file a GGUF model lists (its mmproj, Plan PG P3).
    var visionFile: LocalModelFile? {
        runtime == .llamaCpp ? files.first { $0.role == .projector } : nil
    }

    /// The vision file this descriptor lists and `installation` has not got, when it can simply be
    /// added: the same model at the same revision, with the very weights the file was made for.
    func visionFile(missingFrom installation: InstalledLocalModel) -> LocalModelFile? {
        guard installation.id == id, installation.runtime == runtime, installation.visionFile == nil,
              isRevisionPinned, installation.descriptor.revision == revision,
              files.filter({ $0.role == .weights }).allSatisfy(installation.validatedFiles.contains) else { return nil }
        return visionFile
    }

    // MARK: Legacy-safe decoding
    //
    // Every field added after PR1 must be optional here, decoded with a default, exactly as
    // `ModelConfig.supportsVision` is. A record written by a newer build and read by an older one
    // keeps decoding; a record written by an older build and read by a newer one gets the default
    // rather than failing the whole installation.
    private enum CodingKeys: String, CodingKey {
        case id, displayName, runtime, repositoryID, revision, files, quantization
        case capabilities, contextLength
        case estimatedWeightsBytes, estimatedWorkingBytes, minimumHeadroomBytes, license
    }

    init(id: LocalModelID,
         displayName: String,
         runtime: LocalModelRuntime,
         repositoryID: String,
         revision: String,
         files: [LocalModelFile] = [],
         quantization: String? = nil,
         capabilities: Set<LocalModelCapability>,
         contextLength: Int,
         estimatedWeightsBytes: Int64,
         estimatedWorkingBytes: Int64,
         minimumHeadroomBytes: Int64,
         license: LocalModelLicenseSummary = .unverified) {
        self.id = id
        self.displayName = displayName
        self.runtime = runtime
        self.repositoryID = repositoryID
        self.revision = revision
        self.files = files
        self.quantization = quantization
        self.capabilities = capabilities
        self.contextLength = contextLength
        self.estimatedWeightsBytes = estimatedWeightsBytes
        self.estimatedWorkingBytes = estimatedWorkingBytes
        self.minimumHeadroomBytes = minimumHeadroomBytes
        self.license = license
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(LocalModelID.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        // An unknown runtime string from a newer build decodes as MLX rather than failing: MLX is
        // the runtime that has always existed, so it is the safe reading of "I don't know this".
        runtime = (try? c.decode(LocalModelRuntime.self, forKey: .runtime)) ?? .mlx
        repositoryID = try c.decode(String.self, forKey: .repositoryID)
        revision = (try? c.decode(String.self, forKey: .revision)) ?? Self.floatingRevision
        files = (try? c.decode([FailableDecodable<LocalModelFile>].self, forKey: .files))?
            .compactMap(\.value) ?? []
        quantization = try? c.decode(String.self, forKey: .quantization)
        // Unknown capability strings are dropped, not fatal — a newer build's `.audio` must not
        // make this record undecodable, and silently *keeping* it would claim a capability this
        // build cannot honour.
        let rawCapabilities = (try? c.decode([String].self, forKey: .capabilities)) ?? []
        capabilities = Set(rawCapabilities.compactMap(LocalModelCapability.init(rawValue:)))
        contextLength = (try? c.decode(Int.self, forKey: .contextLength)) ?? 0
        estimatedWeightsBytes = (try? c.decode(Int64.self, forKey: .estimatedWeightsBytes)) ?? 0
        estimatedWorkingBytes = (try? c.decode(Int64.self, forKey: .estimatedWorkingBytes)) ?? 0
        minimumHeadroomBytes = (try? c.decode(Int64.self, forKey: .minimumHeadroomBytes)) ?? 0
        license = (try? c.decode(LocalModelLicenseSummary.self, forKey: .license)) ?? .unverified
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(runtime, forKey: .runtime)
        try c.encode(repositoryID, forKey: .repositoryID)
        try c.encode(revision, forKey: .revision)
        try c.encode(files, forKey: .files)
        try c.encodeIfPresent(quantization, forKey: .quantization)
        // Sorted so an encode is byte-stable: a `Set` has no order, and an unstable manifest makes
        // the migration's read-back comparison meaningless.
        try c.encode(capabilities.map(\.rawValue).sorted(), forKey: .capabilities)
        try c.encode(contextLength, forKey: .contextLength)
        try c.encode(estimatedWeightsBytes, forKey: .estimatedWeightsBytes)
        try c.encode(estimatedWorkingBytes, forKey: .estimatedWorkingBytes)
        try c.encode(minimumHeadroomBytes, forKey: .minimumHeadroomBytes)
        try c.encode(license, forKey: .license)
    }
}

// MARK: - Descriptor validation

/// Why a descriptor cannot be trusted. Typed rather than a string so the importer (later phase)
/// and the migration can both act on the specific fault.
enum LocalModelDescriptorFault: Equatable, Sendable {
    case emptyID
    case emptyRepositoryID
    case unpinnedRevision
    case emptyRelativePath
    case absoluteRelativePath(String)
    case escapingRelativePath(String)
    case duplicateRelativePath(String)
    case nonPositiveByteCount(String)
    case missingDigest(String)
    case noTextCapability
}

extension LocalModelDescriptor {
    /// Faults that make this descriptor unfit to *install from*. Empty means installable.
    ///
    /// Deliberately not called from the legacy migration: a model already on disk is not made safe
    /// or unsafe by this check, and refusing to record it would lose the user's existing install.
    /// It is the gate for anything that fetches files.
    func installationFaults() -> [LocalModelDescriptorFault] {
        var faults: [LocalModelDescriptorFault] = []
        if id.rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { faults.append(.emptyID) }
        if repositoryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            faults.append(.emptyRepositoryID)
        }
        if !isRevisionPinned { faults.append(.unpinnedRevision) }
        if !capabilities.contains(.text) { faults.append(.noTextCapability) }

        var seen = Set<String>()
        for file in files {
            switch LocalModelPath.normalize(file.relativePath) {
            case .empty:
                faults.append(.emptyRelativePath)
            case .absolute:
                faults.append(.absoluteRelativePath(file.relativePath))
            case .escaping:
                faults.append(.escapingRelativePath(file.relativePath))
            case .contained(let normalized):
                if !seen.insert(normalized).inserted {
                    faults.append(.duplicateRelativePath(normalized))
                }
            }
            if file.byteCount <= 0 { faults.append(.nonPositiveByteCount(file.relativePath)) }
            if !file.hasVerifiedDigest { faults.append(.missingDigest(file.relativePath)) }
        }
        return faults
    }
}

/// Relative-path containment for model files. Pure, and the single place the rule lives.
///
/// The rule is structural rather than filesystem-based on purpose: it must reject a traversal in a
/// download *plan*, long before anything exists on disk to resolve symlinks against.
enum LocalModelPath {
    enum Normalization: Equatable {
        case empty
        case absolute
        /// Leaves the model's root once components are resolved (`..`, or an encoded form of it).
        case escaping
        case contained(String)
    }

    static func normalize(_ path: String) -> Normalization {
        // Decode first: `%2e%2e/weights` is a traversal that a naive component scan misses.
        let decoded = path.removingPercentEncoding ?? path
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { return .absolute }
        // A backslash is a separator on some producers and a literal here; treating it as a
        // separator is the conservative reading.
        let components = trimmed
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        var stack: [String] = []
        for component in components {
            if component == "." { continue }
            if component == ".." {
                if stack.isEmpty { return .escaping }
                stack.removeLast()
                continue
            }
            stack.append(component)
        }
        guard !stack.isEmpty else { return .empty }
        return .contained(stack.joined(separator: "/"))
    }

    /// Resolve a relative path beneath `root`, or nil when it would not stay there.
    static func resolve(_ path: String, under root: URL) -> URL? {
        guard case .contained(let normalized) = normalize(path) else { return nil }
        let candidate = root.appendingPathComponent(normalized)
        // Belt and braces against a normalization the string pass didn't anticipate: compare the
        // standardized paths, which is what the filesystem will actually use.
        let rootPath = root.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        guard candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") else { return nil }
        return candidate
    }
}

// MARK: - Installation record

/// A model whose files are present and usable, as recorded in `installation.json`.
///
/// `storage` is what lets PR1 record existing MLX installs without touching a byte of them: a
/// migrated model is `.legacyHubSnapshot`, still living in the hub's `models--org--name` layout.
struct InstalledLocalModel: Codable, Hashable, Sendable {
    /// Where this installation's files actually live.
    enum Storage: Codable, Hashable, Sendable {
        /// swift-huggingface's Python-compatible cache layout, directly under `LocalModels/`.
        /// Discovered, never moved.
        case legacyHubSnapshot(directoryName: String)
        /// `LocalModels/installed/<storageComponent>/`, owned by this app.
        case managed(directoryName: String)

        var directoryName: String {
            switch self {
            case .legacyHubSnapshot(let name), .managed(let name): return name
            }
        }

        var isLegacy: Bool {
            if case .legacyHubSnapshot = self { return true }
            return false
        }
    }

    /// Bumped when the manifest's *meaning* changes, not when a field is added — an added field is
    /// handled by the optional-decode rule above.
    static let currentManifestVersion = 1

    var manifestVersion: Int
    var descriptor: LocalModelDescriptor
    var storage: Storage
    var installedAt: Date
    /// Files this installation validated at install time. Empty for a legacy discovery, which
    /// validated nothing because nothing recorded digests when it was fetched.
    var validatedFiles: [LocalModelFile]
    /// License revision the user accepted, when acceptance was required.
    var acceptedLicenseRevision: String?
    /// Framework build id of the last *successful* load. Diagnostics only; never gates a load.
    var lastLoadedFrameworkBuild: String?

    var id: LocalModelID { descriptor.id }
    var runtime: LocalModelRuntime { descriptor.runtime }

    /// The separate vision file this GGUF installation holds (its mmproj, Plan PG P3), or nil: a model
    /// without one answers over text only. From the files that were checked when installed, never the
    /// catalogue's list, which can name a file this phone has not got.
    var visionFile: LocalModelFile? {
        guard runtime == .llamaCpp else { return nil }
        return validatedFiles.first { $0.role == .projector }
    }

    init(descriptor: LocalModelDescriptor,
         storage: Storage,
         installedAt: Date,
         validatedFiles: [LocalModelFile] = [],
         acceptedLicenseRevision: String? = nil,
         lastLoadedFrameworkBuild: String? = nil,
         manifestVersion: Int = InstalledLocalModel.currentManifestVersion) {
        self.manifestVersion = manifestVersion
        self.descriptor = descriptor
        self.storage = storage
        self.installedAt = installedAt
        self.validatedFiles = validatedFiles
        self.acceptedLicenseRevision = acceptedLicenseRevision
        self.lastLoadedFrameworkBuild = lastLoadedFrameworkBuild
    }

    private enum CodingKeys: String, CodingKey {
        case manifestVersion, descriptor, storage, installedAt, validatedFiles
        case acceptedLicenseRevision, lastLoadedFrameworkBuild
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        manifestVersion = (try? c.decode(Int.self, forKey: .manifestVersion)) ?? 1
        descriptor = try c.decode(LocalModelDescriptor.self, forKey: .descriptor)
        storage = try c.decode(Storage.self, forKey: .storage)
        installedAt = (try? c.decode(Date.self, forKey: .installedAt)) ?? Date(timeIntervalSince1970: 0)
        validatedFiles = (try? c.decode([FailableDecodable<LocalModelFile>].self, forKey: .validatedFiles))?
            .compactMap(\.value) ?? []
        acceptedLicenseRevision = try? c.decode(String.self, forKey: .acceptedLicenseRevision)
        lastLoadedFrameworkBuild = try? c.decode(String.self, forKey: .lastLoadedFrameworkBuild)
    }
}

// MARK: - Generation shapes

/// One conversation turn, backend-neutral. Deliberately not the tuple the MLX path uses: the tuple
/// has no system role, and a seam that cannot carry a system turn forces every backend to invent
/// its own merge rule.
struct LocalChatMessage: Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable { case system, user, assistant }

    let role: Role
    let content: String

    init(role: Role, content: String) {
        self.role = role
        self.content = content
    }

    static func system(_ content: String) -> LocalChatMessage { .init(role: .system, content: content) }
    static func user(_ content: String) -> LocalChatMessage { .init(role: .user, content: content) }
    static func assistant(_ content: String) -> LocalChatMessage { .init(role: .assistant, content: content) }
}

/// An image for a multimodal turn. Encoded bytes, not a decoded surface: decoding is the backend's
/// business and a `CIImage` is not `Sendable`.
struct LocalImageInput: Hashable, Sendable {
    let data: Data

    init(data: Data) { self.data = data }
}

/// App-owned sampling defaults. Per-model overrides belong in the catalog entry's `sampling`
/// (`LocalModelSampling`, Plan MQ H1), never in a filename heuristic. A member left nil takes the
/// runtime's own default (MLX: top-k and min-p off, no penalty; GGUF: `LlamaSamplerOptions`).
struct LocalSamplingConfiguration: Codable, Hashable, Sendable {
    var temperature: Float
    var topP: Float
    var topK: Int?
    var minP: Float?
    var repetitionPenalty: Float?
    /// MLX's presence penalty, and llama.cpp's `penalty_present` on GGUF (over its penalty window).
    var presencePenalty: Float?
    /// Fixed seed for deterministic tests. `nil` in production.
    var seed: UInt64?

    init(temperature: Float = 0.7,
         topP: Float = 0.9,
         topK: Int? = nil,
         minP: Float? = nil,
         repetitionPenalty: Float? = nil,
         presencePenalty: Float? = nil,
         seed: UInt64? = nil) {
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.minP = minP
        self.repetitionPenalty = repetitionPenalty
        self.presencePenalty = presencePenalty
        self.seed = seed
    }

    static let conservative = LocalSamplingConfiguration()
}

/// One generation, as handed to a backend.
///
/// **Output contract.** `generate` returns an `AsyncThrowingStream<String, Error>` whose
/// *concatenation is the authoritative assistant text* — the text the tool parser and the
/// conversation store consume. `previewSink` is the separate, lossy, UI-only channel: it receives
/// chunks as the runtime produces them and may legitimately differ from the authoritative text
/// (the MLX reasoning path already filters `<think>` out of the preview and strips it from the
/// return value by different routes). Keeping them apart is what lets the MLX adapter be a pure
/// wrapper instead of a rewrite of behaviour that already ships.
struct LocalGenerationRequest: @unchecked Sendable {
    let messages: [LocalChatMessage]
    let images: [LocalImageInput]
    let maxOutputTokens: Int
    let sampling: LocalSamplingConfiguration
    let stopSequences: [String]
    let previewSink: ((String) -> Void)?
    /// Plan MQ P1: a native tool turn — the call-and-result transcript in template roles and the
    /// tools for the model's own chat template. Nil on every other turn. Both runtimes render it
    /// (GGUF through llama.cpp's `common/chat` since P2); a GGUF model whose templates `common/chat`
    /// cannot read generates from `messages` with the Hermes instruction instead.
    let toolTurn: LocalToolTurn?

    init(messages: [LocalChatMessage],
         images: [LocalImageInput] = [],
         maxOutputTokens: Int,
         sampling: LocalSamplingConfiguration = .conservative,
         stopSequences: [String] = [],
         previewSink: ((String) -> Void)? = nil,
         toolTurn: LocalToolTurn? = nil) {
        self.messages = messages
        self.images = images
        self.maxOutputTokens = maxOutputTokens
        self.sampling = sampling
        self.stopSequences = stopSequences
        self.previewSink = previewSink
        self.toolTurn = toolTurn
    }
}

/// Where `previewSink` is called: **on the main thread, in order.** Its callers rely on it —
/// `AppState`'s streamed reply asserts the main actor (`MainActor.assumeIsolated`), and
/// `LLMService`'s preview filter and claim gate are unguarded state read again on the main actor
/// when the turn flushes them.
///
/// Backends do not all send from the main thread. The llama.cpp loop runs off its actor, and
/// `LocalLLMService`'s Gemma 4 and vision paths drain tokens inside `container.perform`, off the
/// main actor too. Builds 821 and 846 trapped in `assumeIsolated` when the GGUF loop called the
/// sink from its own task, before the backend wrapped it with `onMain(_:)`. So `LLMService` also
/// wraps every sink it hands to a local backend with one `Serial` per turn, whichever backend
/// answers.
enum LocalPreviewDelivery {
    /// The sink, called asynchronously on the main queue. Always asynchronous, so chunks keep their
    /// order whichever thread sends them.
    ///
    /// Each chunk is a block on the main queue, so it has run before anything put on the main
    /// queue after it. Main-actor code that waits for the generation to end comes back that way
    /// (the main actor runs on the main queue) when its `await` leaves the main actor and returns:
    /// reading a backend's `AsyncThrowingStream` to its end does, and so does a call into another
    /// actor. That is how `LLMService.sendLocal` waits, so every chunk has run when it flushes the
    /// tail and returns.
    ///
    /// It is not true of every `await`. One that finds the work already finished can carry on
    /// without leaving the main actor (`Task.value` on a task that is done), and the main queue
    /// gets no turn: every chunk can still be queued on the next line. Code that waits that way
    /// has to let the main queue run once before it reads what the sink wrote.
    static func onMain(_ sink: @escaping (String) -> Void) -> (String) -> Void {
        { chunk in DispatchQueue.main.async { sink(chunk) } }
    }

    /// Runs work on the main thread in the order it was handed over, from any thread.
    ///
    /// Work handed over on the main thread runs at once when nothing handed over earlier is still
    /// queued. Otherwise it goes on the main queue behind the earlier work. A sink called on the
    /// main thread therefore behaves as it always did (inline), and a sink called from a backend's
    /// own thread is queued in order. Queuing on-main work as well would put it behind the
    /// main-actor code waiting on the same generation, and that code flushes the preview's tail.
    /// Always queuing would deliver the tail before the chunks that precede it.
    ///
    /// It counts only work handed to it. A chunk that `onMain` queued in front of it (the llama.cpp
    /// backend wraps the sink it is given) is not counted until its block runs, so `run` on the
    /// main thread does not wait behind one. The tail still follows those chunks because
    /// `sendLocal` reaches its flush through the stream's `await` (see `onMain`).
    final class Serial: @unchecked Sendable {
        private let lock = NSLock()
        /// Work queued on the main queue and not yet started.
        private var queued = 0

        init() {}

        func run(_ work: @escaping () -> Void) {
            let inline: Bool = lock.withLock {
                guard Thread.isMainThread, queued == 0 else {
                    queued += 1
                    return false
                }
                return true
            }
            if inline {
                work()
                return
            }
            DispatchQueue.main.async {
                self.lock.withLock { self.queued -= 1 }
                work()
            }
        }

        /// `sink`, delivered through `run(_:)`.
        func deliver(_ sink: @escaping (String) -> Void) -> (String) -> Void {
            { chunk in self.run { sink(chunk) } }
        }
    }
}

// MARK: - Tool calls (Plan MQ P1)

/// A tool call the runtime's own parser read out of the generation (mlx-swift-lm's `.toolCall`
/// event), carried structurally rather than as text. Arguments are canonical JSON (sorted keys) so
/// the event is `Sendable` and compares by value; they are never logged.
struct LocalToolCallEvent: Hashable, Sendable {
    let name: String
    let argumentsJSON: String

    init(name: String, argumentsJSON: String) {
        self.name = name
        self.argumentsJSON = argumentsJSON
    }

    init(name: String, arguments: [String: Any]) {
        self.name = name
        self.argumentsJSON = AttemptToolLedger.canonicalArguments(arguments)
    }

    /// The arguments as the router takes them. An unparseable payload reads as no arguments: the
    /// tool's own validation then names what is missing.
    var arguments: [String: Any] {
        guard let data = argumentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    /// The call as the text path's parser would have read it.
    var invocation: LocalOutputPolicy.Invocation {
        LocalOutputPolicy.Invocation(name: name, arguments: arguments)
    }
}

/// What one generation produced: the text (authoritative, as before) and, separately, any calls
/// the runtime's parser took out of the stream.
enum LocalGenerationEvent: Sendable {
    case text(String)
    case toolCall(LocalToolCallEvent)
    /// What the runtime sent of a native tool turn's tools (`LocalToolFit`), so the dispatcher
    /// refuses a call to a tool the fit dropped. Only on a tool turn.
    case toolFit(LocalToolFit.Report)
    /// The runtime's own counts and timings for the generation (Plan MQ P2): what the qualification
    /// record reads time to first token and decode rate from, on either runtime.
    case stats(LocalGenerationStats)
}

/// A native tool turn for the runtime to render (Plan MQ P1).
struct LocalToolTurn: @unchecked Sendable {
    /// Earlier turns, which the runtime may trim oldest first to fit the budget.
    let history: [LocalToolLoop.Message]
    /// This turn: the user's message, then each call and its result. Never trimmed.
    let turn: [LocalToolLoop.Message]
    /// `OnDeviceToolSchema.localToolSpec` per tool, **in priority order** (highest first: the
    /// order `LocalNativeToolPolicy.nativeToolNames` returns); empty when tools are withheld for
    /// this pass. When they don't fit the budget the runtime drops from the end (`LocalToolFit`).
    let tools: [[String: Any]]
    /// The same tools with compact definitions (`OnDeviceToolSchema.Limits.compact`), same order
    /// and count; the runtime's fallback when `tools` don't fit. Empty: no compact form (the fit
    /// then uses `tools` for both).
    var compactTools: [[String: Any]] = []
    /// Ask the template for no thinking (`enable_thinking: false`) where it reads the flag.
    let thinkingOff: Bool
    /// Today's Hermes instruction (`LLMService.localToolInstructions`), appended to the system
    /// prompt when the runtime inferred no tool-call format for the model, or its template could
    /// not render the tools: then the calls come back as `<tool_call>` text instead.
    let fallbackInstructions: String
    /// The context window this turn is budgeted with (`LocalModelBudget.toolTurnContextWindow`),
    /// or nil for the model's ordinary window. Set only on a native tool turn.
    var contextWindow: Int? = nil

    init(history: [LocalToolLoop.Message], turn: [LocalToolLoop.Message], tools: [[String: Any]],
         compactTools: [[String: Any]] = [], thinkingOff: Bool, fallbackInstructions: String,
         contextWindow: Int? = nil) {
        self.history = history
        self.turn = turn
        self.tools = tools
        self.compactTools = compactTools.count == tools.count ? compactTools : []
        self.thinkingOff = thinkingOff
        self.fallbackInstructions = fallbackInstructions
        self.contextWindow = contextWindow
    }

    /// The offered tools' names, in priority order.
    var toolNames: [String] { tools.compactMap(LocalToolFit.name(of:)) }

    /// The first `kept` tools at `detail` (the fit keeps a priority prefix), in the fixed render
    /// order (`FieldAssistLocalToolSet.renderOrder`, Plan MQ): what both runtimes hand the template,
    /// so the same tools render the same way whatever order the turn offered them in.
    func specs(kept: Int, detail: LocalToolFit.Detail) -> [[String: Any]] {
        let source = detail == .compact && !compactTools.isEmpty ? compactTools : tools
        return Self.inRenderOrder(Array(source.prefix(max(0, kept))))
    }

    /// `specs` sorted by name into `FieldAssistLocalToolSet.renderOrder`; a spec without a name
    /// keeps its place after the named ones.
    static func inRenderOrder(_ specs: [[String: Any]]) -> [[String: Any]] {
        let names = specs.map { LocalToolFit.name(of: $0) ?? "" }
        let order = FieldAssistLocalToolSet.renderOrder(names.filter { !$0.isEmpty })
        var remaining = Array(zip(names, specs))
        var sorted: [[String: Any]] = []
        for name in order {
            guard let index = remaining.firstIndex(where: { $0.0 == name }) else { continue }
            sorted.append(remaining.remove(at: index).1)
        }
        return sorted + remaining.map(\.1)
    }

    /// This turn with only the first `kept` tools at `detail`, and `history` in place of its own.
    func fitted(kept: Int, detail: LocalToolFit.Detail, history: [LocalToolLoop.Message]) -> LocalToolTurn {
        LocalToolTurn(history: history, turn: turn, tools: specs(kept: kept, detail: detail),
                      thinkingOff: thinkingOff, fallbackInstructions: fallbackInstructions,
                      contextWindow: contextWindow)
    }
}

extension LocalToolTurn {
    /// The tool turn for one pass of `LocalToolLoop` over `history`: the turn's own messages are
    /// whatever the pass carries beyond the earlier history, the tools are withheld when the loop
    /// withholds them, and thinking is off. `LLMService.sendLocalNative` and the device
    /// qualification app (Plan MQ P3) both build a pass here, so a phone run renders what a turn
    /// renders.
    ///
    /// `toolSpecs` and `compactToolSpecs` are in priority order (highest first), so the runtime's
    /// fit drops the least important tool first; `contextWindow` is the turn's
    /// `LocalModelBudget.toolTurnContextWindow`.
    static func forLoopPass(history earlier: [LocalToolLoop.Message],
                            request: LocalToolLoop.GenerationRequest,
                            toolSpecs: [[String: Any]],
                            compactToolSpecs: [[String: Any]] = [],
                            fallbackInstructions: String,
                            contextWindow: Int? = nil) -> LocalToolTurn {
        LocalToolTurn(history: earlier,
                      turn: Array(request.messages.dropFirst(earlier.count)),
                      tools: request.toolsOffered ? toolSpecs : [],
                      compactTools: request.toolsOffered ? compactToolSpecs : [],
                      thinkingOff: true,
                      fallbackInstructions: fallbackInstructions,
                      contextWindow: contextWindow)
    }
}

/// What the runtime reported about one generation (Plan MQ P3): its own token counts and timings,
/// and the cap it ran under. Counts only. The device qualification app records time to first token
/// and decode rate from it, and the graders read two faults from it: a reply of zero tokens (almost
/// always a prompt-format fault, not a model answer) and a reply that stopped at the cap (cut).
/// Where a generation's prompt was read from (Plan MQ): from the first token, from a KV-cache
/// prefix the runtime kept (GGUF's trim, H3), or from a state snapshot it restored (GGUF, a cache
/// that cannot be cut back: Qwen 3.5). MLX always reads from the start.
enum LocalPromptSource: String, Codable, Sendable, CaseIterable {
    case fromStart, trimmedPrefix, restoredSnapshot
}

struct LocalGenerationStats: Equatable, Sendable {
    /// Tokens in the prompt the runtime prefilled.
    let promptTokens: Int
    /// Tokens generated, reasoning included.
    let generatedTokens: Int
    /// Seconds spent reading the prompt: the time to the first generated token.
    let promptSeconds: Double
    /// Seconds spent generating.
    let generateSeconds: Double
    /// The most tokens this generation could produce (`GenerateParameters.maxTokens`).
    let tokenCap: Int?
    /// The runtime's own report that it stopped at the cap.
    let stoppedAtCap: Bool

    /// Where the prompt was read from, and how many of its tokens that saved (Plan MQ).
    var promptSource: LocalPromptSource = .fromStart
    var reusedPromptTokens = 0
    /// Tokens the turn's photos took, and the seconds their encoder ran (GGUF, Plan PG P3); nil with none.
    var photoTokens: Int?
    var photoSeconds: Double?
    /// Bytes of a prefix snapshot this generation saved, when it saved one (GGUF, Plan MQ).
    var snapshotBytes: Int?

    init(promptTokens: Int, generatedTokens: Int, promptSeconds: Double, generateSeconds: Double,
         tokenCap: Int?, stoppedAtCap: Bool, promptSource: LocalPromptSource = .fromStart,
         reusedPromptTokens: Int = 0, snapshotBytes: Int? = nil) {
        self.promptTokens = promptTokens
        self.generatedTokens = generatedTokens
        self.promptSeconds = promptSeconds
        self.generateSeconds = generateSeconds
        self.tokenCap = tokenCap
        self.stoppedAtCap = stoppedAtCap
        self.promptSource = promptSource
        self.reusedPromptTokens = reusedPromptTokens
        self.snapshotBytes = snapshotBytes
    }

    /// No token at all: the template ended the turn before the model said anything.
    var isZeroTokens: Bool { generatedTokens == 0 }

    /// The reply stopped exactly at the token cap, so its end is missing.
    var isCut: Bool {
        if stoppedAtCap { return true }
        guard let tokenCap, tokenCap > 0 else { return false }
        return generatedTokens >= tokenCap
    }

    /// Generated tokens a second, or nil when no time was measured.
    var decodeTokensPerSecond: Double? {
        generateSeconds > 0 ? Double(generatedTokens) / generateSeconds : nil
    }
}

/// How a model should be brought up. Every value is a *ceiling the caller already decided*; a
/// backend clamps further but never raises.
struct LocalLoadConfiguration: Hashable, Sendable {
    /// Context window to create, already clamped by descriptor policy and the memory budget.
    let contextLength: Int
    /// Maximum prompt tokens submitted in one decode call.
    let batchSize: Int
    /// The chunk the GGUF engine computes at once (llama.cpp's `n_ubatch`), at most `batchSize`.
    /// Nil keeps the engine's default (512). Set only by the device qualification app's
    /// `--gguf-batch` (Plan MQ), to compare prefill batches on a phone.
    let physicalBatchSize: Int?
    /// Whether the caller wants the multimodal path attached, when the model has one.
    let wantsVision: Bool
    /// Keep a GGUF model off the GPU (Plan PG P3), so it may run while the app is in the background,
    /// where iOS ends an app that uses Metal. Slower. MLX has no such mode and ignores it.
    let cpuOnly: Bool

    init(contextLength: Int, batchSize: Int = 512, physicalBatchSize: Int? = nil, wantsVision: Bool = false,
         cpuOnly: Bool = false) {
        self.cpuOnly = cpuOnly
        self.contextLength = contextLength
        self.batchSize = batchSize
        self.physicalBatchSize = physicalBatchSize
        self.wantsVision = wantsVision
    }
}

/// What a backend reports after a successful load. Capabilities here are *as loaded*, which is not
/// always what the descriptor claimed: the MLX path demotes a vision model to text when its weight
/// tree fails to map, and that demotion has to be visible to the vision guard.
struct LocalLoadedModel: Hashable, Sendable {
    let id: LocalModelID
    let runtime: LocalModelRuntime
    let contextLength: Int
    let capabilities: Set<LocalModelCapability>
    /// Loaded with nothing on the GPU, so it may run in the background (Plan PG P3).
    var runsOnCPU = false

    var supportsVision: Bool { capabilities.contains(.vision) }
}

// MARK: - Errors

/// Typed faults raised by the seam itself, as opposed to the runtime-specific errors a backend
/// wraps (`LocalLLMError` for MLX). Every case is actionable by the caller.
enum LocalInferenceError: LocalizedError, Equatable {
    /// No backend registered for the runtime the model declares.
    case noBackend(LocalModelRuntime)
    /// A load or generation was requested while another transition was still in flight.
    case transitionInProgress
    /// Generation requested with nothing resident.
    case notLoaded
    /// The resident model is not the one this request names.
    case wrongModelResident(expected: LocalModelID, resident: LocalModelID)
    /// Metal work is forbidden in the background; the caller should defer or use a cloud model.
    case backgrounded
    /// Images supplied to a runtime or model that cannot see.
    case visionNotAvailable
    /// The installation's manifest no longer describes what is on disk.
    case installationInvalid(LocalModelID)

    var errorDescription: String? {
        switch self {
        case .noBackend(let runtime):
            return String(localized: "No on-device runtime is available for \(runtime.rawValue) models.")
        case .transitionInProgress:
            return String(localized: "The on-device model is still loading or unloading. Try again in a moment.")
        case .notLoaded:
            return String(localized: "No local model is loaded. In Settings → Assistant → AI Models, edit or add a Local (On-Device MLX) model, then open Download & Manage Models.")
        case .wrongModelResident(let expected, let resident):
            return String(localized: "The on-device model \(resident.rawValue) is loaded, but this request needs \(expected.rawValue).")
        case .backgrounded:
            return String(localized: "On-device models can't run while the app is in the background. Switch to a cloud model for background tasks.")
        case .visionNotAvailable:
            return String(localized: "This on-device model can't look at images.")
        case .installationInvalid(let id):
            return String(localized: "The installed files for \(id.rawValue) are incomplete. Download the model again.")
        }
    }
}
