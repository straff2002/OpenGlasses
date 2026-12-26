import XCTest
@testable import OpenGlasses

/// Plan OZ — EYEVUE frames, commands and replies, against the frames published from real glasses
/// (`docs/eyevue-protocol.md`).
final class EyevueWireTests: XCTestCase {

    private func frames(_ channel: EyevueChannel, _ bytes: [UInt8]) -> [EyevueFrameAssembler.Output] {
        var assembler = EyevueFrameAssembler(channel)
        return assembler.append(bytes, at: 0)
    }

    func testTheRequestsAreThePublishedBytes() {
        XCTAssertEqual(EyevueCommand.battery.frame.encoded, [0xAB, 0x55, 0x00, 0x03, 0x17, 0x00, 0x17])
        XCTAssertEqual(EyevueCommand.photo.frame.encoded, [0xAB, 0x55, 0x00, 0x03, 0x22, 0x31, 0x53])
        XCTAssertEqual(EyevueCommand.versions.frame.encoded, [0xAB, 0x55, 0x00, 0x02, 0x55, 0x55])
    }

    func testTheClockIsTheWearersOwn() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        // 2026-12-26 08:30:15 UTC is 21:30:15 in Auckland.
        let date = Date(timeIntervalSince1970: 1_798_273_815)
        let clock = EyevueClock(date: date, timeZone: zone)
        XCTAssertEqual(clock.bytes, [26, 12, 26, 21, 30, 15])
        XCTAssertEqual(EyevueCommand.clock(clock).frame.encoded.count, 12)
    }

    /// Factory reset, forgetting the phone, firmware, Wi-Fi, "download finished" (which can delete media),
    /// live video, and the photo that is stored on the glasses.
    func testNothingHarmfulCanBeWritten() {
        for command: UInt8 in [0x14, 0x15, 0x39, 0x44, 0x63, 0x65, 0x67] {
            XCTAssertFalse(EyevueCommand.mayWrite(EyevueFrame(command: command, payload: [0])), "\(command)")
        }
        XCTAssertFalse(EyevueCommand.mayWrite(EyevueFrame(command: 0x22, payload: [0x30])))
        let all: [EyevueCommand] = [.clock(EyevueClock(date: Date())), .versions, .project, .abilities, .battery,
                                    .photo, .microphoneOn, .microphoneOff]
        XCTAssertEqual(Set(all.map(\.frame.command)), EyevueCommand.allowed)
        for command in all { XCTAssertTrue(EyevueCommand.mayWrite(command.frame), "\(command)") }
    }

    func testABatteryReplyIsRead() {
        let reply: [UInt8] = [0xAC, 0x55, 0x00, 0x05, 0x17, 0x38, 0x36, 0x00, 0x85]
        guard case .frame(let frame)? = frames(.command, reply).first else { return XCTFail("no frame") }
        XCTAssertEqual(EyevueNotification.from(frame), .battery(EyevueBattery(level: 86, isCharging: false)))
    }

    func testAPhotoStartIsRead() throws {
        let start: [UInt8] = [0x52, 0x58, 0x00, 0x07, 0x97, 0x00, 0x00, 0x2F, 0xB8, 0x02, 0x80, 0x58, 0x52]
        guard case .frame(let frame)? = frames(.photo, start).first else { return XCTFail("no frame") }
        XCTAssertEqual(try XCTUnwrap(EyevuePhotoTransfer(start: frame)).announced, 12216)
    }

    func testAFrameSplitAnywhereComesOutWhole() {
        let frame = EyevueFrame(command: 0x64, payload: Array("T1".utf8) + [0, 0] + Array("0313".utf8))
        let bytes = frame.wrapped(header: [0xAC, 0x55], footer: [])
        for cut in 1..<bytes.count {
            var assembler = EyevueFrameAssembler(.command)
            XCTAssertEqual(assembler.append(Array(bytes[..<cut]), at: 0), [], "cut at \(cut)")
            XCTAssertEqual(assembler.append(Array(bytes[cut...]), at: 0.1), [.frame(frame)], "cut at \(cut)")
        }
    }

    func testNoiseAndDamageArePassedOver() {
        let good = EyevueFrame(command: 0x17, payload: [0x38, 0x36, 0x00])
        let bytes = good.wrapped(header: [0xAC, 0x55], footer: [])
        var damaged = bytes
        damaged[6] ^= 0xFF
        XCTAssertEqual(frames(.command, [0x01, 0x02] + bytes + bytes), [.skipped(2), .frame(good), .frame(good)])
        XCTAssertEqual(frames(.command, damaged + bytes), [.skipped(9), .frame(good)])
        // A length that would hold up everything after it.
        XCTAssertEqual(frames(.command, [0xAC, 0x55, 0xFF, 0xFF] + bytes), [.skipped(4), .frame(good)])
    }

    func testAPartialFrameDoesNotSwallowTheNextOne() {
        let good = EyevueFrame(command: 0x59, payload: [])
        var assembler = EyevueFrameAssembler(.command)
        XCTAssertEqual(assembler.append([0xAC, 0x55, 0x00, 0x05, 0x17], at: 0), [])
        XCTAssertEqual(assembler.append(good.wrapped(header: [0xAC, 0x55], footer: []), at: 5),
                       [.skipped(5), .frame(good)])
    }

    func testReplies() {
        func read(_ command: UInt8, _ payload: [UInt8]) -> EyevueNotification {
            .from(EyevueFrame(command: command, payload: payload))
        }
        XCTAssertEqual(read(0x17, [6, 5, 1]), .battery(EyevueBattery(level: 65, isCharging: true)))
        XCTAssertEqual(read(0x17, [0x3A, 0x30, 0]), .battery(EyevueBattery(level: 100, isCharging: false)))
        XCTAssertEqual(read(0x17, [0x3F, 0x3F, 0]), .other(0x17), "not two digits")
        XCTAssertEqual(read(0x53, [1, 42]), .battery(EyevueBattery(level: 42, isCharging: true)))
        XCTAssertEqual(read(0x53, [1, 200]), .other(0x53))
        XCTAssertEqual(read(0x55, [1, 5, 4, 1, 3, 4, 2]),
                       .versions(EyevueVersions(bluetooth: "1.5.4", cameraProcessor: "1.3.4", device: 2)))
        XCTAssertEqual(read(0x55, [1, 5]), .other(0x55))
        XCTAssertEqual(read(0x64, [0x54, 0x31, 0, 0, 0x30, 0x33, 0x31, 0x33]), .project("T1", customer: "0313"))
        XCTAssertEqual(read(0x64, [0x54, 0x3A, 0, 0, 0x30, 0x33, 0x31, 0x33]), .other(0x64), "letters and digits only")
        XCTAssertEqual(read(0x95, [0, 0, 4, 0x0A]), .abilities(0x40A))
        XCTAssertEqual(read(0x22, [1]), .photoAnswered(accepted: true))
        XCTAssertEqual(read(0x46, [1, 2]), .audio(Data([1, 2])))
        XCTAssertEqual(read(0x45, []), .other(0x45))
    }

    func testNamesAreAHint() {
        for name in ["E09-5DD9", "CY03-1466", "M98", "M98-A1", "eyevue"] {
            XCTAssertTrue(EyevueGATT.nameSuggestsFamily(name), name)
        }
        for name in [nil, "", "E09", "E09-5DDG", "E09-5DD91", "CY 01_A1B2", "M08T_1", "AirPods Pro", "JBL Flip 5"] {
            XCTAssertFalse(EyevueGATT.nameSuggestsFamily(name), name ?? "nil")
        }
    }

    func testAnotherMakersGlassesAreKnownByTheirService() {
        XCTAssertEqual(GlassesServiceHint.family(for: ["180F", "AA12", "AE00"]), .eyevue)
        XCTAssertEqual(GlassesServiceHint.family(for: [HeyCyanDiscovery.serialService.lowercased()]), .heyCyan)
        XCTAssertNil(GlassesServiceHint.family(for: ["180A", "180F"]))
    }

    /// Photos and sound never reach the log, and nor does much of anything unknown.
    func testTheLogWithholdsContents() {
        let block = EyevueFrame(command: 0x98, payload: [0, 0, 0, 0] + [UInt8](repeating: 0xAB, count: 496))
        XCTAssertEqual(EyevueFrameLog.describe(block, on: .photo), "photo 98 len 500 496 bytes withheld")
        let audio = EyevueFrame(command: 0x46, payload: [UInt8](repeating: 0xCD, count: 40))
        XCTAssertEqual(EyevueFrameLog.describe(audio, on: .command), "46 len 40 audio withheld")
        let unknown = EyevueFrame(command: 0x3B, payload: Array("hotspot-name".utf8))
        XCTAssertEqual(EyevueFrameLog.describe(unknown, on: .command), "3b len 12 68 6f 74 73 … 8 bytes withheld")
    }
}
