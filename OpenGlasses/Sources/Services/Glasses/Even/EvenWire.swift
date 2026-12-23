import Foundation

/// The little of protocol buffers the glasses need: numbers and nested messages, written and read.
/// Pure. Reading passes over fields it does not know and fails closed on anything cut short.
enum EvenWire {

    // MARK: - Writing

    static func varint(_ value: UInt64) -> [UInt8] {
        var remaining = value
        var out: [UInt8] = []
        repeat {
            let low = UInt8(remaining & 0x7F)
            remaining >>= 7
            out.append(remaining == 0 ? low : low | 0x80)
        } while remaining != 0
        return out
    }

    /// A number field. Zero is protobuf's default and is left out, as the vendor does, unless the
    /// command needs it said.
    static func number(_ field: UInt64, _ value: UInt64, evenIfZero: Bool = false) -> [UInt8] {
        guard value != 0 || evenIfZero else { return [] }
        return varint(field << 3) + varint(value)
    }

    /// A length-delimited field: a nested message, or text. Written even when empty.
    static func bytes(_ field: UInt64, _ value: [UInt8]) -> [UInt8] {
        varint(field << 3 | 2) + varint(UInt64(value.count)) + value
    }

    /// Text, left out when empty.
    static func text(_ field: UInt64, _ value: String) -> [UInt8] {
        value.isEmpty ? [] : bytes(field, Array(value.utf8))
    }

    // MARK: - Reading

    enum Value: Equatable, Sendable {
        case varint(UInt64)
        case bytes([UInt8])
        case fixed32(UInt32)
        case fixed64(UInt64)
    }

    struct Field: Equatable, Sendable {
        let number: UInt64
        let value: Value
    }

    /// One field out of a message. `invalid` is a field of the wrong kind or sent twice: never read
    /// as its default.
    enum Lookup<Wrapped: Equatable>: Equatable {
        case absent
        case value(Wrapped)
        case invalid
    }

    /// A parsed message. Nil from `init` when any part of it is malformed.
    struct Message: Equatable, Sendable {
        let fields: [Field]

        init?(_ bytes: [UInt8]) {
            var reader = Reader(bytes)
            var found: [Field] = []
            while !reader.isAtEnd {
                guard let field = reader.next() else { return nil }
                found.append(field)
            }
            fields = found
        }

        var numbers: Set<UInt64> { Set(fields.map(\.number)) }

        func number(_ field: UInt64) -> Lookup<UInt64> {
            let matches = fields.filter { $0.number == field }
            guard let first = matches.first else { return .absent }
            guard matches.count == 1, case .varint(let value) = first.value else { return .invalid }
            return .value(value)
        }

        func bytes(_ field: UInt64) -> Lookup<[UInt8]> {
            let matches = fields.filter { $0.number == field }
            guard let first = matches.first else { return .absent }
            guard matches.count == 1, case .bytes(let value) = first.value else { return .invalid }
            return .value(value)
        }

        /// A number, with protobuf's zero for a field that was left out. Nil when it is invalid.
        func numberOrZero(_ field: UInt64) -> UInt64? {
            switch number(field) {
            case .absent: return 0
            case .value(let value): return value
            case .invalid: return nil
            }
        }

        /// A nested message that is there and parses.
        func message(_ field: UInt64) -> Message? {
            guard case .value(let value) = bytes(field) else { return nil }
            return Message(value)
        }
    }

    /// Walks a message's fields in order. Once it returns nil before the end, the message is bad.
    struct Reader: Sendable {
        private let data: [UInt8]
        private var offset = 0

        init(_ data: [UInt8]) { self.data = data }

        var isAtEnd: Bool { offset >= data.count }

        mutating func next() -> Field? {
            guard let key = readVarint(), key >> 3 != 0, key >> 3 <= 0x1FFF_FFFF else { return nil }
            let number = key >> 3
            switch key & 7 {
            case 0:
                guard let value = readVarint() else { return nil }
                return Field(number: number, value: .varint(value))
            case 1:
                guard let value = readFixed(8) else { return nil }
                return Field(number: number, value: .fixed64(value))
            case 2:
                guard let length = readVarint(), length <= UInt64(data.count - offset) else { return nil }
                let end = offset + Int(length)
                defer { offset = end }
                return Field(number: number, value: .bytes(Array(data[offset..<end])))
            case 5:
                guard let value = readFixed(4) else { return nil }
                return Field(number: number, value: .fixed32(UInt32(truncatingIfNeeded: value)))
            default:
                return nil
            }
        }

        mutating func readVarint() -> UInt64? {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while offset < data.count {
                let byte = data[offset]
                offset += 1
                // The tenth byte has room for one bit.
                if shift == 63, byte > 1 { return nil }
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            return nil
        }

        private mutating func readFixed(_ count: Int) -> UInt64? {
            guard data.count - offset >= count else { return nil }
            var value: UInt64 = 0
            for index in 0..<count { value |= UInt64(data[offset + index]) << UInt64(8 * index) }
            offset += count
            return value
        }
    }
}
