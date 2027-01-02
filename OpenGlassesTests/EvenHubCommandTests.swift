import XCTest
@testable import OpenGlasses

/// The display commands and the messages about the page, against the vendor's published example frames.
final class EvenHubCommandTests: XCTestCase {

    private let page = EvenHubPage(session: 77)

    private func hub(_ payload: [UInt8], notification: Bool = false) -> EvenMessage {
        EvenFixture.message(service: EvenService.evenHub, notification: notification, payload: payload)
    }

    private func requestHex(_ payload: [UInt8]) -> String? {
        EvenFixture.requestHex(service: EvenService.evenHub, flags: EvenHubCommands.flags, payload: payload)
    }

    private func event(_ payload: [UInt8]) -> EvenHubEvents.Event? {
        EvenHubEvents.decode(hub(payload, notification: true), page: page)
    }

    // MARK: - Requests

    func testTheRequestsAreThePublishedFrames() {
        XCTAssertEqual(requestHex(EvenHubCommands.createPage(EvenFixture.contractPage, text: "Hello EvenHub", magic: 42)),
                       EvenFixture.createPage)
        XCTAssertEqual(requestHex(EvenHubCommands.heartbeat(magic: 42)), EvenFixture.heartbeat)
        XCTAssertEqual(requestHex(EvenHubCommands.shutDownPage(magic: 42)), EvenFixture.shutDownPage)
        XCTAssertEqual(EvenHubCommands.side, .right)
    }

    func testAnUpdateNamesItsContainerAndCountsBytesNotCharacters() throws {
        let root = try XCTUnwrap(EvenWire.Message(EvenHubCommands.updateText(page, text: "Café", magic: 9)))
        XCTAssertEqual(root.number(1), .value(5))
        let body = try XCTUnwrap(root.message(9))
        XCTAssertEqual(body.number(1), .value(EvenHubPage.containerID))
        XCTAssertEqual(body.bytes(2), .value(Array("answer".utf8)))
        XCTAssertEqual(body.number(4), .value(5))
        XCTAssertEqual(body.bytes(5), .value(Array("Café".utf8)))
    }

    /// The vendor's `textColor`: field 14 of a container, 6 of an update, the darkest written out as 0.
    func testABrightnessIsNamedOnlyWhenOneIsGiven() throws {
        func container(_ brightness: Int?) -> EvenWire.Message? {
            EvenWire.Message(EvenHubCommands.createPage(page, text: "Hi", brightness: brightness, magic: 1))?
                .message(3)?.message(3)
        }
        func update(_ brightness: Int?) -> EvenWire.Message? {
            EvenWire.Message(EvenHubCommands.updateText(page, text: "Hi", brightness: brightness, magic: 1))?.message(9)
        }
        XCTAssertEqual(container(nil)?.number(14), .absent)
        XCTAssertEqual(update(nil)?.number(6), .absent)
        for (given, sent) in [(0, 0), (2, 2), (4, 4), (-1, 0), (9, 4)] as [(Int, UInt64)] {
            XCTAssertEqual(container(given)?.number(14), .value(sent), "\(given)")
            XCTAssertEqual(update(given)?.number(6), .value(sent), "\(given)")
        }
    }

    func testARebuildKeepsThePage() throws {
        let root = try XCTUnwrap(EvenWire.Message(EvenHubCommands.rebuildPage(page, text: "Hi", magic: 9)))
        XCTAssertEqual(root.number(1), .value(7))
        XCTAssertEqual(root.message(7)?.numbers, [1, 3], "no page type and no new page name")
    }

    func testThePageFitsThePanelAndTheNameFitsTheLimit() {
        XCTAssertLessThanOrEqual(Int(EvenHubPage.x + EvenHubPage.width), EvenHubPage.panelWidth)
        XCTAssertLessThanOrEqual(Int(EvenHubPage.y + EvenHubPage.height), EvenHubPage.panelHeight)
        XCTAssertTrue((1...15).contains(page.containerName.utf8.count))
    }

    func testTextIsHeldToEachCommandsOwnLimit() throws {
        let long = String(repeating: "é", count: 3_000)
        let create = try XCTUnwrap(EvenWire.Message(EvenHubCommands.createPage(page, text: long, magic: 1))?
            .message(3)?.message(3))
        guard case .value(let first) = create.bytes(12) else { return XCTFail("no text") }
        XCTAssertEqual(first.count, 998, "999 would split a character")
        let update = try XCTUnwrap(EvenWire.Message(EvenHubCommands.updateText(page, text: long, magic: 1))?.message(9))
        guard case .value(let next) = update.bytes(5) else { return XCTFail("no text") }
        XCTAssertEqual(next.count, 1_998)
    }

    // MARK: - Splitting text

    func testSplittingLosesNothingAndBreaksWhereItReadsWell() {
        let text = "One line here\nand a second one\nand then a third, which is longer"
        for limit in [8, 16, 33, 64, 500] {
            let pieces = EvenHubText.split(text, maximumBytes: limit)
            XCTAssertEqual(pieces.joined(), text, "at \(limit)")
            XCTAssertTrue(pieces.allSatisfy { !$0.isEmpty && $0.utf8.count <= limit }, "at \(limit)")
        }
        XCTAssertEqual(EvenHubText.split("ab cd\nef gh", maximumBytes: 9).first, "ab cd\n", "after a line first")
        XCTAssertEqual(EvenHubText.split("ab cd ef", maximumBytes: 7).first, "ab cd ", "else after a space")
        XCTAssertEqual(EvenHubText.split("abcdefgh", maximumBytes: 3), ["abc", "def", "gh"])
    }

    func testCharactersAreNeverCutAndNULsNeverSent() {
        XCTAssertEqual(EvenHubText.split("日本語", maximumBytes: 7), ["日本", "語"])
        XCTAssertEqual(EvenHubText.fitted("a\0b", maximumBytes: 10), "ab")
        XCTAssertEqual(EvenHubText.split("👩‍👩‍👧a", maximumBytes: 4), ["a"], "longer than the whole limit")
        XCTAssertEqual(EvenHubText.fitted("", maximumBytes: 10), "")
        XCTAssertEqual(EvenHubText.split("abc", maximumBytes: 0), [])
    }

    func testEmptyTextIsNeverSent() throws {
        for text in ["", "\0"] {
            let body = try XCTUnwrap(EvenWire.Message(EvenHubCommands.updateText(page, text: text, magic: 1))?.message(9))
            XCTAssertEqual(body.bytes(5), .value([0x20]))
            XCTAssertEqual(body.number(4), .value(1))
            XCTAssertNil(EvenHubText.forLens(text), "and it is known as nothing to show")
        }
        XCTAssertNil(EvenHubText.forLens(nil))
    }

    func testAnEmptyRowBetweenTwoIsASpace() {
        XCTAssertEqual(EvenHubText.forLens("One\n\nTwo\n\n\nThree"), "One\n \nTwo\n \n \nThree")
        XCTAssertEqual(EvenHubText.forLens("\nOne"), " \nOne")
        XCTAssertEqual(EvenHubText.forLens("One\nTwo"), "One\nTwo")
        for text in ["One\n\nTwo", "\n\n", String(repeating: "row\n\n", count: 900)] {
            let once = EvenHubText.forLens(text)
            XCTAssertEqual(EvenHubText.forLens(once), once, "doing it twice changes nothing")
            XCTAssertLessThanOrEqual(once?.utf8.count ?? 0, EvenHubCommands.maximumUpdateTextBytes)
        }
    }

    // MARK: - Answers

    func testThePublishedAnswersAreAccepted() throws {
        let table: [(String, EvenHubCommands.Kind)] = [
            (EvenFixture.createPageReply, .createPage),
            (EvenFixture.heartbeatReply, .heartbeat),
            (EvenFixture.shutDownPageReply, .shutDownPage),
        ]
        for (frame, kind) in table {
            let message = try XCTUnwrap(EvenFixture.message(frame))
            XCTAssertEqual(EvenHubCommands.classify(message, kind: kind, magic: 42), .accepted, kind.rawValue)
            XCTAssertNil(EvenHubCommands.classify(message, kind: kind, magic: 41), "another request's")
            for other in EvenHubCommands.Kind.allCases where other != kind {
                XCTAssertNil(EvenHubCommands.classify(message, kind: other, magic: 42), "\(kind) read as \(other)")
            }
        }
    }

    func testEveryCommandReadsItsSuccessAndItsRefusal() {
        for kind in EvenHubCommands.Kind.allCases {
            XCTAssertEqual(EvenHubCommands.classify(hub(EvenFixture.hubReplyPayload(kind, magic: 3)), kind: kind, magic: 3),
                           .accepted, kind.rawValue)
            XCTAssertEqual(EvenHubCommands.classify(hub(EvenFixture.hubReplyPayload(kind, magic: 3, result: 99)),
                                                    kind: kind, magic: 3), .refused(code: 99), kind.rawValue)
        }
    }

    func testOnlyAHeartbeatMayEchoItsOwnCommand() {
        let echo = EvenFixture.bytes(EvenFixture.heartbeatEchoPayload)
        XCTAssertEqual(EvenHubCommands.classify(hub(echo), kind: .heartbeat, magic: 2), .accepted)
        let update = EvenWire.number(1, 5) + EvenWire.number(2, 2) + EvenWire.bytes(10, EvenWire.number(1, 8))
        XCTAssertNil(EvenHubCommands.classify(hub(update), kind: .updateText, magic: 2))
    }

    func testANotificationIsNeverAnAnswer() {
        let reply = hub(EvenFixture.hubReplyPayload(.createPage, magic: 3), notification: true)
        XCTAssertNil(EvenHubCommands.classify(reply, kind: .createPage, magic: 3))
    }

    // MARK: - What the wearer does

    func testThePublishedClickIsRead() throws {
        let message = try XCTUnwrap(EvenFixture.message(EvenFixture.click))
        XCTAssertEqual(EvenHubEvents.decode(message, page: EvenFixture.contractPage), .input(.click))
        XCTAssertNil(EvenHubEvents.decode(message, page: page), "another page's container")
    }

    func testClicksAndScrollsAreRead() {
        for (type, input) in [(UInt64(0), EvenInput.click), (1, .scrollUp), (2, .scrollDown), (3, .doubleClick)] {
            XCTAssertEqual(event(EvenFixture.textEventPayload(type: type)), .input(input))
            XCTAssertEqual(event(EvenFixture.systemEventPayload(type: type)), .input(input))
        }
        XCTAssertNil(event(EvenFixture.textEventPayload(type: 4)), "coming to the front is not input")
        XCTAssertNil(event(EvenFixture.textEventPayload(type: 42)))
    }

    func testAMalformedMessageIsNeverAClick() {
        XCTAssertNil(event(EvenFixture.textEventPayload(type: 0, name: "other")))
        XCTAssertNil(event(EvenFixture.textEventPayload(type: 0, container: 2)))
        XCTAssertNil(event(EvenWire.number(1, 2) + EvenWire.bytes(13, [])))
        XCTAssertNil(event(EvenWire.number(1, 2)))
        let badType = EvenWire.number(1, 1) + EvenWire.bytes(3, [0])
        XCTAssertNil(event(EvenWire.number(1, 2) + EvenWire.bytes(13, EvenWire.bytes(2, badType))))
        XCTAssertNil(EvenHubEvents.decode(hub(EvenFixture.textEventPayload(type: 0)), page: page), "not a notification")
        XCTAssertNil(event(EvenFixture.systemEventPayload(type: 0, source: 9)))
    }

    func testAPageClosesWhenItIsNamedOrNoPageIs() {
        let widget = EvenHubPage.widgetID
        XCTAssertEqual(event(EvenFixture.systemEventPayload(type: 7, widget: widget, session: 77)),
                       .pageClosed(abnormally: false))
        XCTAssertEqual(event(EvenFixture.systemEventPayload(type: 6, widget: widget, session: 77)),
                       .pageClosed(abnormally: true))
        XCTAssertNil(event(EvenFixture.systemEventPayload(type: 7, widget: widget, session: 78)))
        XCTAssertNil(event(EvenFixture.systemEventPayload(type: 6, session: 78)))
        XCTAssertEqual(event(EvenFixture.systemEventPayload(type: 7)), .pageClosed(abnormally: false, namesPage: false))
        XCTAssertEqual(event(EvenFixture.systemEventPayload(type: 6)), .pageClosed(abnormally: true, namesPage: false))
    }
}
