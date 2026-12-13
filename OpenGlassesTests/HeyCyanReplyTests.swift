import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P2 — reply parsing, bounds-checked: battery, version, capability, device events, photo
/// block headers and microphone frames.
final class HeyCyanReplyTests: XCTestCase {

    func testBatteryFullLevelOnlyAndEmpty() {
        XCTAssertEqual(HeyCyanBattery.parse([0x64, 0x01]), HeyCyanBattery(level: 100, isCharging: true))
        XCTAssertEqual(HeyCyanBattery.parse([0x32, 0x00]), HeyCyanBattery(level: 50, isCharging: false))
        XCTAssertEqual(HeyCyanBattery.parse([0x32]), HeyCyanBattery(level: 50, isCharging: nil),
                       "a level-only reply is accepted; charging is unknown, not false")
        XCTAssertNil(HeyCyanBattery.parse([]))
        XCTAssertFalse(HeyCyanBattery(level: 180, isCharging: nil).isPlausible)
    }

    private func versionPayload(_ strings: [String], lengths: [Int]? = nil) -> [UInt8] {
        let data = strings.map { Array($0.utf8) }
        let declared = lengths ?? data.map(\.count)
        var payload: [UInt8] = [0x00]
        for length in declared { payload += [UInt8(length & 0xFF), UInt8(length >> 8)] }
        return payload + data.flatMap { $0 }
    }

    func testVersionReplyFourStringsTrimmed() {
        let payload = versionPayload(["AQC14M08_1.00\0\0", "M08_V1.0 ", "WIFI_2.00", "W1"])
        let version = HeyCyanVersion.parse(payload)
        XCTAssertEqual(version?.bluetoothFirmware, "AQC14M08_1.00")
        XCTAssertEqual(version?.bluetoothHardware, "M08_V1.0")
        XCTAssertEqual(version?.wiFiFirmware, "WIFI_2.00")
        XCTAssertEqual(version?.wiFiHardware, "W1")
        XCTAssertEqual(version?.isTruncated, false)
        XCTAssertEqual(version?.isAQCSubFamily, true)
    }

    func testVersionReplyThatRunsShortKeepsWhatIsThere() {
        let payload = versionPayload(["A02S_1.00.37", "A02S_V1.0", "", ""], lengths: [12, 9, 40, 40])
        let version = HeyCyanVersion.parse(payload)
        XCTAssertEqual(version?.bluetoothFirmware, "A02S_1.00.37")
        XCTAssertEqual(version?.bluetoothHardware, "A02S_V1.0")
        XCTAssertEqual(version?.wiFiFirmware, "")
        XCTAssertEqual(version?.isTruncated, true)
        XCTAssertNil(HeyCyanVersion.parse([0x00, 0x01, 0x00]), "too short for the four lengths")
    }

    func testCapabilityBranchesOnLength() {
        // The field report's 16-byte payload: model 9, translation, wearing supported, no volume, 0xD0.
        let report: [UInt8] = [0x01, 0x09, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0xD0, 0x00, 0, 0, 0, 0, 0, 0]
        XCTAssertEqual(HeyCyanCapability.parse(report),
                       HeyCyanCapability(model: 9, supportsTranslation: true, supportsWearingDetection: true,
                                         supportsVolumeControl: false, capabilityByte: 0xD0))
        // Zero means supported; one means not.
        XCTAssertEqual(HeyCyanCapability.parse([0x01, 0x02, 0x00, 0x01])?.supportsWearingDetection, false)
        // Short: wearing assumed supported, the rest unknown.
        let short = HeyCyanCapability.parse([0x01, 0x02])
        XCTAssertEqual(short?.supportsWearingDetection, true)
        XCTAssertNil(short?.supportsTranslation)
        XCTAssertNil(short?.supportsVolumeControl)
        XCTAssertNil(HeyCyanCapability.parse([0x01]))
    }

    func testEveryDeviceEventType() {
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x01, 0x01, 0, 0, 0, 0, 0, 0x01]), .unsyncedMediaCount(1))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x02, 0x00, 0x16, 0x01, 0x00]), .photoTaken(raw: [0x02, 0x00, 0x16, 0x01, 0x00]))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x02]), .photoTaken(raw: [0x02]))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x03, 0x01]), .voiceActivated(active: true))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x03]), .voiceActivated(active: nil))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x04, 50, 2]), .otaProgress(percent: 50, phase: 2))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x05, 77]), .battery(level: 77, isCharging: nil))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x05, 77, 1]), .battery(level: 77, isCharging: true))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x07, 1]), .otaResult(success: true))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x08, 192, 168, 31, 1]), .wiFiIP([192, 168, 31, 1]))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x08, 192, 168]), .unknown(type: 0x08, data: [192, 168]))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x09, 0xFF, 2]), .wiFiError(code: 0xFF, reason: 2))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x0A, 0x01]), .voiceWindowEnded)
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x0B, 70]), .wiFiTemperature(70))
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x0C]), .voiceBroadcastPaused)
        XCTAssertEqual(HeyCyanDeviceEvent.parse([0x71, 0x03]), .unknown(type: 0x71, data: [0x03]))
        XCTAssertNil(HeyCyanDeviceEvent.parse([]))
    }

    func testPhotoBlockHeader() {
        let block = HeyCyanPhotoBlock.parse([0x01, 0x16, 0x00, 0x03, 0x00, 0xAA, 0xBB])
        XCTAssertEqual(block, HeyCyanPhotoBlock(total: 22, index: 3, data: [0xAA, 0xBB]))
        XCTAssertEqual(HeyCyanPhotoBlock.parse([0x01, 0x01, 0x00, 0x00, 0x00])?.data, [])
        XCTAssertNil(HeyCyanPhotoBlock.parse([0x01, 0x01, 0x00, 0x00]))
    }

    func testOpusFramesSplitIntoFortyBytePacketsUntouched() {
        let packet = [0x4B, 0x41] + [UInt8](repeating: 0, count: 38)
        let one = HeyCyanOpusFrame(payload: packet)
        XCTAssertEqual(one.packets, [Data(packet)])
        XCTAssertEqual(one.leftoverBytes, 0)
        // Identical packets stay two packets; trailing zeros are kept.
        let two = HeyCyanOpusFrame(payload: packet + packet)
        XCTAssertEqual(two.packets, [Data(packet), Data(packet)])
        let uneven = HeyCyanOpusFrame(payload: packet + [0x4B])
        XCTAssertEqual(uneven.packets.count, 1)
        XCTAssertEqual(uneven.leftoverBytes, 1)
    }

    func testNotificationRoutingToTypedReplies() {
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x42, payload: [0x64, 0x01])),
                       .battery(HeyCyanBattery(level: 100, isCharging: true)))
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x73, payload: [0x02])),
                       .event(.photoTaken(raw: [0x02])))
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0xFD, payload: [0x01])),
                       .malformed(opcode: 0xFD, payload: [0x01]))
        XCTAssertEqual(CaptureNotification.from(CapturePacket(command: 0x45, payload: [0x00])), .heartbeatAcknowledged)
        if case .microphone(let frame) = CaptureNotification.from(CapturePacket(command: 0x59, payload: [UInt8](repeating: 1, count: 80))) {
            XCTAssertEqual(frame.packets.count, 2)
        } else {
            XCTFail("0x59 routes to the microphone")
        }
    }

    // MARK: - Frame log redaction

    func testTheFrameLogWithholdsPixelsVoiceAndHotspotCredentials() {
        let block = CapturePacket(command: 0xFD, payload: [0x01, 0x02, 0x00, 0x00, 0x00] + [UInt8](repeating: 0xEE, count: 100))
        let blockLine = HeyCyanFrameLog.describe(block)
        XCTAssertFalse(blockLine.contains("ee"), blockLine)
        XCTAssertTrue(blockLine.contains("block 0/2"))

        let audio = CapturePacket(command: 0x59, payload: [UInt8](repeating: 0x4B, count: 40))
        XCTAssertFalse(HeyCyanFrameLog.describe(audio).contains("4b"))

        let announcement = CapturePacket(command: 0x41, payload: [0x02, 0x01, 0x04, 0x01, 0x04, 0x00, 0x08, 0x00]
                                         + Array("SSID".utf8) + Array("PASSWORD".utf8))
        let line = HeyCyanFrameLog.describe(announcement)
        XCTAssertFalse(line.contains(HeyCyanFrameLog.hex(Array("PASSWORD".utf8))), line)
        XCTAssertTrue(line.contains("withheld"))

        var log = HeyCyanFrameLog()
        for index in 0..<(HeyCyanFrameLog.capacity + 10) { log.record(.note, "\(index)", at: 0) }
        XCTAssertEqual(log.entries.count, HeyCyanFrameLog.capacity)
        XCTAssertEqual(log.entries.first?.text, "10")
    }
}
