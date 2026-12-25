import Foundation

/// The Even G2 frame codec: what one Bluetooth write or notification holds. Pure, no I/O.
///
/// Source: the glasses vendor's published protocol contract (Plan OP). `EvenPacketTests` checks this
/// against the contract's example frames.
///
/// ```
/// [AA] [type] [sequence] [length] [total] [serial] [service] [flags] [body…] [crcLo crcHi]
/// ```
/// - `length` counts everything after the 8-byte header: the body, and the CRC where there is one.
/// - `total` / `serial` (from 1) split a long payload over packets that share `sequence`.
/// - The CRC covers the **whole payload**, never the header, and only the **last** packet carries it.
enum CRC16CCITT {
    /// CRC-16/CCITT-FALSE: init 0xFFFF, polynomial 0x1021, no reflection.
    static func compute(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1
            }
        }
        return crc
    }
}

/// The services this app speaks to on the glasses (header byte 7). Anything else that arrives is
/// framed and logged, and otherwise ignored.
enum EvenService {
    /// Sign-in, the role command and the clock.
    static let deviceSettings: UInt8 = 0x80
    /// The page on the lens and the temple input that comes back from it.
    static let evenHub: UInt8 = 0xE0
}

/// Header byte 8.
enum EvenFlags {
    /// The sign-in request and the role command.
    static let none: UInt8 = 0x00
    /// Display requests and the clock request.
    static let request: UInt8 = 0x20
    /// Set by the glasses on something they send unasked (sign-in done, a tap).
    static let notificationBit: UInt8 = 0x01
    /// Never set in a valid frame.
    static let reservedBits: UInt8 = 0xC0

    static func resultCode(_ flags: UInt8) -> UInt8 { (flags >> 1) & 0x0F }
}

struct EvenPacket: Equatable, Sendable {
    static let headerByte: UInt8 = 0xAA
    static let headerLength = 8
    static let crcLength = 2
    /// What this app sends. The glasses answer with a high nibble of 1.
    static let requestType: UInt8 = 0x21
    static let replyType: UInt8 = 0x12
    private static let replyLowNibbles: Set<UInt8> = [2, 4, 5]

    /// The most one logical payload may hold (the vendor's `maxLogicalPayloadBytes`).
    static let maximumPayloadLength = 32_768
    /// The shortest write that can carry one byte of payload beside the header and the CRC.
    static let minimumWriteLength = headerLength + crcLength + 1

    let type: UInt8
    let sequence: UInt8
    let packetTotal: UInt8
    let packetSerial: UInt8
    let service: UInt8
    let flags: UInt8
    let body: [UInt8]
    /// The whole payload's CRC, on the last packet only. Nil on a failure reply, which carries no
    /// payload to check.
    let crc: UInt16?

    var isFromGlasses: Bool { type != Self.requestType }
    var isNotification: Bool { flags & EvenFlags.notificationBit != 0 }
    var resultCode: UInt8 { EvenFlags.resultCode(flags) }
    var isLast: Bool { packetSerial == packetTotal }

    // MARK: - Encode / decode

    func encoded() -> [UInt8] {
        let length = body.count + (crc == nil ? 0 : Self.crcLength)
        var out: [UInt8] = [Self.headerByte, type, sequence, UInt8(truncatingIfNeeded: length)]
        out += [packetTotal, packetSerial, service, flags]
        out += body
        if let crc {
            out.append(UInt8(truncatingIfNeeded: crc & 0xFF))
            out.append(UInt8(truncatingIfNeeded: crc >> 8))
        }
        return out
    }

    /// Nil on malformed framing. A packet that is the whole message also has its CRC checked here;
    /// a split message is checked once it is whole (`EvenReassembler`).
    ///
    /// Bytes after the declared length are transport padding and are ignored. A frame shorter than
    /// it declares is refused.
    static func decode(_ bytes: [UInt8]) -> EvenPacket? {
        guard bytes.count >= headerLength, bytes[0] == headerByte else { return nil }
        let end = headerLength + Int(bytes[3])
        guard bytes.count >= end else { return nil }
        let type = bytes[1]
        guard type == requestType || (type >> 4 == 1 && replyLowNibbles.contains(type & 0x0F)) else { return nil }
        let total = bytes[4], serial = bytes[5], flags = bytes[7]
        guard total > 0, serial > 0, serial <= total, flags & EvenFlags.reservedBits == 0 else { return nil }

        var body = Array(bytes[headerLength..<end])
        var crc: UInt16?
        if EvenFlags.resultCode(flags) != 0 {
            // A failure may come with no payload and no CRC. Its code is all it says.
            body = []
        } else if serial == total {
            guard body.count >= crcLength else { return nil }
            let high = UInt16(body.removeLast())
            let low = UInt16(body.removeLast())
            crc = low | (high << 8)
            if total == 1, crc != CRC16CCITT.compute(body) { return nil }
        }
        return EvenPacket(type: type, sequence: bytes[2], packetTotal: total, packetSerial: serial,
                          service: bytes[6], flags: flags, body: body, crc: crc)
    }

    // MARK: - Splitting

    /// `payload` as packets no longer than `maximumWriteLength`, or nil where it cannot be sent:
    /// empty, too long, or a write length with no room for a payload.
    static func fragments(service: UInt8, flags: UInt8, sequence: UInt8, payload: [UInt8],
                          maximumWriteLength: Int) -> [EvenPacket]? {
        guard !payload.isEmpty, payload.count <= maximumPayloadLength,
              maximumWriteLength >= minimumWriteLength else { return nil }
        // Published by the vendor (`G2BusinessWire.swift`, line 47): `min(255, maximumWriteLength - 8)`.
        // The length byte tops out at 255, whatever the link would take.
        let capacity = min(255, maximumWriteLength - headerLength)
        let lastCapacity = capacity - crcLength
        var bodies: [[UInt8]] = []
        var offset = 0
        while offset < payload.count {
            let remaining = payload.count - offset
            // Too long for a last packet: fill this one, and leave the last at least one byte.
            let size = remaining <= lastCapacity ? remaining : min(capacity, remaining - 1)
            bodies.append(Array(payload[offset..<(offset + size)]))
            offset += size
        }
        guard bodies.count <= 255 else { return nil }
        let crc = CRC16CCITT.compute(payload)
        return bodies.enumerated().map { index, body in
            EvenPacket(type: requestType, sequence: sequence, packetTotal: UInt8(bodies.count),
                       packetSerial: UInt8(index + 1), service: service, flags: flags, body: body,
                       crc: index == bodies.count - 1 ? crc : nil)
        }
    }

    /// The payload of one message from all its packets, in any order. Nil unless the set is complete
    /// and its CRC matches.
    static func reassemble(_ packets: [EvenPacket]) -> [UInt8]? {
        guard let first = packets.first, packets.count == Int(first.packetTotal),
              packets.allSatisfy({ $0.sequence == first.sequence && $0.service == first.service
                  && $0.packetTotal == first.packetTotal }) else { return nil }
        let sorted = packets.sorted { $0.packetSerial < $1.packetSerial }
        guard sorted.enumerated().allSatisfy({ Int($0.element.packetSerial) == $0.offset + 1 }) else { return nil }
        let payload = sorted.flatMap(\.body)
        guard let crc = sorted.last?.crc, crc == CRC16CCITT.compute(payload) else { return nil }
        return payload
    }
}

/// A temple. The pair is two Bluetooth devices, one in each.
enum EvenSide: String, CaseIterable, Hashable, Sendable {
    case left, right

    var other: EvenSide { self == .left ? .right : .left }
}

/// One whole message from the glasses.
struct EvenMessage: Equatable, Sendable {
    let service: UInt8
    let sequence: UInt8
    /// 0 is success. Anything else is the glasses' transport refusing the request that `sequence`
    /// echoes, and `payload` is empty.
    let resultCode: UInt8
    /// Sent by the glasses unasked, as opposed to an answer.
    let isNotification: Bool
    let payload: [UInt8]
}

/// Puts split messages back together, separately for each temple, service and sequence number, so
/// the two temples can never be mixed. Packets must arrive in order; a gap, a repeat, a failure
/// code or 3 s drops what was gathered.
struct EvenReassembler: Sendable {
    /// The vendor's `maxReceiveStreams` and `fragmentTimeoutMs`.
    static let maximumPartialsPerSide = 4
    static let partialLifetime: TimeInterval = 3

    private struct Key: Hashable {
        let side: EvenSide
        let service: UInt8
        let sequence: UInt8
    }

    private struct Partial {
        let startedAt: TimeInterval
        let type: UInt8
        let flags: UInt8
        let total: UInt8
        var received: UInt8
        var payload: [UInt8]
    }

    private var partials: [Key: Partial] = [:]

    /// How many split messages are waiting for the rest.
    var pendingCount: Int { partials.count }

    /// The message these bytes complete, or nil: more to come, or not a frame from the glasses.
    mutating func append(_ bytes: [UInt8], from side: EvenSide, at now: TimeInterval) -> EvenMessage? {
        partials = partials.filter { now - $0.value.startedAt <= Self.partialLifetime }
        guard let packet = EvenPacket.decode(bytes), packet.isFromGlasses else { return nil }
        let key = Key(side: side, service: packet.service, sequence: packet.sequence)

        guard packet.resultCode == 0, packet.packetTotal > 1 else {
            partials[key] = nil
            return message(packet, payload: packet.body)
        }
        if packet.packetSerial == 1 {
            let waiting = partials.keys.filter { $0.side == side }.count
            guard partials[key] != nil || waiting < Self.maximumPartialsPerSide else { return nil }
            partials[key] = Partial(startedAt: now, type: packet.type, flags: packet.flags,
                                    total: packet.packetTotal, received: 1, payload: packet.body)
            return nil
        }
        guard var partial = partials.removeValue(forKey: key), partial.type == packet.type,
              partial.flags == packet.flags, partial.total == packet.packetTotal,
              partial.received + 1 == packet.packetSerial,
              partial.payload.count + packet.body.count <= EvenPacket.maximumPayloadLength else { return nil }
        partial.payload += packet.body
        partial.received += 1
        guard packet.isLast else {
            partials[key] = partial
            return nil
        }
        guard packet.crc == CRC16CCITT.compute(partial.payload) else { return nil }
        return message(packet, payload: partial.payload)
    }

    /// Forget what one temple had begun to send, when its link goes.
    mutating func drop(_ side: EvenSide) {
        partials = partials.filter { $0.key.side != side }
    }

    private func message(_ packet: EvenPacket, payload: [UInt8]) -> EvenMessage {
        EvenMessage(service: packet.service, sequence: packet.sequence, resultCode: packet.resultCode,
                    isNotification: packet.isNotification, payload: payload)
    }
}
