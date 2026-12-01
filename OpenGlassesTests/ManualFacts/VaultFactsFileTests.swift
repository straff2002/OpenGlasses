import XCTest
@testable import OpenGlasses

/// Plan MV P1: the optional `facts` file, and everywhere a vault's manifest or files are copied.
final class VaultFactsFileTests: XCTestCase {

    private func manifest(_ facts: String?, files: String = #"["notes.md", "safety.md"]"#) throws -> VaultManifest {
        let key = facts.map { ", \"facts\": \($0)" } ?? ""
        return try JSONDecoder().decode(VaultManifest.self, from: Data("""
        {"id": "v", "name": "V", "version": "1", "files": \(files), "gating": {"iap": null}, "prompt_rules": []\(key)}
        """.utf8))
    }

    func testOnlyAPlainJSONFileOfTheVaultsOwnIsRead() throws {
        XCTAssertEqual(try manifest(#""facts.json""#).factsFile, "facts.json")
        XCTAssertEqual(try manifest(#""Words.JSON""#).factsFile, "Words.JSON")
        for value in [
            #""../facts.json""#, #""a/facts.json""#, #""/etc/facts.json""#, #""..\\facts.json""#, #"".facts.json""#,
            #""_facts.json""#, #""safety.md""#, #""manifest.json""#, #""Pack.json""#, #""table-checks.json""#, #""""#,
            "\"" + String(repeating: "a", count: 200) + ".json\"", "5", "null", #"["facts.json"]"#, "{}",
        ] {
            XCTAssertNil(try manifest(value).factsFile, value)
        }
        XCTAssertNil(try manifest(nil).factsFile)
    }

    /// The words never reach a prompt, and naming a core file there never takes it out of one.
    func testTheWordsAreNeverACoreFileAndACoreFileIsNeverTheWords() throws {
        let listed = #"["notes.md", "facts.json", "./Facts.json", "safety.md"]"#
        XCTAssertEqual(try manifest(#""facts.json""#, files: listed).files, ["notes.md", "safety.md"])
        XCTAssertEqual(try manifest(#""safety.md""#).files, ["notes.md", "safety.md"])
        XCTAssertEqual(try manifest(#""./safety.md""#).files, ["notes.md", "safety.md"])
        XCTAssertEqual(try manifest(nil, files: #"["notes.md", "facts.json"]"#).files, ["notes.md", "facts.json"],
                       "a manifest without the key is as it was")
        XCTAssertEqual(VaultManifest(id: "v", name: "V", version: "1", files: ["facts.json", "safety.md"],
                                     gating: .init(iap: nil), promptRules: [], facts: "facts.json").files, ["safety.md"])
    }

    func testAManifestWithoutTheKeyEncodesAsItDid() throws {
        let plain = String(decoding: try JSONEncoder().encode(try manifest(nil)), as: UTF8.self)
        XCTAssertFalse(plain.contains("facts"))
        let named = try JSONEncoder().encode(try manifest(#""facts.json""#))
        XCTAssertEqual(try JSONDecoder().decode(VaultManifest.self, from: named).factsFile, "facts.json")
    }

    @MainActor
    func testEveryCopyOfAManifestKeepsIt() throws {
        let original = try manifest(#""facts.json""#)
        XCTAssertEqual(original.withDocuments([], documentsDir: nil).facts, "facts.json")
        XCTAssertEqual(original.withFiles(["notes.md"]).facts, "facts.json")
        XCTAssertEqual(original.markingDocumentsNotIncluded().facts, "facts.json")
        XCTAssertEqual(VaultManualRemoval.reducedManifest(original, removing: "manual.pdf").facts, "facts.json")
    }

    // MARK: - A company layer

    /// The merged vault keeps the publisher's file name; the company's own is never put in its place.
    func testALayersManifestNeverReplacesThePublishersWords() throws {
        let publisher = try manifest(#""facts.json""#)
        for company in [#""facts.json""#, #""company.json""#, nil] as [String?] {
            let layer = try manifest(company, files: #"["site.md"]"#)
            XCTAssertEqual(try VaultLayerMerge.manifest(publisher: publisher, company: layer).get().facts, "facts.json")
        }
        let layer = try manifest(#""company.json""#, files: #"["site.md"]"#)
        XCTAssertNil(try VaultLayerMerge.manifest(publisher: try manifest(nil), company: layer).get().facts)
    }

    /// Two files of one name are read each from its own place, and a technician's copy never is.
    func testEachLayersWordsAreReadFromItsOwnFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VaultFacts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let publisher = root.appendingPathComponent("publisher"), company = root.appendingPathComponent("company")
        let overlay = root.appendingPathComponent("overlay")
        for (folder, text) in [(publisher, "publisher"), (company, "company"), (overlay, "technician")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appendingPathComponent("facts.json"))
        }
        let merged = try VaultLayerMerge.merge(publisher: .init(files: ["notes.md"]), company: .init(files: ["site.md"])).get()
        func store(_ facts: String?, _ layerFacts: String?) throws -> VaultStore {
            VaultStore(manifest: try manifest(facts), bundleRoot: publisher, overlayRoot: overlay,
                       companyLayer: .init(root: company, merged: merged, factsFile: layerFacts))
        }
        let both = try store(#""facts.json""#, "facts.json").factWordsData()
        XCTAssertEqual(both.vault, Data("publisher".utf8))
        XCTAssertEqual(both.company, Data("company".utf8))
        let one = try store(nil, "facts.json").factWordsData()
        XCTAssertNil(one.vault)
        XCTAssertEqual(one.company, Data("company".utf8))
        XCTAssertNil(try store(#""facts.json""#, nil).factWordsData().company)
        XCTAssertNil(try store(#""missing.json""#, nil).factWordsData().vault)

        // Never through a link to somewhere else, and never a huge one.
        try FileManager.default.createSymbolicLink(at: publisher.appendingPathComponent("link.json"),
                                                   withDestinationURL: company.appendingPathComponent("facts.json"))
        XCTAssertNil(try store(#""link.json""#, nil).factWordsData().vault)
        try Data(count: VaultFactWords.maximumBytes + 1).write(to: publisher.appendingPathComponent("huge.json"))
        XCTAssertNil(try store(#""huge.json""#, nil).factWordsData().vault)
    }

    /// A company adds words. It can't make one of the vault's mean something else.
    func testACompanysWordsAddAndNeverRedefine() throws {
        let files: [(filename: String, contents: String)] = [("values.md", "# V\n\n## Values\n")]
        let vault = try ManualFactSupport.words("""
        {"schema_version": "1.0", "quantities": [{"name": "flue draft", "words": ["draft"]}]}
        """)
        // "duct draft" holds the vault's "draft", so the company can't name a quantity that.
        let company = try ManualFactSupport.words("""
        {"schema_version": "1.0", "quantities": [{"name": "trunk pull", "words": ["draft", "duct pull"]},
                                                 {"name": "duct draft", "words": ["boot pull"]}]}
        """)
        let book = ManualFactBook(vaultName: "V", files: files, template: .hvacR, vaultWords: vault, companyWords: company)
        func heard(_ text: String) -> [String] {
            FactGrounding.hear(text, vocabulary: book.vocabulary, models: book.models).quantities
        }
        XCTAssertEqual(heard("draft"), ["flue draft"])
        XCTAssertEqual(heard("duct pull"), ["trunk pull"])
        XCTAssertEqual(heard("duct draft"), ["flue draft"])
        XCTAssertEqual(heard("boot pull"), [])
        XCTAssertEqual(book.vocabulary.issues, [.alreadyMeans(.company, phrase: "draft"),
                                                .containsAnotherMeaning(.company, phrase: "duct draft")])
    }
}
