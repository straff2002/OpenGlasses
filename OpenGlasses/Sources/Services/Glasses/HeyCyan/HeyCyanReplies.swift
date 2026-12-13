import Foundation

// Plan IG P2 — typed replies from HeyCyan-family glasses. Layouts from `docs/heycyan-protocol.md`;
// offsets below are payload offsets (the spec's "frame byte n" minus 6). Every parser checks the
// length first and returns nil (→ `CaptureNotification.malformed`) rather than reading past the end.

/// `0x42` battery reply (SDK): payload 0 = level 0–100, payload 1 = `01` charging. The SDK accepts a
/// level-only reply; so do we, with `isCharging` nil rather than false. The same layout answers
/// both request forms (`00 00` and `01`); a field report shows `64 01` (100 %, charging).
struct HeyCyanBattery: Equatable, Sendable {
    let level: UInt8
    let isCharging: Bool?

    /// A level over 100 is kept as read and flagged, not clamped: a wrong reading must stay visible.
    var isPlausible: Bool { level <= 100 }

    static func parse(_ payload: [UInt8]) -> HeyCyanBattery? {
        guard let level = payload.first else { return nil }
        return HeyCyanBattery(level: level, isCharging: payload.count > 1 ? payload[1] == 0x01 : nil)
    }
}

/// `0x43` version reply (Wire; SDK agrees): payload 0 one byte (never read), payload 1–8 four
/// little-endian lengths — Bluetooth firmware, Bluetooth hardware, Wi-Fi firmware, Wi-Fi hardware —
/// then the four strings back to back, UTF-8. Arrives in 20-byte pieces; the frame assembler has
/// already joined them. Answered even on a locked unit, which is why the session asks it first.
///
/// Parsed defensively (a field report saw an 87-byte reply): a length that runs past the end
/// takes what is there and marks the reply `isTruncated`, instead of discarding the strings.
struct HeyCyanVersion: Equatable, Sendable {
    let bluetoothFirmware: String
    let bluetoothHardware: String
    let wiFiFirmware: String
    let wiFiHardware: String
    let isTruncated: Bool

    /// The "AQC" sub-family needs different Wi-Fi transfer commands (§1.3). Recorded now, used by
    /// the transfer phase.
    var isAQCSubFamily: Bool { bluetoothFirmware.hasPrefix("AQC") }

    static func parse(_ payload: [UInt8]) -> HeyCyanVersion? {
        guard payload.count >= 9 else { return nil }
        let lengths = (0..<4).map { Int(payload[1 + 2 * $0]) | (Int(payload[2 + 2 * $0]) << 8) }
        var cursor = 9
        var strings: [String] = []
        var truncated = false
        for length in lengths {
            let end = min(cursor + length, payload.count)
            if cursor + length > payload.count { truncated = true }
            let slice = cursor < end ? Array(payload[cursor..<end]) : []
            strings.append(Self.trimmed(slice))
            cursor = end
        }
        return HeyCyanVersion(bluetoothFirmware: strings[0], bluetoothHardware: strings[1],
                              wiFiFirmware: strings[2], wiFiHardware: strings[3], isTruncated: truncated)
    }

    private static func trimmed(_ bytes: [UInt8]) -> String {
        let text = String(decoding: bytes, as: UTF8.self)
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0} ").union(.whitespacesAndNewlines))
    }
}

/// `0x47` feature-support reply (SDK; branches on length). Payload 1 = model; payload 2 = `01`
/// translation supported; payload 3 = `00` wearing detection supported (**zero means supported**;
/// assumed supported when absent, as the SDK does); payload 4 bit 0 = volume control. Payload 8 is
/// the capability byte a field report saw (`0xD0`); the SDK never reads it and its meaning is
/// unknown, so it is kept raw.
struct HeyCyanCapability: Equatable, Sendable {
    let model: UInt8
    let supportsTranslation: Bool?
    /// True when payload 3 is `00`, or when the reply stops before it (the SDK's assumption).
    let supportsWearingDetection: Bool
    let supportsVolumeControl: Bool?
    let capabilityByte: UInt8?

    static func parse(_ payload: [UInt8]) -> HeyCyanCapability? {
        guard payload.count >= 2 else { return nil }
        return HeyCyanCapability(
            model: payload[1],
            supportsTranslation: payload.count > 2 ? payload[2] == 0x01 : nil,
            supportsWearingDetection: payload.count > 3 ? payload[3] == 0x00 : true,
            supportsVolumeControl: payload.count > 4 ? (payload[4] & 0x01) == 0x01 : nil,
            capabilityByte: payload.count > 8 ? payload[8] : nil
        )
    }
}

/// `0x73` device event (§4.11). Type at payload 0, data from payload 1.
enum HeyCyanDeviceEvent: Equatable, Sendable {
    /// `01`: media files not yet synced (field report; the iOS SDK handles the type). Sent on connect.
    case unsyncedMediaCount(UInt8?)
    /// `02`: a photo was taken and its blocks can be requested. A field report measured the payload
    /// `02 00 NN 01 00`, NN looking like a block count; it is kept raw and **never** used as the
    /// count, which comes from the first block's header.
    case photoTaken(raw: [UInt8])
    /// `03`: wake word or AI button (`01` = activation). Also sent when the phone opens the
    /// microphone stream itself.
    case voiceActivated(active: Bool?)
    /// `04`: firmware-update progress.
    case otaProgress(percent: UInt8?, phase: UInt8?)
    /// `05`: battery push. Level at payload 1 here, not 0 as in the `0x42` reply.
    case battery(level: UInt8?, isCharging: Bool?)
    /// `07`: firmware-update result.
    case otaResult(success: Bool?)
    /// `08`: the glasses' Wi-Fi IPv4, in order (Wire). The reliable IP source.
    case wiFiIP([UInt8])
    /// `09`: Wi-Fi / peer-to-peer error, code and reason (`FF` common and usually harmless).
    case wiFiError(code: UInt8?, reason: UInt8?)
    /// `0A`: the glasses' own voice window ended (field report: about 5 s after `03 01`).
    case voiceWindowEnded
    /// `0B`: Wi-Fi chip temperature, °C.
    case wiFiTemperature(UInt8?)
    /// `0C`: voice broadcast paused.
    case voiceBroadcastPaused
    /// Any other type, `71` and `72` included (the vendor SDK branches on them; their meaning is
    /// not determined).
    case unknown(type: UInt8, data: [UInt8])

    static func parse(_ payload: [UInt8]) -> HeyCyanDeviceEvent? {
        guard let type = payload.first else { return nil }
        let data = Array(payload.dropFirst())
        func byte(_ index: Int) -> UInt8? { index < data.count ? data[index] : nil }
        switch type {
        case 0x01: return .unsyncedMediaCount(byte(0))
        case 0x02: return .photoTaken(raw: payload)
        case 0x03: return .voiceActivated(active: byte(0).map { $0 == 0x01 })
        case 0x04: return .otaProgress(percent: byte(0), phase: byte(1))
        case 0x05: return .battery(level: byte(0), isCharging: byte(1).map { $0 == 0x01 })
        case 0x07: return .otaResult(success: byte(0).map { $0 == 0x01 })
        case 0x08:
            guard data.count >= 4 else { return .unknown(type: type, data: data) }
            return .wiFiIP(Array(data[0..<4]))
        case 0x09: return .wiFiError(code: byte(0), reason: byte(1))
        case 0x0A: return .voiceWindowEnded
        case 0x0B: return .wiFiTemperature(byte(0))
        case 0x0C: return .voiceBroadcastPaused
        default: return .unknown(type: type, data: data)
        }
    }
}

/// `0xFD` photo block (Wire; SDK agrees): payload 0 one byte (`01` seen, never read), payload 1–2
/// total blocks LE16, payload 3–4 this block's index LE16, payload 5… JPEG data. Measured bodies are
/// 1013 bytes except the last.
struct HeyCyanPhotoBlock: Equatable, Sendable {
    let total: UInt16
    let index: UInt16
    let data: [UInt8]

    static let headerLength = 5

    static func parse(_ payload: [UInt8]) -> HeyCyanPhotoBlock? {
        guard payload.count >= headerLength else { return nil }
        return HeyCyanPhotoBlock(
            total: UInt16(payload[1]) | (UInt16(payload[2]) << 8),
            index: UInt16(payload[3]) | (UInt16(payload[4]) << 8),
            data: Array(payload[headerLength...])
        )
    }
}

/// `0x59` microphone frame: a whole number of 40-byte Opus packets (TOC `0x4B` = SILK wideband,
/// 20 ms, mono; decode at 16 kHz). Seen as one packet per frame, ~50 frames a second. Packets are
/// passed on exactly as received: never trimmed of trailing zeros, never de-duplicated — silence
/// is a run of identical packets.
struct HeyCyanOpusFrame: Equatable, Sendable {
    static let packetLength = 40

    let packets: [Data]
    /// Bytes after the last whole packet. Non-zero means the frame was not n × 40; they are
    /// reported, not decoded.
    let leftoverBytes: Int

    init(payload: [UInt8]) {
        let whole = payload.count / Self.packetLength
        packets = (0..<whole).map {
            Data(payload[($0 * Self.packetLength)..<(($0 + 1) * Self.packetLength)])
        }
        leftoverBytes = payload.count - whole * Self.packetLength
    }
}
