import XCTest
@testable import OpenGlasses

/// Plan NN: the built-in refrigeration vault gives no manufacturer's fault code without the manual
/// and page it came from. The codes it used to list had neither, so they were removed.
@MainActor
final class RefrigerationVaultContentTests: XCTestCase {

    private static let vault = ProcedureAnswerFixtures.repoRoot
        .appendingPathComponent("OpenGlasses/Sources/Resources/Vaults/refrigeration", isDirectory: true)

    /// Every code the vault listed before, for any brand.
    private static let removedCodes = [
        "T01", "T02", "T03", "T05", "T19", "T26", "T28", "E1xx", "Exx", "Txx",
        "A100", "A101", "A200", "A201", "A305", "A500",
        "E3", "E4", "E5", "E6", "E7", "F3", "H6", "L4", "L5", "P3", "U0", "U2",
        "E200", "E201", "E251", "E305", "A115", "E_xx", "A_xx",
        "P1", "P2", "P4", "P5", "P8", "U1", "U6", "U8", "FB",
    ]

    private var tempRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousEnabled: Any?

    override func setUp() {
        super.setUp()
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("RefrigerationVaultContentTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private func textFiles() throws -> [(name: String, text: String)] {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: Self.vault, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { ["md", "json"].contains($0.pathExtension) }
        XCTAssertGreaterThan(files.count, 5)
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    func testNoRemovedCodeIsLeftAnywhereInTheVault() throws {
        for file in try textFiles() {
            for code in Self.removedCodes {
                XCTAssertNil(file.text.range(of: "(?<![A-Za-z0-9_-])\(code)(?![A-Za-z0-9_-])", options: .regularExpression),
                             "\(file.name) still says \(code)")
            }
        }
    }

    /// A code can come back only with the manual and page that say what it means.
    func testEveryCodeRowNamesAManualAndPage() throws {
        let text = try String(contentsOf: Self.vault.appendingPathComponent("error_codes.md"), encoding: .utf8)
        let rows = text.components(separatedBy: "\n").filter { line in
            line.hasPrefix("|") && !line.hasPrefix("| Code") && line.contains { $0.isLetter || $0.isNumber }
        }
        for row in rows {
            XCTAssertNotNil(row.range(of: #"\b(p\.|pp\.|pages?) ?\d+"#, options: [.regularExpression, .caseInsensitive]),
                            "no manual page: \(row)")
        }
        XCTAssertTrue(text.contains("Never say what a code means from memory"))
    }

    func testNoProcedureStepCitesTheCodeFile() throws {
        let directory = Self.vault.appendingPathComponent("procedures", isDirectory: true)
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertFalse(urls.isEmpty)
        for url in urls {
            let procedure = try JSONDecoder().decode(Procedure.self, from: Data(contentsOf: url))
            for step in procedure.steps {
                XCTAssertFalse(step.citations.contains("error_codes.md"), "\(procedure.id) › \(step.id)")
            }
        }
    }

    func testLookingUpARemovedCodeFindsNothing() async throws {
        let service = FieldSessionService(sessionsRoot: tempRoot)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        let tool = EquipmentLookupTool(sessionService: service)
        for code in ["T02", "A101", "E4", "E200", "U1"] {
            let reply = try await tool.execute(args: ["query": code])
            XCTAssertTrue(reply.contains("No vault entry found for '\(code)'"), reply)
        }
    }

    /// `safety.md` cites document AE4-1387. "E4" is not that document, so it must not be answered
    /// with that section, but a row for the code itself is still found, and so is the document.
    /// (The fault and the maker are made up.)
    func testAFaultCodeIsFoundWholeAndNeverInsideADocumentNumber() async throws {
        let store = try XCTUnwrap(VaultRegistry.shared.store(forId: "refrigeration"))
        XCTAssertTrue(try XCTUnwrap(store.read("safety.md")).contains("AE4-1387"), "the case this test is for")
        let copy = store.overlayRoot.appendingPathComponent("error_codes.md")
        let before = try? Data(contentsOf: copy)
        defer {
            if let before { try? before.write(to: copy) } else { try? FileManager.default.removeItem(at: copy) }
        }
        try store.write("error_codes.md", contents: """
        # Error Codes

        ## Acme (test controller)

        | Code | Meaning | Manual and page |
        |------|---------|-----------------|
        | E4 | Made-up fault | Acme test manual, p. 12 |
        """)

        let service = FieldSessionService(sessionsRoot: tempRoot)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        let tool = EquipmentLookupTool(sessionService: service)
        let code = try await tool.execute(args: ["query": "E4"])
        XCTAssertTrue(code.contains("Made-up fault"), code)
        XCTAssertFalse(code.contains("AE4-1387"), code)
        let document = try await tool.execute(args: ["query": "AE4-1387"])
        XCTAssertTrue(document.contains("=== safety.md ==="), document)
    }
}
