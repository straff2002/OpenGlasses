// The example frames in this file come from the glasses vendor's published protocol contract,
// Apache License 2.0, Copyright 2026 Hong Kong Even Realities Limited.

import Foundation
@testable import OpenGlasses

/// Example frames and small builders the Even G2 tests share.
enum EvenFixture {
    static let signInRequest = "aa21070c010180000804102a1a0408011003f203"
    static let signInPushForMagic42 = "aa12070a010180010804102a1a020801583e"
    static let signInAccepted = "aa12df0901018000080410c3011a006893"
    static let signInPush = "aa12430a01018001080410431a020801f88f"
    static let timeSyncRequest = "aa21071b01018020088001102a8208110880e2cfaa0610f2ffffffffffffffff01a7db"
    static let timeSyncReply = "aa12090a01018000088001102a8208009146"
    static let createPage = "aa21073d0101e0200800102a1a3508011a2c0818101818900420f00140084801520b6e61746976652d"
        + "746578745801620d48656c6c6f204576656e487562289959387b03af"
    static let createPageReply = "aa1207080101e0000801102a22002793"
    static let heartbeat = "aa2107080101e020080c102a7200e2bc"
    static let heartbeatReply = "aa12070a0101e000080d102a7a02100c3117"
    static let heartbeatEchoPayload = "080c10027a02100c"
    static let shutDownPage = "aa2107080101e0200809102a5a00fa10"
    static let shutDownPageReply = "aa12070a0101e000080a102a6202080a0d7a"
    static let click = "aa1207170101e00108026a11120f0801120b6e61746976652d746578743bb9"

    /// The contract's own page, for the frames above.
    static let contractPage = EvenHubPage(session: 123, containerName: "native-text")
    static let contractClock = EvenClock(epochSeconds: 1_700_000_000, offsetMinutes: -210)

    static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            out.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        return out
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// One request as the single packet the contract shows.
    static func requestHex(service: UInt8, flags: UInt8, sequence: UInt8 = 7, payload: [UInt8]) -> String? {
        guard let packets = EvenPacket.fragments(service: service, flags: flags, sequence: sequence,
                                                 payload: payload, maximumWriteLength: 244),
              packets.count == 1 else { return nil }
        return hex(packets[0].encoded())
    }

    /// A message from the glasses, as the frame it would arrive in.
    static func frame(service: UInt8, flags: UInt8 = 0, sequence: UInt8 = 200, payload: [UInt8]) -> [UInt8] {
        EvenPacket(type: EvenPacket.replyType, sequence: sequence, packetTotal: 1, packetSerial: 1,
                   service: service, flags: flags, body: payload, crc: CRC16CCITT.compute(payload)).encoded()
    }

    /// The glasses' transport refusing the request with this sequence number.
    static func refusal(service: UInt8, sequence: UInt8, code: UInt8) -> [UInt8] {
        EvenPacket(type: EvenPacket.replyType, sequence: sequence, packetTotal: 1, packetSerial: 1,
                   service: service, flags: code << 1, body: [], crc: nil).encoded()
    }

    /// A message as the reassembler hands it on.
    static func message(service: UInt8, notification: Bool = false, payload: [UInt8]) -> EvenMessage {
        EvenMessage(service: service, sequence: 200, resultCode: 0, isNotification: notification, payload: payload)
    }

    /// An example frame, decoded into its message.
    static func message(_ frame: String) -> EvenMessage? {
        var reassembler = EvenReassembler()
        return reassembler.append(bytes(frame), from: .right, at: 0)
    }

    static func signInAcceptedPayload(magic: UInt8) -> [UInt8] {
        EvenWire.number(1, 4) + EvenWire.number(2, UInt64(magic)) + EvenWire.bytes(3, [])
    }

    static func signInPushPayload(magic: UInt8 = 9) -> [UInt8] {
        EvenWire.number(1, 4) + EvenWire.number(2, UInt64(magic)) + EvenWire.bytes(3, EvenWire.number(1, 1))
    }

    static func timeSyncReplyPayload(magic: UInt8, result: UInt64 = 0) -> [UInt8] {
        EvenWire.number(1, 128) + EvenWire.number(2, UInt64(magic)) + EvenWire.bytes(128, EvenWire.number(3, result))
    }

    /// The answer to a display command. The numbers are the contract's.
    static func hubReplyPayload(_ kind: EvenHubCommands.Kind, magic: UInt8, result: UInt64? = nil) -> [UInt8] {
        let command: UInt64, field: UInt64, resultField: UInt64, success: UInt64
        switch kind {
        case .createPage: (command, field, resultField, success) = (1, 4, 1, 0)
        case .updateText: (command, field, resultField, success) = (6, 10, 1, 8)
        case .rebuildPage: (command, field, resultField, success) = (8, 8, 1, 6)
        case .shutDownPage: (command, field, resultField, success) = (10, 12, 1, 10)
        case .heartbeat: (command, field, resultField, success) = (13, 15, 2, 12)
        }
        return EvenWire.number(1, command) + EvenWire.number(2, UInt64(magic))
            + EvenWire.bytes(field, EvenWire.number(resultField, result ?? success))
    }

    /// Temple input on a page's text container.
    static func textEventPayload(type: UInt64, name: String = "answer", container: UInt64 = 1) -> [UInt8] {
        let event = EvenWire.number(1, container) + EvenWire.text(2, name) + EvenWire.number(3, type)
        return EvenWire.number(1, 2) + EvenWire.bytes(13, EvenWire.bytes(2, event))
    }

    /// A system message: temple input, or the page closing.
    static func systemEventPayload(type: UInt64, widget: UInt64? = nil, session: UInt64? = nil,
                                   source: UInt64 = 1) -> [UInt8] {
        var event = EvenWire.number(1, type) + EvenWire.number(2, source)
        if let widget { event += EvenWire.number(5, widget) }
        if let session { event += EvenWire.number(6, session) }
        return EvenWire.number(1, 2) + EvenWire.bytes(13, EvenWire.bytes(3, event))
    }
}
