import Foundation
import XCTest
@testable import OpenGlasses

/// Plan OC P2 — the HeyCyan section of the support report: what it prints, the caps, and that no
/// identifier (a peripheral UUID, a Bluetooth or Wi-Fi address) ever leaves in it.
final class HeyCyanReportTests: XCTestCase {

    private let peripheral = "1B2C3D4E-5F60-4A7B-8C9D-0E1F2A3B4C5D"
    private let address = "A4:C1:38:0F:22:9E"

    private func record(captures: [HeyCyanCaptureAttempt] = [], frameLog: [HeyCyanFrameLog.Entry] = [],
                        deviceInformation: String? = nil) -> HeyCyanReportRecord {
        HeyCyanReportRecord(
            cameraIsTheseGlasses: true, phase: .ready, lock: .locked, lockSource: .checkAgain, lockChecks: 2,
            version: HeyCyanVersion(bluetoothFirmware: "1.0.3.12", bluetoothHardware: "W1", wiFiFirmware: "2.1.0.4",
                                    wiFiHardware: "WF", isTruncated: false),
            deviceInformation: deviceInformation, battery: HeyCyanBattery(level: 76, isCharging: true), modelByte: 0x1A,
            maximumWriteLength: 244, writeType: "withoutResponse", lastConnect: .ready,
            captures: captures, frameLog: frameLog)
    }

    func testNoRecordPrintsNothing() {
        XCTAssertTrue(HeyCyanReport.lines(for: nil).isEmpty, "Meta's glasses chosen: no section")
    }

    func testTheSectionCarriesTheReadingsATesterSendsBack() {
        let lines = HeyCyanReport.lines(for: record(captures: [
            HeyCyanCaptureAttempt(quality: 2, strategy: "single", blocks: 12, seconds: 5.04, outcome: .photo(bytes: 22_528)),
            HeyCyanCaptureAttempt(quality: 2, strategy: "single", blocks: nil, seconds: 8, outcome: .failed(reason: "locked")),
        ]))
        let text = lines.joined(separator: "\n")
        XCTAssertEqual(lines.first, "HeyCyan glasses (early support, not yet tested by us)")
        for expected in ["Camera in this run: these glasses", "Link: ready; last connect: ready",
                         "Lock: locked, learnt from: checkAgain; checks pressed: 2",
                         "Bluetooth firmware: 1.0.3.12", "Wi-Fi firmware: 2.1.0.4", "Battery: 76, charging",
                         "Model byte: 1a", "Write length: 244 bytes, withoutResponse", "Photo attempts (2):",
                         "22528 bytes, 12 blocks, 5.0 s", "failed locked, no blocks, 8.0 s"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
        XCTAssertFalse(text.contains("[withheld]"), "a dotted firmware version is not an address")
    }

    func testTheCameraLineSaysWhenItFollowsAtTheNextLaunch() {
        var pending = record()
        pending.cameraIsTheseGlasses = false
        XCTAssertTrue(HeyCyanReport.lines(for: pending).contains("Camera in this run: not these glasses until the next launch"))
    }

    /// The no-identifier test: identifiers planted in every free-text field come out withheld.
    func testNoIdentifierLeavesInTheReport() {
        let planted = [
            HeyCyanFrameLog.Entry(id: 0, at: 1.5, direction: .note, text: "connect \(peripheral)"),
            HeyCyanFrameLog.Entry(id: 1, at: 1.6, direction: .received, text: "address \(address)"),
            HeyCyanFrameLog.Entry(id: 2, at: 1.7, direction: .received, text: "a4-c1-38-0f-22-9e"),
            HeyCyanFrameLog.Entry(id: 3, at: 1.8, direction: .sent, text: "bc 41 02 00 02 01 06"),
        ]
        let lines = HeyCyanReport.lines(for: record(
            captures: [HeyCyanCaptureAttempt(quality: 2, strategy: peripheral, blocks: 1, seconds: 1,
                                             outcome: .failed(reason: address))],
            frameLog: planted, deviceInformation: "serial \(address) id \(peripheral)"))
        for line in lines {
            XCTAssertFalse(HeyCyanReport.holdsIdentifier(line), line)
            XCTAssertFalse(line.contains(peripheral), line)
            XCTAssertFalse(line.uppercased().contains("A4:C1:38"), line)
        }
        XCTAssertTrue(lines.contains { $0.contains("bc 41 02 00 02 01 06") }, "hex frames stay")
        XCTAssertTrue(lines.contains { $0.contains("[withheld]") })
    }

    func testTheFrameLogIsCappedNewestLast() {
        let log = (0..<300).map { HeyCyanFrameLog.Entry(id: $0, at: Double($0), direction: .sent, text: "f\($0)") }
        let lines = HeyCyanReport.lines(for: record(frameLog: log))
        XCTAssertTrue(lines.contains("Frame log (last \(HeyCyanReport.frameLogLines)):"))
        let frames = lines.filter { $0.contains(" f") && $0.contains("→") }
        XCTAssertEqual(frames.count, HeyCyanReport.frameLogLines)
        XCTAssertTrue(frames.last?.hasSuffix("f299") == true)
    }

    func testTheAttemptLogKeepsTheLastTen() {
        var log = HeyCyanCaptureAttemptLog()
        for index in 0..<25 {
            log.record(HeyCyanCaptureAttempt(quality: 2, strategy: "single", blocks: nil, seconds: Double(index),
                                             outcome: .photo(bytes: index)))
        }
        XCTAssertEqual(log.attempts.count, HeyCyanCaptureAttemptLog.capacity)
        XCTAssertEqual(log.attempts.first?.outcome, .photo(bytes: 15))
        XCTAssertEqual(log.attempts.last?.outcome, .photo(bytes: 24))
    }
}

/// Plan OC P2 — the "What to try" list: stable ids, ticks kept in order, unknown ids dropped.
final class HeyCyanTryListTests: XCTestCase {

    func testTheItemsAreUniqueAndCoverTheHardwareQuestions() {
        let ids = HeyCyanTryList.items.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids, ["pair", "lock", "photo", "twoPhotos", "assistant", "liveVideo", "outOfRange", "restart"])
        for item in HeyCyanTryList.items {
            XCTAssertFalse(item.title.isEmpty)
            XCTAssertFalse(item.detail.isEmpty)
            XCTAssertFalse(item.detail.lowercased().contains("beta"))
        }
    }

    func testTickingAndUntickingKeepsTheListOrder() {
        var stored: [String] = []
        stored = HeyCyanTryList.toggled("photo", in: HeyCyanTryList.ticked(from: stored))
        stored = HeyCyanTryList.toggled("pair", in: HeyCyanTryList.ticked(from: stored))
        XCTAssertEqual(stored, ["pair", "photo"])
        stored = HeyCyanTryList.toggled("photo", in: HeyCyanTryList.ticked(from: stored))
        XCTAssertEqual(stored, ["pair"])
    }

    func testStoredIdsTheListNoLongerHasAreDropped() {
        XCTAssertEqual(HeyCyanTryList.ticked(from: ["pair", "gone"]), ["pair"])
        XCTAssertEqual(HeyCyanTryList.ticked(from: nil), [])
    }
}
