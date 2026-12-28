import CoreImage
import XCTest
import UIKit
@testable import OpenGlasses

/// Tests OCRService end-to-end by rendering known text into an image and recognizing it.
/// Apple Vision runs in the simulator, so this exercises the real recognition path.
@MainActor
final class OCRServiceTests: XCTestCase {

    /// Render large, high-contrast text into an image for reliable OCR.
    private func image(text: String, size: CGSize = CGSize(width: 700, height: 220)) -> CGImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        let uiImage = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 96),
                .foregroundColor: UIColor.black
            ]
            (text as NSString).draw(at: CGPoint(x: 24, y: 50), withAttributes: attrs)
        }
        return uiImage.cgImage!
    }

    func testRecognizesRenderedText() async {
        let result = await OCRService().recognizeText(in: image(text: "INVOICE"))
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.text.uppercased().contains("INVOICE"), "Got: \(result.text)")
        XCTAssertFalse(result.blocks.isEmpty)
    }

    func testReturnsEmptyForBlankImage() async {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200))
        let blank = renderer.image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        }
        let result = await OCRService().recognizeText(in: blank.cgImage!)
        XCTAssertTrue(result.isEmpty)
    }

    func testRecognizesFromJPEGData() async {
        let cg = image(text: "E5")
        let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.95)!
        let result = await OCRService().recognizeText(in: data)
        XCTAssertTrue(result.text.uppercased().contains("E5"), "Got: \(result.text)")
    }

    // MARK: - Tilted photos

    private static let rows = [["CODE", "FAULT", "CHECK", "LIMIT"], ["E11", "Pressure", "Gauge", "340"],
                               ["E22", "Current", "Motor", "250"], ["E33", "Voltage", "Relay", "480"],
                               ["E44", "Speed", "Belt", "160"], ["E55", "Level", "Tank", "770"]]

    /// An invented table, turned `degrees` anticlockwise on a white page.
    private func table(tilted degrees: CGFloat) -> UIImage {
        let size = CGSize(width: 1600, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            // UIKit counts downwards, so anticlockwise is negative.
            context.cgContext.rotate(by: -degrees * .pi / 180)
            context.cgContext.translateBy(x: -size.width / 2, y: -size.height / 2)
            for (row, cells) in Self.rows.enumerated() {
                for (column, cell) in cells.enumerated() {
                    (cell as NSString).draw(at: CGPoint(x: 200 + column * 320, y: 300 + row * 100),
                                            withAttributes: [.font: UIFont.systemFont(ofSize: 44), .foregroundColor: UIColor.black])
                }
            }
        }
    }

    /// The table's cells come out row by row. Vision may misread a character or add a stray one, on a
    /// level picture too, so up to two cells may be missing and words that are no cell are passed over.
    private func assertReadRowByRow(_ result: OCRService.Result, _ message: String = "",
                                    file: StaticString = #filePath, line: UInt = #line) {
        let cells = Self.rows.flatMap { $0 }
        let read = result.text.split(whereSeparator: \.isWhitespace).map(String.init).filter(cells.contains)
        XCTAssertEqual(read, cells.filter(read.contains), "out of order \(message)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(read.count, cells.count - 2, "cells missing \(message): \(result.text)",
                                    file: file, line: line)
    }

    func testATiltedTableIsReadRowByRow() async {
        for degrees in [0, 3, -5] as [CGFloat] {
            let result = await OCRService().recognizeText(in: table(tilted: degrees))
            assertReadRowByRow(result, "at \(degrees) degrees")
        }
    }

    /// A photo taken upright keeps its pixels on their side and says so in its orientation.
    func testAPhotoStoredOnItsSideIsReadTheWayItIsShown() async throws {
        let upright = try XCTUnwrap(table(tilted: 0).cgImage)
        let pixels = CIImage(cgImage: upright).oriented(.left)
        let onItsSide = try XCTUnwrap(CIContext().createCGImage(pixels, from: pixels.extent))
        let photo = UIImage(cgImage: onItsSide, scale: 1, orientation: .right)
        XCTAssertEqual(photo.size, CGSize(width: 1600, height: 1200))
        let shown = await OCRService().recognizeText(in: photo)
        assertReadRowByRow(shown, "as shown")
        let file = await OCRService().recognizeText(in: try XCTUnwrap(photo.jpegData(compressionQuality: 0.95)))
        assertReadRowByRow(file, "from its file")
    }
}

/// Which way a photo's text runs, from its lines.
final class TextTiltTests: XCTestCase {
    private func line(_ degrees: Double, length: CGFloat = 200, height: CGFloat = 20) -> TextTilt.Line {
        let angle = CGFloat(degrees * .pi / 180)
        return TextTilt.Line(start: .zero, end: CGPoint(x: cos(angle) * length, y: sin(angle) * length),
                             foot: CGPoint(x: sin(angle) * height, y: -cos(angle) * height))
    }

    func testTheTiltIsWhereMostOfTheTextRuns() throws {
        XCTAssertEqual(try XCTUnwrap(TextTilt.degrees(of: [line(2), line(3), line(4)])), 3, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(TextTilt.degrees(of: [line(2), line(2), line(90)])), 2, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(TextTilt.degrees(of: [line(90), line(91)])), 90.5, accuracy: 0.01)
        XCTAssertEqual(abs(try XCTUnwrap(TextTilt.degrees(of: [line(179), line(-179)]))), 180, accuracy: 0.01,
                       "upside down either side of the turn")
    }

    func testNoTiltWithoutLinesThatAgree() {
        XCTAssertNil(TextTilt.degrees(of: []))
        XCTAssertNil(TextTilt.degrees(of: [line(0), line(45), line(90)]))
        XCTAssertNil(TextTilt.degrees(of: [line(12, length: 30)]), "too short to tell")
    }

    func testATurnedPictureThatReadsLessIsNotKept() {
        XCTAssertTrue(TextTilt.keepsTheText(of: ["12.5 L", "pump"], in: ["12.5", "L pump"]))
        XCTAssertFalse(TextTilt.keepsTheText(of: ["12.5 L", "pump"], in: ["pump"]))
    }

    /// Turning by the tilt brings a tilted line level.
    func testTurningBackIsLevel() {
        let end = TextTilt.turned(line(7).end, by: -7)
        XCTAssertEqual(end.y, 0, accuracy: 0.001)
        XCTAssertEqual(end.x, 200, accuracy: 0.001)
    }
}
