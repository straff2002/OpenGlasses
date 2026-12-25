import XCTest
@testable import OpenGlasses

/// A photo a tool hands back reaches a live model as a picture, never as text.
///
/// `capture_photo`, `photo_log` and `identify_money` return their photo inside the result text, as
/// a marker holding its base64. A live session used to send that result as it came: the model was
/// given the base64 to read and nothing to look at, so "what note is this?" was answered from no
/// picture at all.
@MainActor
final class LiveToolPhotoTests: XCTestCase {

    private let photo = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06])
    private let words = "Identify this banknote for a low-vision user."

    private func marked(_ text: String) -> String {
        "\(ToolResultImage.marker)\(photo.base64EncodedString())] \(text)"
    }

    func testAResultWithoutAPhotoIsLeftAlone() {
        var shown: [Data] = []
        let result = ToolCallRouter.liveResult("It is 4 pm.", toolName: "get_time") {
            shown.append($0)
            return true
        }
        XCTAssertEqual(result, "It is 4 pm.")
        XCTAssertTrue(shown.isEmpty)
    }

    func testThePhotoIsShownAndOnlyTheWordsAreSent() {
        var shown: [Data] = []
        let result = ToolCallRouter.liveResult(marked(words), toolName: "identify_money") {
            shown.append($0)
            return true
        }
        XCTAssertEqual(shown, [photo], "the model is shown the tool's own bytes, once")
        XCTAssertEqual(result, words)
        XCTAssertFalse(result.contains(photo.base64EncodedString()))
        XCTAssertFalse(result.contains(ToolResultImage.marker))
    }

    func testASessionThatCannotTakeAPictureIsToldOneWasLeftOut() {
        let result = ToolCallRouter.liveResult(marked(words), toolName: "identify_money") { _ in false }
        XCTAssertEqual(result, ToolResultImage.textWithImageOmitted(words))
        XCTAssertFalse(result.contains(photo.base64EncodedString()),
                       "the base64 is never sent as text, shown or not")
    }

    func testWithNothingToShowItTheBase64IsStillNotSent() {
        let result = ToolCallRouter.liveResult(marked(words), toolName: "capture_photo", show: nil)
        XCTAssertEqual(result, ToolResultImage.textWithImageOmitted(words))
        XCTAssertFalse(result.contains(photo.base64EncodedString()))
    }

    func testAPhotoWithNoWordsStillGetsAResult() {
        let bare = "\(ToolResultImage.marker)\(photo.base64EncodedString())]"
        let result = ToolCallRouter.liveResult(bare, toolName: "capture_photo") { _ in true }
        XCTAssertEqual(result, ToolResultImage.attachmentCaption(toolName: "capture_photo"))
    }

    /// The pure function is only worth its tests while the session's one result path goes through
    /// it, for this app's own tools only, and while the session shows the photo through the same
    /// call `look_closely` uses (the one the privacy roster's sink test knows).
    func testTheLiveResultPathGoesThroughIt() throws {
        let router = try XCTUnwrap(SourceTree.appSource("Services/ToolCallRouter.swift")).text
        XCTAssertTrue(router.contains("""
            let text = isKnownNative
                            ? Self.liveResult(result, toolName: name, show: showResultPhoto)
                            : result
            """), "a native tool's result is unpacked before it is framed and sent")

        let session = try XCTUnwrap(
            SourceTree.appSource("Services/Realtime/RealtimeSessionManager.swift")).text
        XCTAssertTrue(session.contains("toolCallRouter?.showResultPhoto = { [weak self] jpeg in"))
        XCTAssertTrue(session.contains("""
                    guard (try? validateSharpImage(jpeg)) != nil else { return false }
                    injectSharpImage(jpegData: jpeg)
            """), "the photo is checked against the model's limits, then shown as a still")
    }

    /// The three tools still hand their photo back the way this unpacks it.
    func testTheToolsThatHandBackAPhotoUseTheMarker() throws {
        for path in ["Services/NativeTools/MoneyIdentifierTool.swift",
                     "Services/NativeTools/CapturePhotoTool.swift",
                     "Services/NativeTools/PhotoLogTool.swift"] {
            let source = try XCTUnwrap(SourceTree.appSource(path), path).text
            XCTAssertTrue(source.contains("\"\(ToolResultImage.marker)"), path)
        }
    }
}
