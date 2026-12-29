import UIKit
import XCTest
@testable import OpenGlasses

/// Plan PF: a picture from before the question, or a black one, is never answered from.
final class PictureCheckTests: XCTestCase {

    private func picture(_ background: CGFloat, spot: CGFloat? = nil, side: CGFloat = 0) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 640, height: 480)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: background, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            guard let spot else { return }
            UIColor(white: spot, alpha: 1).setFill()
            context.fill(CGRect(x: 100, y: 100, width: side, height: side))
        }.jpegData(compressionQuality: 0.9)!
    }

    // MARK: - The right moment

    func testAFrameFromBeforeTheQuestionIsRefused() {
        let asked = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(PictureCheck.frameMayStandIn(arrivedAt: asked.addingTimeInterval(-3), askedAt: asked))
        XCTAssertFalse(PictureCheck.frameMayStandIn(arrivedAt: .distantPast, askedAt: asked))
    }

    func testTheViewAtTheMomentOfAskingAndAfterItStandsIn() {
        let asked = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(PictureCheck.frameMayStandIn(arrivedAt: asked.addingTimeInterval(-0.4), askedAt: asked))
        XCTAssertTrue(PictureCheck.frameMayStandIn(arrivedAt: asked.addingTimeInterval(6), askedAt: asked))
    }

    // MARK: - Black

    func testACoveredCameraIsBlack() {
        XCTAssertTrue(PictureCheck.isBlack(picture(0)))
        XCTAssertTrue(PictureCheck.isBlack(picture(0.03)), "sensor noise is not a view")
        XCTAssertThrowsError(try PictureCheck.requireSomethingToSee(picture(0))) {
            XCTAssertEqual($0 as? PictureProblem, .black)
        }
    }

    func testADimRoomAndALampInTheDarkAreNot() {
        XCTAssertFalse(PictureCheck.isBlack(picture(0.12)), "dim, and there is something to see")
        XCTAssertFalse(PictureCheck.isBlack(picture(0, spot: 1, side: 60)), "a lamp in a dark room")
        XCTAssertFalse(PictureCheck.isBlack(picture(0.6)))
        XCTAssertNoThrow(try PictureCheck.requireSomethingToSee(picture(0.6)))
    }

    func testAnUnreadablePictureIsNotCalledBlack() {
        XCTAssertFalse(PictureCheck.isBlack(Data([0x00, 0x01])))
    }

    // MARK: - What is said

    func testTheModelIsToldThePictureIsBlackInsteadOfHowToCount() {
        for onDevice in [true, false] {
            XCTAssertEqual(PictureCheck.promptLine(for: picture(0), onDevice: onDevice), PictureCheck.blackLine)
        }
        XCTAssertEqual(PictureCheck.promptLine(for: picture(0.6), onDevice: false), PictureCheck.evidenceLine)
        XCTAssertEqual(PictureCheck.promptLine(for: picture(0.6), onDevice: true), PictureCheck.onDeviceEvidenceLine)
    }

    /// The photo was taken, so neither "I couldn't take a photo" nor "couldn't get an answer" fits.
    func testABlackPictureIsSaidInItsOwnWords() throws {
        for captured in [true, false] {
            for narrates in [true, false] {
                XCTAssertEqual(
                    SpokenErrorPolicy.photoFailureLine(for: PictureProblem.black, photoCaptured: captured,
                                                       narrateModelFailures: narrates),
                    PictureProblem.black.errorDescription)
            }
        }
    }
}
