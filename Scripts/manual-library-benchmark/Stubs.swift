import Foundation

// Same core extractor/store/embedder sources as the app. Only preference access and telemetry
// are adapted. No manual text, titles, tables, query answers or original file paths are logged.
enum Config {
    static var contextualEmbeddingEnabled: Bool { false }
    static var fieldAssistContextualSearchEnabled: Bool { !CommandLine.arguments.contains("--standard") }
    static var fieldAssistManualSearchModel: ManualSearchModel { fieldAssistContextualSearchEnabled ? .smarter : .standard }
}
// The downloaded search-trained model needs a package this app doesn't link: never ready here.
enum ManualSearchModel: String { case standard, smarter, searchTrained }
enum SearchModelRuntime {
    static var ready: EmbeddingBackend? { nil }
    static func load() async -> Bool { false }
}
// `VaultModelIndex.swift` reads one helper of `EquipmentRecognition`. The same rule, copied, as in
// `Scripts/retrieval-eval/Stubs.swift`.
enum EquipmentRecognition {
    static func normalised(_ text: String) -> String {
        String(text.uppercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(Character.init))
    }
}
struct PrivacyToken { init(_ value: String) {} }
struct SafeErrorSummary { init(_ error: Error) {} }
enum PrivacyLog {
    enum Vision { case ocr }
    enum VisionEvent { case recognitionFailed }
    static func vision(_ source: Vision, _ event: VisionEvent, error: SafeErrorSummary) {}
    enum Store { case ragDocuments }
    enum Event { case opened, ingested, cleared, reembedded, openFailed, indexed, queryEmbedded, saveSkipped, saveFailed, dropped }
    enum Failure { case sqlite(code: Int32, extended: Int32) }
    static func store(_ store: Store, _ event: Event, count: Int? = nil, total: Int? = nil, characters: Int? = nil,
                      error: Failure? = nil, detail: PrivacyToken? = nil, durationMs: Int? = nil) {}
}
// `VaultModelIndex.swift` can be built from an installed vault; the benchmark has none.
struct VaultStore {
    struct Manifest { let name: String }
    let manifest: Manifest
    func readAll() -> [(filename: String, contents: String)] { [] }
}
enum VaultChains { static func isChainsFile(_ name: String) -> Bool { false } }
