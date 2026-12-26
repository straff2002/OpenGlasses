import Foundation

struct EyevueBattery: Equatable, Sendable {
    /// Percent.
    let level: Int
    let isCharging: Bool
}

struct EyevueVersions: Equatable, Sendable {
    let bluetooth: String
    let cameraProcessor: String
    let device: Int
}

/// What the glasses said on the command channel, as far as this app reads it.
enum EyevueNotification: Equatable, Sendable {
    case battery(EyevueBattery)
    case versions(EyevueVersions)
    /// The maker's project and customer codes, a few characters each.
    case project(String, customer: String)
    case abilities(UInt32)
    case clockAccepted
    /// The answer to a photo request. The photo itself comes on the other channel.
    case photoAnswered(accepted: Bool)
    /// One Opus packet from the glasses' microphone.
    case audio(Data)
    /// A push or reply this app doesn't use, or one it couldn't read.
    case other(UInt8)

    static func from(_ frame: EyevueFrame) -> EyevueNotification {
        let bytes = frame.payload
        switch frame.command {
        case 0x17:
            // Two digits, as characters or as numbers; the low half is the digit either way. "100" has
            // never been seen, and ":0" (ten tens) would read as it.
            guard bytes.count >= 2 else { break }
            let tens = Int(bytes[0] & 0x0F), units = Int(bytes[1] & 0x0F)
            guard units <= 9, tens * 10 + units <= 100 else { break }
            return .battery(EyevueBattery(level: tens * 10 + units, isCharging: bytes.count > 2 && bytes[2] == 1))
        case 0x53:
            guard bytes.count >= 2, bytes[1] <= 100 else { break }
            return .battery(EyevueBattery(level: Int(bytes[1]), isCharging: bytes[0] == 1))
        case 0x55:
            guard bytes.count >= 7 else { break }
            func dotted(_ range: Range<Int>) -> String { bytes[range].map(String.init).joined(separator: ".") }
            return .versions(EyevueVersions(bluetooth: dotted(0..<3), cameraProcessor: dotted(3..<6),
                                            device: Int(bytes[6])))
        case 0x64:
            guard bytes.count >= 8, let project = code(bytes[0..<4]), let customer = code(bytes[4..<8]) else { break }
            return .project(project, customer: customer)
        case 0x95:
            guard bytes.count >= 4 else { break }
            return .abilities(bytes[0..<4].reduce(0) { $0 << 8 | UInt32($1) })
        case 0x59:
            return .clockAccepted
        case 0x22:
            return .photoAnswered(accepted: bytes.first == 1)
        case 0x46:
            guard !bytes.isEmpty else { break }
            return .audio(Data(bytes))
        default:
            break
        }
        return .other(frame.command)
    }

    /// Letters and digits before the zero padding, or nil if there is anything else.
    private static func code(_ bytes: ArraySlice<UInt8>) -> String? {
        let text = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        return text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? text : nil
    }
}
