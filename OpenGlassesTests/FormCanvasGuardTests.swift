import XCTest

/// Every `Form` and `List` screen sits on the app's warm canvas.
///
/// A form without `.ogFormStyle()` keeps iOS's cool grey. Nothing fails, and the screen only looks
/// wrong beside its neighbours, so 45 of them had gathered by 2026-12-20. This scan is what notices
/// the next one. `ogFormStyle()` also names the screen for a crash log, so it replaces
/// `.diagnosticScreen()` on a form rather than joining it.
final class FormCanvasGuardTests: XCTestCase {

    /// Forms whose style is applied by the view around them, one per file, and a preview.
    private static let styledAroundTheForm: Set<String> = [
        "ConversationPageHeader.swift", "GoalsView.swift", "HealthVaultEditorView.swift",
        "MCPCatalogView.swift", "RecordingsView.swift", "SceneNarrationToggleView.swift",
        "VaultFilesEditorView.swift", "WorkizSettingsView.swift",
    ]

    /// The line of every form with no `.ogFormStyle()` in its own modifier chain, read by
    /// indentation: the chain is the lines as deep as the form that start with a brace or a dot.
    /// A form written on one line has its chain indented under it instead.
    static func unstyledForms(in source: String) throws -> [Int] {
        let opener = try NSRegularExpression(pattern: #"^\s*(?:return )?(?:Form|List)\s*(?:\(.*\))?\s*\{"#)
        let lines = source.components(separatedBy: "\n")
        func depth(_ line: String) -> Int { line.prefix { $0 == " " }.count }
        var found: [Int] = []
        for (index, line) in lines.enumerated() {
            guard opener.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { continue }
            let oneLine = line.hasSuffix("}")
            var styled = false
            for next in lines[(index + 1)...] {
                let text = next.drop { $0 == " " }
                guard let first = text.first, first != "#" else { continue }
                if depth(next) < depth(line) { break }
                if oneLine {
                    guard first == "." || first == "/" else { break }
                    if text.contains(".ogFormStyle()") { styled = true }
                    continue
                }
                guard depth(next) == depth(line) else { continue }
                guard "}.)/".contains(first) else { break }
                if text.contains(".ogFormStyle()") { styled = true }
            }
            if !styled { found.append(index + 1) }
        }
        return found
    }

    func testEveryFormSitsOnTheAppsCanvas() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 500, "the scan found too few files to mean anything")
        var exempt = Set<String>()
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains("Form") || source.contains("List") else { continue }
            let found = try Self.unstyledForms(in: source)
            let name = file.lastPathComponent
            if Self.styledAroundTheForm.contains(name) {
                XCTAssertEqual(found.count, 1, "\(name): style the form itself, or take it off the list")
                exempt.insert(name)
            } else {
                XCTAssertTrue(found.isEmpty, "\(name) lines \(found): add .ogFormStyle()")
            }
        }
        XCTAssertEqual(exempt, Self.styledAroundTheForm, "an exempt file is gone")
    }

    func testTheScanReadsOnlyTheFormsOwnChain() throws {
        let plain = "    Form {\n        Text(\"a\")\n            .ogFormStyle()\n    }\n    .navigationTitle(\"b\")\n}"
        XCTAssertEqual(try Self.unstyledForms(in: plain), [1])
        let styled = "    Form {\n        Text(\"a\")\n    }\n    // Why.\n    .ogFormStyle()\n}"
        XCTAssertEqual(try Self.unstyledForms(in: styled), [])
        XCTAssertEqual(try Self.unstyledForms(in: "    Form { Rows() }\n        .ogFormStyle()\n}"), [])
        XCTAssertEqual(try Self.unstyledForms(in: "    Form { Rows() }\n}"), [1])
    }
}
