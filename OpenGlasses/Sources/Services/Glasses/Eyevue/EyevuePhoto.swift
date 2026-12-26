import Foundation

/// One photo on its way over `AA15` (`docs/eyevue-protocol.md` §5). Pure.
///
/// The blocks are joined in the order they arrive. The glasses sometimes send a block twice, and the
/// place each block gives for itself was measured to be no help in finding it, so the repair looks at the
/// bytes: a stretch followed at once by its own copy, as long as the extra the photo came with.
struct EyevuePhotoTransfer: Equatable, Sendable {

    static let startCommand: UInt8 = 0x97
    static let blockCommand: UInt8 = 0x98
    static let endCommand: UInt8 = 0x99
    /// Far above anything seen (20 KB), and small enough to hold.
    static let maximumSize = 1_000_000

    enum Failure: Error, Equatable, Sendable {
        /// Fewer bytes than announced.
        case incomplete
        /// More bytes than announced, and no repeated block to explain them.
        case damaged
        case notAJPEG
    }

    /// The size the glasses announced.
    let announced: Int
    private(set) var bytes: [UInt8] = []
    private(set) var blocks = 0

    /// Nil when the frame doesn't start a photo.
    init?(start frame: EyevueFrame) {
        guard frame.command == Self.startCommand, frame.payload.count >= 4 else { return nil }
        let size = frame.payload[0..<4].reduce(0) { $0 << 8 | Int($1) }
        guard (1...Self.maximumSize).contains(size) else { return nil }
        announced = size
    }

    mutating func add(block frame: EyevueFrame) {
        guard frame.command == Self.blockCommand, frame.payload.count > 4 else { return }
        blocks += 1
        // Twice the announced size can't be repaired, so there is no point in keeping more.
        guard bytes.count <= announced * 2 else { return }
        bytes += frame.payload[4...]
    }

    var hasEverything: Bool { bytes.count >= announced }

    /// The photo, or why there isn't one. Never a damaged one.
    func finish() -> Result<Data, Failure> {
        guard bytes.count >= announced else { return .failure(.incomplete) }
        // Some firmware pads the end with a few zeros, which the announced size may or may not count.
        let zeros = bytes.reversed().prefix { $0 == 0 }.count
        let unpadded = Array(bytes.dropLast(zeros))
        let extra = bytes.count - announced
        guard let photo = (0...min(zeros, extra)).lazy.compactMap({
            Self.removingRepeats(from: unpadded, extra: extra - $0)
        }).first else { return .failure(.damaged) }
        guard photo.count > 4, photo.starts(with: [0xFF, 0xD8]), photo.suffix(2) == [0xFF, 0xD9] else {
            return .failure(.notAJPEG)
        }
        return .success(Data(photo))
    }

    /// `bytes` without the `extra` that came from blocks sent twice, or nil when repeats don't account
    /// for it. Up to three repeats of the same length are looked for.
    static func removingRepeats(from bytes: [UInt8], extra: Int) -> [UInt8]? {
        guard extra > 0 else { return bytes }
        for count in 1...3 where extra % count == 0 && extra / count >= shortestRepeat {
            var remaining = bytes
            var found = 0
            while found < count, let start = firstRepeat(in: remaining, length: extra / count) {
                remaining.removeSubrange(start..<(start + extra / count))
                found += 1
            }
            if found == count { return remaining }
        }
        return nil
    }

    /// Shorter repeats happen in ordinary picture data.
    private static let shortestRepeat = 32

    /// Where a stretch of `length` bytes is followed at once by its own copy.
    private static func firstRepeat(in bytes: [UInt8], length: Int) -> Int? {
        guard bytes.count >= length * 2 else { return nil }
        // How many bytes in a row, ending here, equal the one `length` further on.
        var run = 0
        for index in 0..<(bytes.count - length) {
            run = bytes[index] == bytes[index + length] ? run + 1 : 0
            if run == length { return index - length + 1 }
        }
        return nil
    }
}
