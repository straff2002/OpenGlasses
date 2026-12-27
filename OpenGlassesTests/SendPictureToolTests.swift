import XCTest
import UIKit
@testable import OpenGlasses

/// "Send this to Claude" (Plan OB): what goes, where, and that nothing goes without the blur.
@MainActor
final class SendPictureToolTests: XCTestCase {

    private final class Camera: FilteredStillProviding {
        var results: [FilteredStillResult]
        var asked: [(scope: PrivacyFilterScope, source: FilteredStillSource)] = []
        init(_ results: [FilteredStillResult]) { self.results = results }
        func filteredStill(for scope: PrivacyFilterScope, source: FilteredStillSource) async -> FilteredStillResult {
            asked.append((scope, source))
            return results.count > 1 ? results.removeFirst() : results[0]
        }
    }

    private final class Sender: PictureSending {
        var destinations: [PictureDestination]
        var result = PictureSendResult.sent
        var sent: [(picture: OutgoingPicture, to: PictureDestination)] = []
        init(_ names: [String]) { destinations = names.map { PictureDestination(kind: .agent(UUID()), name: $0) } }
        func send(_ picture: OutgoingPicture, to destination: PictureDestination) async -> PictureSendResult {
            sent.append((picture, destination))
            return result
        }
    }

    private func image(_ side: CGFloat = 400) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func still(_ side: CGFloat = 400, sourceData: Data? = nil) -> FilteredStillResult {
        .still(FilteredStill(image: image(side), scope: .agentPicture, sourceData: sourceData))
    }

    private func tool(_ camera: Camera, _ sender: Sender?) -> SendPictureTool {
        SendPictureTool(cameraService: camera, sender: { sender }, now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    // MARK: - Sending

    func testAFreshBlurredPhotoGoesWithTheNote() async throws {
        let camera = Camera([still()]), sender = Sender(["Claude"])
        let reply = try await tool(camera, sender).execute(args: ["to": "claude", "note": " the error on this screen "])
        XCTAssertEqual(camera.asked.map(\.scope), [.agentPicture])
        XCTAssertEqual(camera.asked.first?.source, .photoOnly)
        XCTAssertEqual(sender.sent.count, 1)
        XCTAssertEqual(sender.sent.first?.picture.note, "the error on this screen")
        XCTAssertEqual(sender.sent.first?.picture.jpeg.prefix(3), Data([0xff, 0xd8, 0xff]))
        XCTAssertTrue(reply.hasPrefix("The picture was sent to Claude"))
    }

    func testNothingGoesWhenFacesCantBeBlurred() async throws {
        for reason in [FilteredStillResult.Reason.filterUnavailable, .filterNotWired] {
            let camera = Camera([.unavailable(reason)]), sender = Sender(["Claude"])
            let reply = try await tool(camera, sender).execute(args: [:])
            XCTAssertTrue(sender.sent.isEmpty)
            XCTAssertEqual(camera.asked.count, 1, "a closed blur is not a reason to try another way")
            XCTAssertTrue(reply.hasPrefix("Nothing was sent."), reply)
            XCTAssertTrue(reply.contains("blurred"), reply)
        }
    }

    func testAFailedPhotoFallsBackToTheCurrentFrameThenSaysSo() async throws {
        let sender = Sender(["Claude"])
        let camera = Camera([.unavailable(.noStill), still()])
        _ = try await tool(camera, sender).execute(args: [:])
        XCTAssertEqual(camera.asked.map(\.scope), [.agentPicture, .agentPicture])
        XCTAssertEqual(sender.sent.count, 1)

        let empty = Camera([.unavailable(.noStill)])
        let reply = try await tool(empty, sender).execute(args: [:])
        XCTAssertEqual(sender.sent.count, 1)
        XCTAssertTrue(reply.contains("Nothing was sent"), reply)
    }

    func testAFailedSendIsNeverCalledSent() {
        for result in [PictureSendResult.notAllowed, .nobodyThere, .paused, .unreachable, .refused, .pairAgain] {
            let reply = SendPictureTool.reply(result, to: PictureDestination(kind: .agent(UUID()), name: "Claude"))
            XCTAssertFalse(reply.contains("was sent to"), reply)
        }
    }

    // MARK: - Where

    func testWithSeveralAndNoNameItAsksBeforeTakingAPhoto() async throws {
        let camera = Camera([still()]), sender = Sender(["Claude", "Codex"])
        let reply = try await tool(camera, sender).execute(args: [:])
        XCTAssertTrue(reply.contains("Claude, Codex"), reply)
        XCTAssertTrue(camera.asked.isEmpty)
        XCTAssertTrue(sender.sent.isEmpty)
    }

    func testTheNameIsMatched() {
        let all = Sender(["Claude at home", "Claude at work", "Codex", "Zo\u{e9}"]).destinations
        XCTAssertEqual(PictureDestinationMatch.find("CODEX ", in: all), .one(all[2]))
        XCTAssertEqual(PictureDestinationMatch.find("work", in: all), .one(all[1]))
        XCTAssertEqual(PictureDestinationMatch.find("zoe", in: all), .one(all[3]))
        XCTAssertEqual(PictureDestinationMatch.find("claude", in: all), .ask([all[0], all[1]]))
        XCTAssertEqual(PictureDestinationMatch.find("Gemini", in: all), PictureDestinationMatch.none)
        // A wrong name is never sent to the only one there is.
        XCTAssertEqual(PictureDestinationMatch.find("Gemini", in: [all[2]]), PictureDestinationMatch.none)
        XCTAssertEqual(PictureDestinationMatch.find(nil, in: [all[2]]), .one(all[2]))
        XCTAssertEqual(PictureDestinationMatch.find(nil, in: []), PictureDestinationMatch.none)
    }

    func testOfferedOnlyWithSomewhereToSend() {
        let camera = Camera([still()])
        XCTAssertFalse(tool(camera, nil).isOfferedNow)
        XCTAssertFalse(tool(camera, Sender([])).isOfferedNow)
        XCTAssertTrue(tool(camera, Sender(["Claude"])).isOfferedNow)
        XCTAssertTrue(tool(camera, Sender(["Claude"])).description.contains("Claude"))
    }

    // MARK: - The picture

    func testThePictureIsEncodedAgainSoNothingBesideThePixelsGoes() throws {
        let marker = Data("GPS 51.5007".utf8)
        let camerasFile = try XCTUnwrap(image().jpegData(compressionQuality: 0.9)) + marker
        let still = try XCTUnwrap(still(sourceData: camerasFile).still)
        let picture = try XCTUnwrap(OutgoingPicture(still: still, note: nil, sentAt: Date()))
        XCTAssertNil(picture.jpeg.range(of: marker))
        XCTAssertEqual(picture.note, "")
    }

    func testABigPictureIsMadeSmallEnoughForTheRelay() throws {
        let still = try XCTUnwrap(still(4000).still)
        let picture = try XCTUnwrap(OutgoingPicture(still: still, note: String(repeating: "x", count: 900), sentAt: Date()))
        let size = try XCTUnwrap(UIImage(data: picture.jpeg)).pixelSize
        XCTAssertLessThanOrEqual(max(size.width, size.height), 1568)
        XCTAssertEqual(picture.note.count, OutgoingPicture.maxNoteLength)
        // Base64 adds a third; the note and the seal add little.
        XCTAssertLessThan(OutgoingPicture.limits.maxBytes * 4 / 3 + 8_000, AgentRelayLimits.maxSealedPictureBytes)
    }

    func testWhatIsSealedIsWhatTheRelayReads() throws {
        let picture = OutgoingPicture(jpeg: Data([0xff, 0xd8, 0xff]), note: "hi", sentAt: Date(timeIntervalSince1970: 0))
        let contents = try JSONDecoder().decode([String: String].self, from: picture.sealedContents())
        XCTAssertEqual(contents, ["jpeg": "/9j/", "note": "hi", "sent_at": "1970-01-01T00:00:00Z"])
    }

    // MARK: - Asking first

    func testEveryPictureIsAskedAboutByNameFirst() {
        XCTAssertTrue(ToolEffectClassifier.messagingTools.contains(SendPictureTool.toolName))
        XCTAssertEqual(PromptInjectionPolicy.actionSummary(toolName: SendPictureTool.toolName,
                                                           args: ["to": "Claude", "note": "this error"]),
                       "Send a picture to Claude: “this error”")
    }
}
