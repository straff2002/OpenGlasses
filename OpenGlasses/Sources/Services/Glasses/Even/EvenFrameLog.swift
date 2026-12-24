import Foundation

/// The glasses check's frame log: what went out and what came in, in hex, capped, and with nothing
/// personal in it. Pure, in memory only; never written to disk or sent anywhere by itself.
///
/// Only commands this app knows to be impersonal are shown in full. What is withheld, down to its
/// size, is everything else:
/// - the text of a page, which is whatever the wearer was reading;
/// - packets of a split message, which cannot be read alone;
/// - anything on another service or with another command, which could hold a serial number.
struct EvenFrameLog: Equatable, Sendable {

    enum Direction: String, Equatable, Sendable {
        case sent = "→"
        case received = "←"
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

    /// Record a write or a notification, described by ``describe(_:)``.
    mutating func record(_ direction: Direction, _ side: EvenSide, _ bytes: [UInt8], at now: TimeInterval) {
        append(direction, "\(side.rawValue) \(Self.describe(bytes))", at: now)
    }

    /// Record a fixed note. Never pass a device's name, an identifier or a serial number.
    mutating func note(_ text: String, at now: TimeInterval) { append(.note, text, at: now) }

    mutating func clear() { entries.removeAll() }

    private mutating func append(_ direction: Direction, _ text: String, at now: TimeInterval) {
        entries.append(Entry(id: nextID, at: now, direction: direction, text: text))
        nextID += 1
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    /// One line for a frame.
    static func describe(_ bytes: [UInt8]) -> String {
        guard let packet = EvenPacket.decode(bytes) else {
            // It could be anything, so only its size and first byte.
            return "not a frame, \(bytes.count) bytes" + (bytes.first.map { ", first \(hex([$0]))" } ?? "")
        }
        var head = "\(hex([packet.service])) flags \(hex([packet.flags])) seq \(packet.sequence)"
        if packet.packetTotal > 1 { head += " part \(packet.packetSerial)/\(packet.packetTotal)" }
        if packet.resultCode != 0 { return head + " result \(packet.resultCode)" }
        guard packet.packetTotal == 1, let root = EvenWire.Message(packet.body), let command = root.numberOrZero(1),
              isImpersonal(service: packet.service, command: command) else {
            return head + ", \(packet.body.count) bytes withheld"
        }
        let shown = Array(packet.body.prefix(previewBytes))
        return head + " " + hex(shown) + (packet.body.count > previewBytes ? " …" : "")
    }

    private static func isImpersonal(service: UInt8, command: UInt64) -> Bool {
        switch service {
        // Sign-in, the role and the clock.
        case EvenService.deviceSettings: return [4, 5, 128].contains(command)
        // The page's answers, temple input, shutting down and the heartbeat. Creating (0), updating (5)
        // and rebuilding (7) carry the page's text.
        case EvenService.evenHub: return [1, 2, 6, 8, 9, 10, 12, 13].contains(command)
        default: return false
        }
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }
}
