import Foundation

/// The commands on the glasses' device-settings service: sign-in, the role command and the clock.
/// Pure: builds the payloads and reads the replies. Written from the vendor's published protocol
/// contract; `EvenRole` is the one command that contract leaves out.
///
/// Every request carries a "magic" number from 1 to 255, which the answer repeats. (The field is
/// wider, but the glasses answer with the low byte only.)

/// Sign-in: one command that says the phone is an iPhone. Each temple answers twice, and both answers
/// are needed: it acknowledges the command, then separately says the sign-in is done. The second may
/// arrive first.
enum EvenSignIn {
    private static let command: UInt64 = 4
    private static let iPhone: UInt64 = 3
    private static let detailField: UInt64 = 3

    static let flags = EvenFlags.none

    static func payload(magic: UInt8) -> [UInt8] {
        let detail = EvenWire.number(1, 1) + EvenWire.number(2, iPhone)
        return EvenWire.number(1, command) + EvenWire.number(2, UInt64(magic))
            + EvenWire.bytes(detailField, detail)
    }

    enum Reply: Equatable, Sendable {
        /// The glasses took the command. Not yet signed in.
        case accepted
        /// The glasses say the sign-in is done.
        case signedIn
    }

    static func classify(_ message: EvenMessage, magic: UInt8) -> Reply? {
        guard message.service == EvenService.deviceSettings, message.resultCode == 0,
              let root = EvenWire.Message(message.payload), root.number(1) == .value(command),
              let repliedMagic = root.numberOrZero(2), let detail = root.message(detailField),
              detail.numberOrZero(3) == 0, let secured = detail.numberOrZero(1) else { return nil }
        if message.isNotification {
            // Its magic is the glasses' own and answers nothing of ours.
            return secured == 1 ? .signedIn : nil
        }
        return repliedMagic == UInt64(magic) ? .accepted : nil
    }
}

/// Sent once to the right temple, after both have signed in and before anything is drawn. The glasses
/// need no answer read from them for it.
enum EvenRole {
    static let flags = EvenFlags.none
    static let side = EvenSide.right

    static func payload(magic: UInt8) -> [UInt8] {
        EvenWire.number(1, 5) + EvenWire.number(2, UInt64(magic)) + EvenWire.bytes(4, EvenWire.number(1, 1))
    }
}

/// The clock, sent to the right temple as the vendor does.
struct EvenClock: Equatable, Sendable {
    let epochSeconds: UInt32
    let offsetMinutes: Int

    static func now(_ date: Date = Date(), timeZone: TimeZone = .current) -> EvenClock {
        let seconds = min(max(0, date.timeIntervalSince1970), Double(UInt32.max))
        return EvenClock(epochSeconds: UInt32(seconds), offsetMinutes: timeZone.secondsFromGMT(for: date) / 60)
    }

    /// The glasses take the time zone in quarter hours.
    var quarterHours: Int { min(127, max(-128, offsetMinutes / 15)) }
}

enum EvenTimeSync {
    private static let command: UInt64 = 128
    private static let detailField: UInt64 = 128
    /// The fields one device-settings message can hold a command's detail in. A reply holding a second
    /// one is not a clock reply.
    private static let commandFields = Set<UInt64>(3...12).union([14, 128, 129])

    static let flags = EvenFlags.request
    static let side = EvenSide.right

    static func payload(clock: EvenClock, magic: UInt8) -> [UInt8] {
        let zone = UInt64(bitPattern: Int64(clock.quarterHours))
        let detail = EvenWire.number(1, UInt64(clock.epochSeconds), evenIfZero: true)
            + EvenWire.number(2, zone, evenIfZero: true)
        return EvenWire.number(1, command) + EvenWire.number(2, UInt64(magic))
            + EvenWire.bytes(detailField, detail)
    }

    enum Reply: Equatable, Sendable {
        case accepted
        case refused(code: UInt64)
    }

    /// Nil for anything that is not the answer to this request.
    static func classify(_ message: EvenMessage, magic: UInt8) -> Reply? {
        guard message.service == EvenService.deviceSettings, message.resultCode == 0, !message.isNotification,
              let root = EvenWire.Message(message.payload), root.number(1) == .value(command),
              root.number(2) == .value(UInt64(magic)),
              root.numbers.intersection(commandFields) == [detailField],
              let detail = root.message(detailField),
              detail.numberOrZero(1) != nil, detail.numberOrZero(2) != nil,
              let result = detail.numberOrZero(3) else { return nil }
        return result == 0 ? .accepted : .refused(code: result)
    }
}
