import XCTest
@testable import OpenGlasses

/// Sign-in, the role command and the clock against the vendor's published example frames.
final class EvenSignInTests: XCTestCase {

    private func deviceMessage(_ payload: [UInt8], notification: Bool = false) -> EvenMessage {
        EvenFixture.message(service: EvenService.deviceSettings, notification: notification, payload: payload)
    }

    // MARK: - Sign-in

    func testTheRequestIsThePublishedFrame() {
        XCTAssertEqual(EvenFixture.requestHex(service: EvenService.deviceSettings, flags: EvenSignIn.flags,
                                              payload: EvenSignIn.payload(magic: 42)), EvenFixture.signInRequest)
    }

    func testTheAcknowledgementMustAnswerOurRequest() throws {
        let accepted = try XCTUnwrap(EvenFixture.message(EvenFixture.signInAccepted))
        XCTAssertEqual(EvenSignIn.classify(accepted, magic: 195), .accepted)
        XCTAssertNil(EvenSignIn.classify(accepted, magic: 194))
    }

    func testThePushIsReadWhateverItsOwnNumber() throws {
        for frame in [EvenFixture.signInPush, EvenFixture.signInPushForMagic42] {
            let push = try XCTUnwrap(EvenFixture.message(frame))
            XCTAssertEqual(EvenSignIn.classify(push, magic: 200), .signedIn)
        }
    }

    func testAPushThatDoesNotSaySignedInIsNothing() {
        let push = EvenWire.number(1, 4) + EvenWire.bytes(3, EvenWire.number(1, 0))
        XCTAssertNil(EvenSignIn.classify(deviceMessage(push, notification: true), magic: 1))
    }

    func testAnythingElseIsNeither() throws {
        let failed = EvenWire.number(1, 4) + EvenWire.number(2, 1) + EvenWire.bytes(3, EvenWire.number(3, 2))
        XCTAssertNil(EvenSignIn.classify(deviceMessage(failed), magic: 1), "a failure inside")
        let other = EvenWire.number(1, 5) + EvenWire.number(2, 1) + EvenWire.bytes(3, [])
        XCTAssertNil(EvenSignIn.classify(deviceMessage(other), magic: 1), "another command")
        let bare = EvenWire.number(1, 4) + EvenWire.number(2, 1)
        XCTAssertNil(EvenSignIn.classify(deviceMessage(bare), magic: 1), "no detail")
        XCTAssertNil(EvenSignIn.classify(EvenFixture.message(service: EvenService.evenHub,
                                                             payload: EvenFixture.signInAcceptedPayload(magic: 1)),
                                         magic: 1), "another service")
        XCTAssertNil(EvenSignIn.classify(try XCTUnwrap(EvenFixture.message(EvenFixture.timeSyncReply)), magic: 42))
    }

    // MARK: - Role

    func testTheRoleGoesToTheRightTempleAndSaysOneThing() throws {
        XCTAssertEqual(EvenRole.side, .right)
        XCTAssertEqual(EvenRole.flags, 0)
        let root = try XCTUnwrap(EvenWire.Message(EvenRole.payload(magic: 42)))
        XCTAssertEqual(root.numbers, [1, 2, 4])
        XCTAssertEqual(root.number(1), .value(5))
        XCTAssertEqual(root.number(2), .value(42))
        XCTAssertEqual(root.message(4)?.fields, [EvenWire.Field(number: 1, value: .varint(1))])
    }

    // MARK: - Clock

    func testTheClockRequestIsThePublishedFrame() {
        XCTAssertEqual(EvenFixture.requestHex(service: EvenService.deviceSettings, flags: EvenTimeSync.flags,
                                              payload: EvenTimeSync.payload(clock: EvenFixture.contractClock, magic: 42)),
                       EvenFixture.timeSyncRequest)
        XCTAssertEqual(EvenTimeSync.side, .right)
    }

    func testTheTimeZoneGoesInQuarterHours() throws {
        for (minutes, quarters) in [(0, 0), (780, 52), (345, 23), (-210, -14), (99_999, 127), (-99_999, -128)] {
            XCTAssertEqual(EvenClock(epochSeconds: 0, offsetMinutes: minutes).quarterHours, quarters)
        }
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 3_600))
        let clock = EvenClock.now(Date(timeIntervalSince1970: 1_700_000_000), timeZone: zone)
        XCTAssertEqual(clock, EvenClock(epochSeconds: 1_700_000_000, offsetMinutes: 60))
    }

    func testTheClockReplyIsReadStrictly() throws {
        let reply = try XCTUnwrap(EvenFixture.message(EvenFixture.timeSyncReply))
        XCTAssertEqual(EvenTimeSync.classify(reply, magic: 42), .accepted)
        XCTAssertNil(EvenTimeSync.classify(reply, magic: 43))
        XCTAssertEqual(EvenTimeSync.classify(deviceMessage(EvenFixture.timeSyncReplyPayload(magic: 3, result: 4)), magic: 3),
                       .refused(code: 4))
        let extended = EvenFixture.timeSyncReplyPayload(magic: 3) + EvenWire.number(200, 1)
        XCTAssertEqual(EvenTimeSync.classify(deviceMessage(extended), magic: 3), .accepted, "a field we don't know")
        let mixed = EvenFixture.timeSyncReplyPayload(magic: 3) + EvenWire.bytes(4, [])
        XCTAssertNil(EvenTimeSync.classify(deviceMessage(mixed), magic: 3), "another command's detail beside it")
        XCTAssertNil(EvenTimeSync.classify(deviceMessage(EvenFixture.timeSyncReplyPayload(magic: 3), notification: true),
                                           magic: 3))
    }
}
