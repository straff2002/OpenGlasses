import Foundation

/// A frame from the glasses, routed by opcode to its typed reply (Plan IG P2).
///
/// Every parser below checks the length before reading a field (`docs/heycyan-protocol.md` §3.4:
/// some units send short replies), and none of them treats a missing byte as zero.
enum CaptureNotification: Equatable {
    case control(CaptureControlReply)
    case battery(HeyCyanBattery)
    case version(HeyCyanVersion)
    /// `0x40`. The SDK stores the frame and reads nothing; any `0x40` frame is the acknowledgement.
    case timeSyncAcknowledged
    /// `0x45`. No reply layout is known (a field report saw one byte).
    case heartbeatAcknowledged
    /// `0x44` / `0x46`: payload 1 = `01` on. Nil when the reply stops before that byte.
    case voiceWakeUp(on: Bool?)
    case wearingDetection(on: Bool?)
    case capability(HeyCyanCapability)
    case event(HeyCyanDeviceEvent)
    case photoBlock(HeyCyanPhotoBlock)
    case microphone(HeyCyanOpusFrame)
    /// A known opcode whose payload is too short for its layout.
    case malformed(opcode: UInt8, payload: [UInt8])
    /// An opcode we do not model.
    case unrecognised(opcode: UInt8, payload: [UInt8])

    static let deviceEventOpcode: UInt8 = 0x73
    static let microphoneOpcode: UInt8 = 0x59

    /// Interpret a decoded frame.
    static func from(_ packet: CapturePacket) -> CaptureNotification {
        let payload = packet.payload
        switch packet.command {
        case CaptureCommand.controlOpcode:
            return .control(CaptureControlReply.parse(payload))
        case CaptureCommand.batteryOpcode:
            return HeyCyanBattery.parse(payload).map(CaptureNotification.battery) ?? .malformed(opcode: packet.command, payload: payload)
        case CaptureCommand.versionOpcode:
            return HeyCyanVersion.parse(payload).map(CaptureNotification.version) ?? .malformed(opcode: packet.command, payload: payload)
        case CaptureCommand.timeSyncOpcode:
            return .timeSyncAcknowledged
        case CaptureCommand.heartbeatOpcode:
            return .heartbeatAcknowledged
        case CaptureCommand.voiceWakeUpOpcode:
            return .voiceWakeUp(on: payload.count > 1 ? payload[1] == 0x01 : nil)
        case CaptureCommand.wearingDetectionOpcode:
            return .wearingDetection(on: payload.count > 1 ? payload[1] == 0x01 : nil)
        case CaptureCommand.capabilityOpcode:
            return HeyCyanCapability.parse(payload).map(CaptureNotification.capability) ?? .malformed(opcode: packet.command, payload: payload)
        case deviceEventOpcode:
            return HeyCyanDeviceEvent.parse(payload).map(CaptureNotification.event) ?? .malformed(opcode: packet.command, payload: payload)
        case CaptureCommand.photoBlockOpcode:
            return HeyCyanPhotoBlock.parse(payload).map(CaptureNotification.photoBlock) ?? .malformed(opcode: packet.command, payload: payload)
        case microphoneOpcode:
            return .microphone(HeyCyanOpusFrame(payload: payload))
        default:
            return .unrecognised(opcode: packet.command, payload: payload)
        }
    }
}
