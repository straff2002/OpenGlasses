import Foundation

/// Recognising Even G2 glasses in a scan. Pure.
///
/// The rule is the vendor's published one: the manufacturer data starts `45 52` and then holds the
/// pair's 14-character serial number, and the advertised name says which temple it is. Both temples
/// carry the same serial, which is what makes two Bluetooth devices one pair.
enum EvenDiscovery {

    struct Identity: Equatable, Hashable, Sendable {
        let serial: String
        let side: EvenSide
    }

    static let manufacturerPrefix: [UInt8] = [0x45, 0x52]
    static let serialLength = 14

    static func identify(name: String?, manufacturerData: [UInt8]?) -> Identity? {
        guard let name, let data = manufacturerData,
              data.count >= manufacturerPrefix.count + serialLength,
              Array(data.prefix(manufacturerPrefix.count)) == manufacturerPrefix else { return nil }
        let serial = Array(data[manufacturerPrefix.count..<(manufacturerPrefix.count + serialLength)])
        guard serial.allSatisfy({ (0x20...0x7E).contains($0) }) else { return nil }
        let side: EvenSide
        if name.contains("_L_") {
            side = .left
        } else if name.contains("_R_") {
            side = .right
        } else {
            return nil
        }
        return Identity(serial: String(decoding: serial, as: UTF8.self), side: side)
    }

    /// All that is ever shown of a serial number.
    static func ending(of serial: String) -> String { String(serial.suffix(4)) }
}

/// One pair of glasses seen in a scan: one temple of it, or both.
struct EvenFoundPair: Equatable, Sendable, Identifiable {
    let serial: String
    var left: UUID?
    var right: UUID?

    var id: String { serial }
    var isComplete: Bool { left != nil && right != nil }
    /// The last four characters: what the wearer picks by. The whole serial is never shown.
    var ending: String { EvenDiscovery.ending(of: serial) }

    /// The temple not seen yet, while only one has been.
    var missingSide: EvenSide? {
        if left == nil { return .left }
        return right == nil ? .right : nil
    }
}

/// A scan's sightings gathered into pairs, in the order first seen.
struct EvenFoundPairs: Equatable, Sendable {
    private(set) var pairs: [EvenFoundPair] = []

    /// The pairs that can be connected.
    var complete: [EvenFoundPair] { pairs.filter(\.isComplete) }

    /// - Returns: whether anything changed.
    @discardableResult
    mutating func add(_ identity: EvenDiscovery.Identity, peripheral: UUID) -> Bool {
        let before = pairs
        let index: Int
        if let known = pairs.firstIndex(where: { $0.serial == identity.serial }) {
            index = known
        } else {
            pairs.append(EvenFoundPair(serial: identity.serial))
            index = pairs.count - 1
        }
        switch identity.side {
        case .left: pairs[index].left = peripheral
        case .right: pairs[index].right = peripheral
        }
        return pairs != before
    }
}
