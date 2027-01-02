// The example frames in this file come from the glasses vendor's published protocol contract,
// Apache License 2.0, Copyright 2026 Hong Kong Even Realities Limited.

import XCTest
@testable import OpenGlasses

/// The Even section of a support report, and the frame log in it: what happened, and nothing personal.
final class EvenReportTests: XCTestCase {

    private func record(phase: EvenLinkPhase = .ready, log: [EvenFrameLog.Entry] = []) -> EvenReportRecord {
        EvenReportRecord(phase: phase,
                         left: .init(phase: .signedIn, signIn: .signedIn, maximumWriteLength: 244),
                         right: .init(phase: .disconnected, signIn: .acknowledgedOnly, maximumWriteLength: nil),
                         attempts: 2,
                         lastConnect: .failed(EvenFailure(reason: .signInTimedOut, side: .right)),
                         isPageUp: false,
                         commands: [EvenCommandRecord(kind: .hub(.createPage), seconds: 0.25, outcome: .refused(code: 3))],
                         frameLog: log)
    }

    private func hubFrame(_ payload: [UInt8], limit: Int = 244) -> [[UInt8]] {
        (EvenPacket.fragments(service: EvenService.evenHub, flags: 0x20, sequence: 1, payload: payload,
                              maximumWriteLength: limit) ?? []).map { $0.encoded() }
    }

    func testTheSectionSaysWhatHappenedToEachTemple() {
        let lines = EvenReport.lines(for: record())
        XCTAssertEqual(lines.first, "Even G2 glasses")
        XCTAssertTrue(lines.contains("Link: ready; connects pressed: 2; last connect: signInTimedOut, right temple"))
        XCTAssertTrue(lines.contains("Reconnects tried by the app: 0"))
        XCTAssertFalse(lines.contains { $0.contains("outside this app") }, "no scan, nothing to say")
        XCTAssertTrue(lines.contains("Left temple: signedIn; sign-in: signedIn; write length: 244 bytes"))
        XCTAssertTrue(lines.contains("Right temple: disconnected; sign-in: acknowledgedOnly; write length: not known"))
        XCTAssertTrue(lines.contains("- createPage: refused 3, 0.25 s"))
        XCTAssertEqual(EvenReport.lines(for: nil), [])
    }

    func testTheAppsOwnAttemptsAreNotCountedAsPresses() {
        var record = record()
        record.attempts = 5
        record.ownAttempts = 3
        let lines = EvenReport.lines(for: record)
        XCTAssertTrue(lines.contains { $0.contains("connects pressed: 2;") })
        XCTAssertTrue(lines.contains("Reconnects tried by the app: 3"))
    }

    func testTemplesTheScanCannotSeeAreCounted() {
        var record = record()
        record.heldByOthers = 2
        let line = "Temples already connected to this iPhone outside this app when the last scan started: 2, counted by the service ending 5450"
        XCTAssertTrue(EvenReport.lines(for: record).contains(line))
    }

    func testTheRecordIsReadOffTheMachine() {
        var machine = EvenSessionMachine(pageSession: 1)
        XCTAssertEqual(EvenReportRecord(machine: machine, frameLog: EvenFrameLog()).lastConnect, .none)
        _ = machine.handle(.connectRequested(firstPairing: false), at: 0)
        XCTAssertEqual(EvenReportRecord(machine: machine, frameLog: EvenFrameLog()).lastConnect, .inProgress)
        _ = machine.handle(.temple(.left, .couldNotConnect, generation: 1), at: 1)
        _ = machine.handle(.temple(.right, .couldNotConnect, generation: 1), at: 1)
        let failed = EvenReportRecord(machine: machine, frameLog: EvenFrameLog())
        XCTAssertEqual(failed.lastConnect, .failed(EvenFailure(reason: .couldNotConnect, side: .right)))
        XCTAssertEqual(failed.attempts, 1)
        XCTAssertEqual(failed.left.phase, .disconnected)
        _ = machine.handle(.connectRequested(firstPairing: false), at: 2)
        _ = machine.handle(.disconnectRequested, at: 3)
        XCTAssertEqual(EvenReportRecord(machine: machine, frameLog: EvenFrameLog()).lastConnect, .disconnectedByWearer)
    }

    func testTheBrightnessIsSaid() {
        var machine = EvenSessionMachine(pageSession: 1)
        func lines() -> [String] { EvenReport.lines(for: EvenReportRecord(machine: machine, frameLog: EvenFrameLog())) }
        XCTAssertTrue(lines().contains("Text brightness: 5 of 5"))
        _ = machine.handle(.setBrightness(0), at: 0)
        XCTAssertTrue(lines().contains("Text brightness: 1 of 5"))
    }

    func testOnlyTheLastEightyFramesAreSent() {
        var log = EvenFrameLog()
        for index in 0..<400 { log.note("note \(index)", at: Double(index)) }
        XCTAssertEqual(log.entries.count, EvenFrameLog.capacity)
        let lines = EvenReport.lines(for: record(log: log.entries))
        XCTAssertTrue(lines.contains("Frame log (last 80):"))
        XCTAssertEqual(lines.last, "399.00 · note 399")
        XCTAssertFalse(lines.contains { $0.hasSuffix("note 319") })
    }

    // MARK: - What is withheld

    func testAnythingShapedLikeAnIdentifierIsWithheld() {
        let identifiers: [String] = ["TESTSERIAL0042", "8D3C1F52-0B7E-4B0A-9C55-1F0A7E2D9C11", "AA:BB:CC:DD:EE:0F",
                                     "aa-bb-cc-dd-ee-0f"]
        for identifier in identifiers {
            XCTAssertTrue(EvenReport.holdsIdentifier("temple \(identifier) seen"), identifier)
            let withheld = EvenReport.withholdIdentifiers("temple \(identifier) seen")
            XCTAssertEqual(withheld, "temple [withheld] seen")
        }
        var log = EvenFrameLog()
        log.note("serial TESTSERIAL0042", at: 1)
        let lines = EvenReport.lines(for: record(log: log.entries))
        XCTAssertFalse(lines.contains { $0.contains("TESTSERIAL0042") || EvenReport.holdsIdentifier($0) })
    }

    func testWhatTheReportSaysOfItselfIsNotTakenForAnIdentifier() {
        for line in EvenReport.lines(for: record()) { XCTAssertFalse(line.contains("[withheld]"), line) }
        var log = EvenFrameLog()
        log.record(.sent, .right, EvenFixture.bytes(EvenFixture.signInRequest), at: 1)
        XCTAssertFalse(EvenReport.lines(for: record(log: log.entries)).contains { $0.contains("[withheld]") })
    }

    func testThePagesTextNeverReachesTheLog() {
        let page = EvenHubPage(session: 1)
        let secret = "Private answer"
        let secretHex = EvenFrameLog.hex(Array(secret.utf8))
        let payloads: [[UInt8]] = [
            EvenHubCommands.createPage(page, text: secret, magic: 1),
            EvenHubCommands.updateText(page, text: secret, magic: 2),
            EvenHubCommands.rebuildPage(page, text: secret, magic: 3),
        ]
        for payload in payloads {
            for limit in [30, 244] {
                for frame in hubFrame(payload, limit: limit) {
                    let line = EvenFrameLog.describe(frame)
                    XCTAssertTrue(line.contains("bytes withheld"), line)
                    XCTAssertFalse(line.contains(String(secretHex.prefix(8))), line)
                }
            }
        }
    }

    func testCommandsWithNothingPersonalAreShown() {
        XCTAssertEqual(EvenFrameLog.describe(EvenFixture.bytes(EvenFixture.signInRequest)),
                       "80 flags 00 seq 7 08 04 10 2a 1a 04 08 01 10 03")
        XCTAssertEqual(EvenFrameLog.describe(EvenFixture.bytes(EvenFixture.heartbeatReply)),
                       "e0 flags 00 seq 7 08 0d 10 2a 7a 02 10 0c")
        XCTAssertEqual(EvenFrameLog.describe(EvenFixture.refusal(service: 0xE0, sequence: 4, code: 3)),
                       "e0 flags 06 seq 4 result 3")
    }

    func testAnUnknownCommandOrServiceIsOnlyMeasured() {
        let serial = EvenWire.number(1, 9) + EvenWire.text(3, "TESTSERIAL0042")
        for service in [EvenService.deviceSettings, 0x09] {
            let line = EvenFrameLog.describe(EvenFixture.frame(service: service, payload: serial))
            XCTAssertTrue(line.hasSuffix(", 18 bytes withheld"), line)
        }
        XCTAssertEqual(EvenFrameLog.describe([0x01, 0x02, 0x03]), "not a frame, 3 bytes, first 01")
        XCTAssertEqual(EvenFrameLog.describe([]), "not a frame, 0 bytes")
    }

    func testTheStableNamesAreStable() {
        XCTAssertEqual(EvenSignInOutcome.allCases.map(\.rawValue),
                       ["notTried", "inProgress", "signedIn", "noAnswer", "acknowledgedOnly", "pushedOnly", "refused",
                        "writeFailed", "dropped"])
        XCTAssertEqual(EvenLinkPhase.oneSideConnected(missing: .left).name, "oneSideConnected, left missing")
    }
}
