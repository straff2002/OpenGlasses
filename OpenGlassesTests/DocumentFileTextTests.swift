import XCTest
import UIKit
@testable import OpenGlasses

/// The chat's attach button and Settings › Documents read files through one helper, so both take
/// PDFs and text. On invented files written to a temporary folder.
final class DocumentFileTextTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentFileTextTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func pdf(named name: String, text: String?) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            if let text {
                (text as NSString).draw(at: CGPoint(x: 72, y: 72),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            } else {
                UIColor.gray.setFill()
                context.fill(CGRect(x: 72, y: 72, width: 200, height: 100))
            }
        }
        return url
    }

    func testAPDFsTextLayerIsRead() throws {
        let url = try pdf(named: "day-2.pdf", text: "Day 2 Colosseum and Forum")
        let text = try XCTUnwrap(DocumentFileText.text(from: url))
        XCTAssertTrue(text.contains("Colosseum"), text)
    }

    func testAPDFWithNoTextLayerIsNotReadAsEmptyText() throws {
        let url = try pdf(named: "scan.pdf", text: nil)
        XCTAssertNil(DocumentFileText.text(from: url))
    }

    func testAPlainTextFileIsReadTrimmed() throws {
        let url = folder.appendingPathComponent("stops.txt")
        try "\n  Pantheon, then Piazza Navona  \n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(DocumentFileText.text(from: url), "Pantheon, then Piazza Navona")
    }

    func testAnEmptyOrMissingFileGivesNothing() throws {
        let empty = folder.appendingPathComponent("empty.txt")
        try "   \n".write(to: empty, atomically: true, encoding: .utf8)
        XCTAssertNil(DocumentFileText.text(from: empty))
        XCTAssertNil(DocumentFileText.text(from: folder.appendingPathComponent("missing.csv")))
    }
}
