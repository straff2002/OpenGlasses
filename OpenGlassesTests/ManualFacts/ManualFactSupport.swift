import XCTest
@testable import OpenGlasses

/// What the manual fact tests share (Plan MV P0): the Lennox example vault's own files, and small
/// vaults with invented models.
enum ManualFactSupport {

    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // ManualFacts
        .deletingLastPathComponent()   // OpenGlassesTests
        .deletingLastPathComponent()   // repo root

    static let lennoxDirectory = repoRoot.appendingPathComponent("examples/vaults/lennox-slp99", isDirectory: true)

    /// The example vault's core files, in its manifest's order.
    static func lennoxFiles() throws -> [(filename: String, contents: String)] {
        let manifest = try JSONDecoder().decode(
            VaultManifest.self, from: Data(contentsOf: lennoxDirectory.appendingPathComponent("manifest.json")))
        return try manifest.files.map { file in
            (file, try String(contentsOf: lennoxDirectory.appendingPathComponent(file), encoding: .utf8))
        }
    }

    static func lennoxWords() throws -> VaultFactWords {
        try VaultFactWords.decode(
            Data(contentsOf: lennoxDirectory.appendingPathComponent(VaultFactWords.fileName))).get()
    }

    static func lennox() throws -> ManualFactSet {
        ManualFactSet(vaultName: "Lennox SLP99 Furnace Service", files: try lennoxFiles(), template: .hvacR,
                      vaultWords: try lennoxWords())
    }

    static func words(_ json: String) throws -> VaultFactWords {
        try VaultFactWords.decode(Data(json.utf8)).get()
    }

    /// Two invented models that share no series.
    static let inventedModels = """
    # Models

    ## QX4100A (QX-4100A)

    - An invented unit.

    ## ZT5200B (ZT-5200B)

    - Another.
    """

    /// The facts of `values.md`, beside the invented models.
    static func invented(_ values: String, words: String? = nil) throws -> ManualFactSet {
        let files: [(filename: String, contents: String)] = [("models.md", inventedModels), ("values.md", values)]
        return ManualFactSet(vaultName: "Invented", files: files, template: .hvacR,
                             vaultWords: try words.map { try Self.words($0) })
    }

    static func identity(_ stated: String, in index: VaultModelIndex) -> EquipmentIdentity {
        EquipmentRecognition.identity(stated: stated, resolution: EquipmentRecognition.resolve(stated: stated, index: index),
                                      source: .spoken)
    }

    static func lennoxIndex() throws -> VaultModelIndex {
        VaultModelIndex(vaultName: "Lennox SLP99 Furnace Service", files: try lennoxFiles())
    }

    static func lennoxUnit(_ stated: String) throws -> EquipmentIdentity {
        identity(stated, in: try lennoxIndex())
    }
}

extension ManualFact {
    /// "firing rate=low fire fuel=LP", for comparing in one go.
    var conditionText: String { conditions.map { "\($0.name)=\($0.value)" }.joined(separator: " ") }
}

extension FactScope {
    /// The reading of the part that names models, else "all", "unstated" or "unread".
    var summary: String {
        if isUnread { return "unread" }
        for part in parts {
            switch part.reading {
            case .only(let names): return "only " + names.joined(separator: ", ")
            case .allExcept(let names): return "all except " + names.joined(separator: ", ")
            case .unstated, .all, .unread: continue
            }
        }
        return parts.contains { $0.reading == .all } ? "all" : "unstated"
    }
}
