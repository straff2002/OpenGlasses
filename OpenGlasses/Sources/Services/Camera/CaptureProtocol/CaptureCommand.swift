import Foundation

/// Every request this app may send to HeyCyan-family glasses, typed (Plan IG P2; replaces the
/// Plan CQ P4 reconstruction).
///
/// Each case's bytes come from `docs/heycyan-protocol.md`, and each carries its confidence there:
/// **Wire** (seen on the wire), **SDK** (read from the vendor SDK's request builder), **field report**
/// (another client's hardware capture), or **inferred**. Inferred requests are exposed so a tester
/// can try them from the diagnostics screen, and are never sent by the session on its own
/// (``isInferred``).
///
/// # What this type refuses to build
///
/// There is deliberately no raw "opcode + bytes" case. The do-not-send list (``refusal(for:)``) is
/// enforced twice: no case here can produce those bytes, and the session's write path checks every
/// outgoing frame again, so a future case cannot add one by accident:
/// - firmware-update opcodes `0x01`–`0x06` and `0xFC`;
/// - control modes `05` (OTA), `0A` (factory reset), `0E` (restart) and `0F` (Wi-Fi peer-to-peer
///   reset);
/// - any delete-media command (none is verified on the wire);
/// - the authorisation exchange (`0x71`/`0x72`), which belongs to the vendor and which this app
///   never imitates or works around.
///
/// The previous reconstruction's livestream opcode (`0x67`) is gone: the spec has no livestream
/// start over BLE at all (§6), so nothing attests it.
enum CaptureCommand: Equatable {

    /// `0x40`, 9-byte payload (SDK layout). Sent first on every connection.
    case timeSync(HeyCyanTimeSync)
    /// `0x41`, always `02 …` (SDK structure; every known request is a set).
    case control(ControlRequest)
    /// `0x42`. SDK form `00 00`; a field report sent `01`.
    case battery(ReadForm)
    /// `0x43`. SDK form `00 00`; a field report sent `01`. Answered even on a locked unit.
    case version(ReadForm)
    /// `0x45`, the microphone-stream keep-alive. SDK form `<mode> 01`; a field report sent it
    /// empty (`bc 45 00 00 ff ff`). Mode 7 while the microphone stream runs.
    case heartbeat(mode: UInt8, form: ReadForm)
    /// `0x44` onboard voice wake-up (SDK): read `01 00`, set `02 01` / `02 00`. Not sent by the
    /// session: turning the glasses' own wake word on hands their microphone to their own voice
    /// mode, which locks the camera out.
    case voiceWakeUp(Setting)
    /// `0x46` wearing detection (SDK): read `01 00`, set `02 01` / `02 00`.
    case wearingDetection(Setting)
    /// `0x47` feature support ("device config"). SDK form `01 00` (agrees with a field report);
    /// a field report also sent `01`.
    case capability(ReadForm)
    /// `0xFD`, request one photo block: `01 <index LE16>` (Wire; SDK agrees). The glasses read the
    /// index at payload offset 1; offset 0 is `01`, as the SDK sends it.
    case photoBlock(index: UInt16)

    /// Which of two observed forms of a read request to send. The SDK's is the default; the short
    /// form is what another client sent on hardware. A diagnostics toggle chooses — never a silent
    /// fallback, so a reply can always be attributed to the form that asked for it.
    enum ReadForm: String, Equatable, CaseIterable, Sendable {
        case sdk
        case short
    }

    /// A read or a set, for the settings that have both.
    enum Setting: Equatable {
        case read
        case set(Bool)

        var payload: [UInt8] {
            switch self {
            case .read: return [0x01, 0x00]
            case .set(let on): return [0x02, on ? 0x01 : 0x00]
            }
        }
    }

    /// The `0x41` control requests. Every payload begins `02` (set), the only direction any client
    /// has been seen to send; `01` (read) is inferred from the other settings and not used.
    enum ControlRequest: Equatable {
        /// `02 01 <mode>`. Wire for 01, 04, 06, 09; Android notes for 0B, 0F; inferred for the rest.
        case setMode(HeyCyanMode)
        /// `02 01 06 q q` — AI photo with a quality (Wire). On iOS the glasses shoot on this alone
        /// (spec §4.3 B), which is why it is the default capture path.
        case aiPhoto(quality: HeyCyanPhotoQuality)
        /// `02 04` — media counts. Field report: a working pure-BLE client sends this on connect;
        /// the reply layout is SDK (§4.7). Also the harmless re-probe of the authorisation lock.
        case readMediaCounts
        /// `02 03` — the glasses' Wi-Fi IP. **Inferred** request (§4.8); exposed, never sent by the
        /// session. A field report also sends it every 10 s to keep a Wi-Fi session alive, which
        /// belongs to the (unbuilt) transfer phase.
        case readWiFiIP

        var payload: [UInt8] {
            switch self {
            case .setMode(let mode): return [0x02, 0x01, mode.rawValue]
            case .aiPhoto(let quality): return [0x02, 0x01, HeyCyanMode.aiPhoto.rawValue, quality.rawValue, quality.rawValue]
            case .readMediaCounts: return [0x02, 0x04]
            case .readWiFiIP: return [0x02, 0x03]
            }
        }
    }

    // MARK: - Opcodes

    static let timeSyncOpcode: UInt8 = 0x40
    static let controlOpcode: UInt8 = 0x41
    static let batteryOpcode: UInt8 = 0x42
    static let versionOpcode: UInt8 = 0x43
    static let voiceWakeUpOpcode: UInt8 = 0x44
    static let heartbeatOpcode: UInt8 = 0x45
    static let wearingDetectionOpcode: UInt8 = 0x46
    static let capabilityOpcode: UInt8 = 0x47
    static let photoBlockOpcode: UInt8 = 0xFD

    var opcode: UInt8 {
        switch self {
        case .timeSync: return Self.timeSyncOpcode
        case .control: return Self.controlOpcode
        case .battery: return Self.batteryOpcode
        case .version: return Self.versionOpcode
        case .heartbeat: return Self.heartbeatOpcode
        case .voiceWakeUp: return Self.voiceWakeUpOpcode
        case .wearingDetection: return Self.wearingDetectionOpcode
        case .capability: return Self.capabilityOpcode
        case .photoBlock: return Self.photoBlockOpcode
        }
    }

    var payload: [UInt8] {
        switch self {
        case .timeSync(let sync): return sync.payload
        case .control(let request): return request.payload
        case .battery(let form), .version(let form):
            return form == .sdk ? [0x00, 0x00] : [0x01]
        case .heartbeat(let mode, let form):
            return form == .sdk ? [mode, 0x01] : []
        case .voiceWakeUp(let setting), .wearingDetection(let setting):
            return setting.payload
        case .capability(let form):
            return form == .sdk ? [0x01, 0x00] : [0x01]
        case .photoBlock(let index):
            return [0x01, UInt8(truncatingIfNeeded: index), UInt8(truncatingIfNeeded: index >> 8)]
        }
    }

    /// Whether the request's wire form is inferred rather than seen. The session never sends one
    /// of these by itself.
    var isInferred: Bool {
        switch self {
        case .control(.readWiFiIP): return true
        case .control(.setMode(let mode)): return !mode.isWireAttested
        default: return false
        }
    }

    /// The frame to write, or the reason it may not be written.
    func packet() throws -> CapturePacket {
        let packet = CapturePacket(command: opcode, payload: payload)
        if let refusal = Self.refusal(for: packet) { throw refusal }
        return packet
    }

    // MARK: - The do-not-send list

    /// Why a frame must never be written, or nil when it may be.
    enum Refusal: Error, Equatable {
        /// Firmware-update opcodes (`0x01`–`0x06`, `0xFC`).
        case firmwareUpdate(opcode: UInt8)
        /// Control modes that update, wipe or restart the glasses.
        case destructiveMode(UInt8)
        /// The vendor's authorisation and bind opcodes. Never imitated.
        case authorisation(opcode: UInt8)
        /// A `0x41` payload that does not begin with `02`. Every observed control request does.
        case controlNotASet
    }

    /// Checked on every outgoing frame by the session's write path, not only here.
    static func refusal(for packet: CapturePacket) -> Refusal? {
        switch packet.command {
        case 0x01...0x06, 0xFC:
            return .firmwareUpdate(opcode: packet.command)
        case 0x71, 0x72:
            return .authorisation(opcode: packet.command)
        case controlOpcode:
            guard packet.payload.first == 0x02 else { return .controlNotASet }
            if packet.payload.count >= 3, packet.payload[1] == 0x01,
               HeyCyanMode.neverSent.contains(packet.payload[2]) {
                return .destructiveMode(packet.payload[2])
            }
            return nil
        default:
            return nil
        }
    }
}

/// `QCOperatorDeviceMode`, the values of a `0x41` work-mode request (`docs/heycyan-protocol.md`
/// §4.2).
enum HeyCyanMode: UInt8, CaseIterable, Sendable {
    case unknown = 0x00
    case photo = 0x01
    case videoStart = 0x02
    case videoStop = 0x03
    case transfer = 0x04
    case ota = 0x05
    case aiPhoto = 0x06
    case speechRecognition = 0x07
    case audioRecordingStart = 0x08
    case transferStop = 0x09
    case factoryReset = 0x0A
    case speechRecognitionStop = 0x0B
    case audioRecordingStop = 0x0C
    case findDevice = 0x0D
    case restart = 0x0E
    case restartWiFiPeerToPeer = 0x0F
    case voicePlaybackStart = 0x10
    case voicePlaybackStop = 0x11
    case translationStart = 0x12
    case translationStop = 0x13

    /// Modes this app never sends, whatever asks (§ do-not-send list).
    static let neverSent: Set<UInt8> = [
        HeyCyanMode.ota.rawValue, HeyCyanMode.factoryReset.rawValue,
        HeyCyanMode.restart.rawValue, HeyCyanMode.restartWiFiPeerToPeer.rawValue,
    ]

    /// `02 01 <mode>` has been written raw by open code, or named in a client's notes (§4.2).
    /// Mode 07 (speech recognition) stays inferred here even though another client uses it: the
    /// microphone stream (`HeyCyanMicrophoneStream`) is the one place that sends it, knowingly,
    /// and only when the wearer starts it from the diagnostics screen.
    var isWireAttested: Bool {
        switch self {
        case .photo, .transfer, .aiPhoto, .transferStop, .speechRecognitionStop,
             .restartWiFiPeerToPeer:
            return true
        default:
            return false
        }
    }
}

/// AI-photo quality, `q` in `02 01 06 q q` (Wire). Measured: "smooth" (2) gave a 512×384 JPEG of
/// about 22 KB; "clearer" (4) 640×480, ~66 KB; the smallest 320×240; one quality step up took
/// 12–23 s on one unit (field reports).
enum HeyCyanPhotoQuality: UInt8, CaseIterable, Sendable {
    case instant = 0
    case quick = 1
    case smooth = 2
    case fine = 3
    case clearer = 4
    case detailed = 5
}
