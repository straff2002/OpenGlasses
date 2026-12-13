import Foundation

/// The diagnostics screen's frame log: what went out and what came in, in hex, capped, and with
/// nothing personal in it. Pure, in memory only; never written to disk or sent anywhere.
///
/// What is withheld:
/// - photo block bodies (`0xFD`): pixels of whatever the glasses saw — only total, index and size;
/// - microphone frames (`0x59`): the wearer's voice — only the packet count;
/// - long control replies (`0x41` over 8 payload bytes): the hotspot announcement carries the
///   glasses' Wi-Fi name and passphrase there — only the first 4 bytes.
struct HeyCyanFrameLog: Equatable {

    enum Direction: String, Equatable, Sendable {
        case sent = "→"
        case received = "←"
        case refused = "✕"
        case note = "·"
    }

    struct Entry: Equatable, Identifiable, Sendable {
        let id: Int
        let at: TimeInterval
        let direction: Direction
        let text: String
    }

    static let capacity = 300
    static let previewBytes = 32

    private(set) var entries: [Entry] = []
    private var nextID = 0

    init() {}

    mutating func record(_ direction: Direction, _ text: String, at now: TimeInterval) {
        entries.append(Entry(id: nextID, at: now, direction: direction, text: text))
        nextID += 1
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    mutating func clear() { entries.removeAll() }

    /// One line for a frame. `crcMatches` false is marked, not hidden.
    static func describe(_ packet: CapturePacket, crcMatches: Bool = true) -> String {
        let head = String(format: "%02x len %d", packet.command, packet.payload.count)
        let crc = crcMatches ? "" : " CRC mismatch"
        switch packet.command {
        case CaptureCommand.photoBlockOpcode where packet.payload.count >= HeyCyanPhotoBlock.headerLength:
            if let block = HeyCyanPhotoBlock.parse(packet.payload) {
                return "\(head) block \(block.index)/\(block.total), \(block.data.count) bytes withheld\(crc)"
            }
            return head + crc
        case CaptureNotification.microphoneOpcode:
            return "\(head) \(packet.payload.count / HeyCyanOpusFrame.packetLength) audio packet(s) withheld\(crc)"
        case CaptureCommand.controlOpcode where packet.payload.count > 8:
            return "\(head) \(hex(Array(packet.payload.prefix(4)))) … \(packet.payload.count - 4) bytes withheld\(crc)"
        default:
            let shown = Array(packet.payload.prefix(previewBytes))
            let more = packet.payload.count > previewBytes ? " …" : ""
            return "\(head) \(hex(shown))\(more)\(crc)"
        }
    }

    /// Bytes outside any frame: only their count and first byte, since they could be anything.
    static func describeUnframed(_ bytes: [UInt8]) -> String {
        "unframed \(bytes.count) byte(s)" + (bytes.first.map { String(format: ", first %02x", $0) } ?? "")
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }
}
