import Foundation

/// CRC-16/MODBUS, as used by the OEM capture protocol's frame header.
///
/// Written from the published catalogue parameters — reflected polynomial `0xA001`, initial value
/// `0xFFFF`, no final XOR — and pinned by the catalogue's own check value in the tests, rather
/// than transcribed from anyone's implementation (Plan CQ licensing rider; same discipline as
/// `CRC16CCITT` in `EvenPacket`, which is a *different* variant and deliberately not shared).
///
/// The empty input gives `0xFFFF`, which is also what the vendor's SDK writes in the CRC field of
/// an empty frame (`bc <cmd> 00 00 ff ff`, `docs/heycyan-protocol.md` §3.1): one rule, no special
/// case.
enum CRC16Modbus {
    static func compute(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xA001 : crc >> 1
            }
        }
        return crc
    }
}

/// One frame of the HeyCyan-family serial protocol (Plan CQ P4, corrected by Plan IG P2), encode
/// and decode.
///
/// Wire format is a fixed six-byte header followed by the payload:
///
/// ```
/// [0xBC] [command] [len_lo] [len_hi] [crc_lo] [crc_hi] [payload…]
/// ```
///
/// where the length is the payload length little-endian and the CRC is CRC-16/MODBUS over the
/// payload only (not the header), also little-endian.
///
/// **Confidence.** The layout is attested by open code and by the vendor's Android SDK, and the
/// spec's worked frames (`docs/heycyan-protocol.md` §3.1, §4.13) are pinned in the tests. What is
/// *not* attested: whether the glasses always set the CRC on frames they send. The phone side of
/// a working client never checks it, so a mismatch is reported (``CaptureFrameAssembler/Output``)
/// and logged, never a reason to drop a frame, until hardware shows otherwise.
struct CapturePacket: Equatable {

    /// Frame start marker.
    static let sentinel: UInt8 = 0xBC

    /// Header bytes before the payload: sentinel, command, length (2), CRC (2).
    static let headerLength = 6

    /// Largest payload length a header may announce. Anything longer is treated as a corrupt
    /// header (§3.3): the largest legitimate frame is a photo block, 1018 payload bytes.
    static let maxAnnouncedLength = 4096

    /// The write size that fits the smallest ATT MTU (23 bytes → 20-byte writes). The default for
    /// ``chunked(size:)``; the BLE transport uses the peripheral's own maximum when it knows it.
    static let minimumWriteLength = 20

    let command: UInt8
    let payload: [UInt8]

    init(command: UInt8, payload: [UInt8] = []) {
        self.command = command
        self.payload = payload
    }

    /// The complete on-wire frame.
    var encoded: [UInt8] {
        let crc = CRC16Modbus.compute(payload)
        let length = UInt16(payload.count)
        var out: [UInt8] = [
            Self.sentinel,
            command,
            UInt8(truncatingIfNeeded: length),
            UInt8(truncatingIfNeeded: length >> 8),
            UInt8(truncatingIfNeeded: crc),
            UInt8(truncatingIfNeeded: crc >> 8),
        ]
        out.append(contentsOf: payload)
        return out
    }

    /// Split an encoded frame into transport-sized writes.
    ///
    /// Fragmentation is a property of the *link*, not the protocol: there are no fragment
    /// indices or continuation flags to key off, just a byte stream chopped at the MTU. That is
    /// why reassembly is a stateful reader rather than a `reassemble([Packet])`.
    func chunked(size: Int = CapturePacket.minimumWriteLength) -> [[UInt8]] {
        precondition(size > 0, "chunk size must be positive")
        let bytes = encoded
        guard bytes.count > size else { return [bytes] }
        return stride(from: 0, to: bytes.count, by: size).map {
            Array(bytes[$0..<min($0 + size, bytes.count)])
        }
    }

    /// Decode exactly one frame from the start of `bytes`.
    ///
    /// - Returns: the packet, how many bytes it consumed, and whether its CRC matched; nil if
    ///   `bytes` does not begin with a complete frame (wrong sentinel, short header, announced
    ///   length over ``maxAnnouncedLength``, or fewer bytes than announced). A CRC mismatch is
    ///   **not** a nil: the caller decides what to do with it (§3.2).
    static func decode(_ bytes: [UInt8]) -> (packet: CapturePacket, consumed: Int, crcMatches: Bool)? {
        guard bytes.count >= headerLength, bytes[0] == sentinel else { return nil }
        let length = Int(bytes[2]) | (Int(bytes[3]) << 8)
        guard length <= maxAnnouncedLength else { return nil }
        let total = headerLength + length
        guard bytes.count >= total else { return nil }
        let payload = Array(bytes[headerLength..<total])
        let crc = UInt16(bytes[4]) | (UInt16(bytes[5]) << 8)
        return (CapturePacket(command: bytes[1], payload: payload), total, crc == CRC16Modbus.compute(payload))
    }
}

/// Reassembles frames from the transport's notifications (`docs/heycyan-protocol.md` §3.3).
///
/// A BLE notification is not a frame. One notify can carry part of a frame, a whole one, or the
/// end of one and the start of the next. The load-bearing rule is that **a `0xBC` byte starts a
/// frame only when no frame is in flight**: once a header has been read, every following byte is
/// appended, whatever its value, until the announced length is in. Photo blocks are ~1 KB over
/// about five notifies and JPEG data can begin a notify with `0xBC`; a reader that resynchronised
/// on any leading `0xBC` lost about a third of its photos (field report), and one that dropped such
/// notifies instead lost about every second photo.
///
/// Resynchronisation (scanning for the next `0xBC`) therefore happens only:
/// - when idle and the bytes do not start with `0xBC` — what precedes the next `0xBC` is reported
///   as ``Output/unframed(_:)`` for the frame log and otherwise ignored;
/// - when a header announces more than ``CapturePacket/maxAnnouncedLength`` bytes;
/// - when a partial frame has gone stale (``stallTimeout`` with nothing completing it).
///
/// A whole notify that starts with `0xBC` but is shorter than a header is dropped (§3.3). The
/// tail of a notify after a completed frame is treated as the start of the next one; if that tail
/// is a partial header it is kept, because the rest of it is in the next notify.
///
/// Time is injected (`at:`), so the stall rule is deterministic in tests.
struct CaptureFrameAssembler {

    /// What one notify produced.
    enum Output: Equatable {
        /// A complete frame. `crcMatches` false means the CRC field disagreed with the payload;
        /// the frame is still delivered (§3.2) and the mismatch is for the log.
        case frame(CapturePacket, crcMatches: Bool)
        /// Bytes that were not part of any frame (idle, not starting `0xBC`). For the log only.
        case unframed([UInt8])
    }

    /// Why bytes were discarded, counted so the cost of resync is visible rather than hidden.
    enum Discard: Equatable {
        case shortNotify
        case oversizeHeader
        case stalePartial
    }

    /// A partial frame older than this is dropped (§3.3: 2 s).
    static let stallTimeout: TimeInterval = 2.0

    /// Bytes of a frame in flight (or a partial header carried over from a previous notify).
    private(set) var buffer: [UInt8] = []
    /// When the current partial frame started, for the stall rule.
    private(set) var partialSince: TimeInterval?
    /// Total bytes discarded by any rule, including unframed bytes.
    private(set) var discardedBytes = 0
    /// The rule behind each discard, in order, capped so a noisy link cannot grow it unbounded.
    private(set) var discards: [Discard] = []

    init() {}

    /// Whether a frame is partially received.
    var isFrameInFlight: Bool { !buffer.isEmpty }

    /// Feed one notification; get back every frame (and unframed run) it completed.
    mutating func append(_ notify: [UInt8], at now: TimeInterval = 0) -> [Output] {
        expireStale(at: now)
        if buffer.isEmpty {
            if notify.first == CapturePacket.sentinel && notify.count < CapturePacket.headerLength {
                record(.shortNotify, bytes: notify.count)
                return []
            }
            buffer = notify
        } else {
            // A frame is in flight: append unconditionally, whatever the first byte is.
            buffer.append(contentsOf: notify)
        }
        var outputs: [Output] = []
        drain(into: &outputs, at: now)
        return outputs
    }

    /// Drop a partial frame that has waited longer than ``stallTimeout``. Returns whether one was
    /// dropped. Call from a timer as well as on each notify, so a stalled link frees the reader.
    @discardableResult
    mutating func expireStale(at now: TimeInterval) -> Bool {
        guard !buffer.isEmpty, let since = partialSince, now - since > Self.stallTimeout else { return false }
        record(.stalePartial, bytes: buffer.count)
        buffer.removeAll(keepingCapacity: true)
        partialSince = nil
        return true
    }

    /// Drop any partial frame. Call on disconnect so a reconnect starts clean.
    mutating func reset() {
        discardedBytes += buffer.count
        buffer.removeAll(keepingCapacity: true)
        partialSince = nil
    }

    // MARK: - Internals

    private mutating func drain(into outputs: inout [Output], at now: TimeInterval) {
        while !buffer.isEmpty {
            if buffer[0] != CapturePacket.sentinel {
                // Idle and not a frame start: report up to the next sentinel, then resync there.
                let next = buffer.firstIndex(of: CapturePacket.sentinel) ?? buffer.count
                outputs.append(.unframed(Array(buffer[0..<next])))
                discardedBytes += next
                buffer.removeFirst(next)
                partialSince = nil
                continue
            }
            guard buffer.count >= CapturePacket.headerLength else {
                // A header split across notifies: the rest comes next.
                if partialSince == nil { partialSince = now }
                return
            }
            let announced = Int(buffer[2]) | (Int(buffer[3]) << 8)
            if announced > CapturePacket.maxAnnouncedLength {
                // Not a real header. Drop this sentinel and look for the next one.
                record(.oversizeHeader, bytes: 1)
                buffer.removeFirst()
                partialSince = nil
                continue
            }
            guard let (packet, consumed, crcMatches) = CapturePacket.decode(buffer) else {
                if partialSince == nil { partialSince = now }
                return
            }
            outputs.append(.frame(packet, crcMatches: crcMatches))
            buffer.removeFirst(consumed)
            partialSince = nil
        }
        partialSince = nil
    }

    private mutating func record(_ discard: Discard, bytes: Int) {
        discardedBytes += bytes
        if discards.count < 256 { discards.append(discard) }
    }
}
