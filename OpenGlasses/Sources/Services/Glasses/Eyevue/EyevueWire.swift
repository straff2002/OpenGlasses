import Foundation

/// The Bluetooth names and numbers of EYEVUE glasses (`docs/eyevue-protocol.md` §1 and §2). Pure.
///
/// The glasses don't advertise their service, so a name only sorts the scan list. After connecting,
/// ``service`` decides.
enum EyevueGATT {
    static let service = "AA12"
    static let write = "AA13"
    /// Replies, pushes and microphone audio.
    static let notify = "AA14"
    /// Photo transfer, with a frame of its own.
    static let photo = "AA15"

    /// Whether an advertised name suggests these glasses: `E09-5DD9`, `CY03-1466`, or an M98.
    static func nameSuggestsFamily(_ name: String?) -> Bool {
        guard let name = name?.trimmingCharacters(in: .whitespaces).uppercased(), !name.isEmpty else { return false }
        if name.contains("EYEVUE") || name.hasPrefix("M98") { return true }
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 4, parts[1].allSatisfy(\.isHexDigit) else { return false }
        return parts[0] == "E09" || parts[0] == "CY03"
    }
}

/// One command with its payload, whichever channel it travelled on.
struct EyevueFrame: Equatable, Sendable {
    let command: UInt8
    let payload: [UInt8]

    /// The sum of the command and payload bytes, low eight bits.
    var checksum: UInt8 { payload.reduce(command) { $0 &+ $1 } }

    /// The frame as this app sends it.
    var encoded: [UInt8] { wrapped(header: [0xAB, 0x55], footer: []) }

    func wrapped(header: [UInt8], footer: [UInt8]) -> [UInt8] {
        let length = payload.count + 2
        return header + [UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF), command] + payload + [checksum] + footer
    }
}

/// Which characteristic bytes came on. The same command byte means different things on each.
enum EyevueChannel: Equatable, Sendable {
    /// `AA14`: frames start `AC 55`.
    case command
    /// `AA15`: frames start `52 58` and end `58 52`.
    case photo

    var header: [UInt8] { self == .command ? [0xAC, 0x55] : [0x52, 0x58] }
    var footer: [UInt8] { self == .command ? [] : [0x58, 0x52] }
}

/// Turns one channel's notifications back into frames. A frame may be split over several, and several
/// may share one. Only a frame whose length, checksum and footer all agree comes out; anything else is
/// passed over byte by byte until the next one that does.
struct EyevueFrameAssembler {

    enum Output: Equatable {
        case frame(EyevueFrame)
        /// This many bytes belonged to no frame.
        case skipped(Int)
    }

    /// Command, payload and checksum. The longest seen is 502 (a full photo block).
    static let maximumLength = 1024
    /// A partial frame older than this has lost its other half.
    static let staleAfter: TimeInterval = 2

    let channel: EyevueChannel
    private var buffer: [UInt8] = []
    private var lastAppendAt: TimeInterval = 0

    init(_ channel: EyevueChannel) { self.channel = channel }

    mutating func reset() { buffer.removeAll() }

    mutating func append(_ bytes: [UInt8], at now: TimeInterval) -> [Output] {
        var skipped = 0
        if !buffer.isEmpty, now - lastAppendAt > Self.staleAfter {
            skipped = buffer.count
            buffer.removeAll()
        }
        lastAppendAt = now
        buffer += bytes

        var outputs: [Output] = []
        var start = 0
        scan: while start < buffer.count {
            switch read(at: start) {
            case .needsMore:
                break scan
            case .no:
                start += 1
                skipped += 1
            case .frame(let frame, let size):
                if skipped > 0 { outputs.append(.skipped(skipped)) }
                skipped = 0
                outputs.append(.frame(frame))
                start += size
            }
        }
        if skipped > 0 { outputs.append(.skipped(skipped)) }
        buffer.removeFirst(start)
        return outputs
    }

    private enum Reading {
        case no
        case needsMore
        case frame(EyevueFrame, size: Int)
    }

    private func read(at start: Int) -> Reading {
        let available = buffer.count - start
        let header = channel.header
        guard buffer[start] == header[0] else { return .no }
        guard available >= 2 else { return .needsMore }
        guard buffer[start + 1] == header[1] else { return .no }
        guard available >= 4 else { return .needsMore }
        let length = Int(buffer[start + 2]) << 8 | Int(buffer[start + 3])
        guard (2...Self.maximumLength).contains(length) else { return .no }
        let size = 4 + length + channel.footer.count
        guard available >= size else { return .needsMore }
        let body = start + 4
        let frame = EyevueFrame(command: buffer[body], payload: Array(buffer[(body + 1)..<(body + length - 1)]))
        guard frame.checksum == buffer[body + length - 1],
              Array(buffer[(body + length)..<(start + size)]) == channel.footer else { return .no }
        return .frame(frame, size: size)
    }
}

/// Every request this app can send to EYEVUE glasses (`docs/eyevue-protocol.md` §4). There is no case
/// for anything that erases, updates, resets or opens the glasses' Wi-Fi.
enum EyevueCommand: Equatable, Sendable {
    case clock(EyevueClock)
    case versions
    case project
    case abilities
    case battery
    /// A small photo sent over Bluetooth and kept nowhere on the glasses.
    case photo
    case microphoneOn
    case microphoneOff

    var frame: EyevueFrame {
        switch self {
        case .clock(let clock): return EyevueFrame(command: 0x59, payload: clock.bytes)
        case .versions: return EyevueFrame(command: 0x55, payload: [])
        case .project: return EyevueFrame(command: 0x64, payload: [])
        case .abilities: return EyevueFrame(command: 0x95, payload: [])
        case .battery: return EyevueFrame(command: 0x17, payload: [0])
        // 0x31, never 0x30, which stores a photo on the glasses and sends nothing.
        case .photo: return EyevueFrame(command: 0x22, payload: [0x31])
        case .microphoneOn: return EyevueFrame(command: 0x57, payload: [0])
        case .microphoneOff: return EyevueFrame(command: 0x56, payload: [0])
        }
    }

    /// The only command bytes the write path lets through, whatever built the frame.
    static let allowed: Set<UInt8> = [0x59, 0x55, 0x64, 0x95, 0x17, 0x22, 0x57, 0x56]

    static func mayWrite(_ frame: EyevueFrame) -> Bool {
        guard allowed.contains(frame.command) else { return false }
        return frame.command != 0x22 || frame.payload == [0x31]
    }
}

/// The time the glasses are set to on every connection, as the wearer's clock reads it.
struct EyevueClock: Equatable, Sendable {
    let bytes: [UInt8]

    init(date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        bytes = [(parts.year ?? 2000) - 2000, parts.month ?? 1, parts.day ?? 1,
                 parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0].map { UInt8(clamping: $0) }
    }
}
