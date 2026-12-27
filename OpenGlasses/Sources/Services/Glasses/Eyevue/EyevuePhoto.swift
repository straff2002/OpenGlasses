import Foundation

/// One photo on its way over `AA15` (`docs/eyevue-protocol.md` §5). Pure.
///
/// The blocks are joined in the order they arrive. The glasses sometimes send a block twice, and the
/// place each block gives for itself was measured to be no help in finding it, so the repair looks at the
/// bytes: a stretch followed at once by its own copy, as long as the extra the photo came with. A flat part
/// of a picture (a wall, the dark) can look the same, so when more than one repair fits, none is made.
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
        /// More bytes than announced, and more than one repeat that could explain them.
        case ambiguous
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
        // Some firmware pads the end with a few zeros, which the announced size may or may not count. They
        // are trimmed after the repair: the block that holds them can be the one sent twice.
        let zeros = Self.zerosAtEnd(of: bytes)
        let extra = bytes.count - announced
        let repairs = (0...min(zeros, extra)).reduce(into: Set<[UInt8]>()) {
            $0.formUnion(Self.repairs(of: bytes, extra: extra - $1).map { Array($0.dropLast(Self.zerosAtEnd(of: $0))) })
        }
        let photos = repairs.filter {
            $0.count > 4 && $0.starts(with: [0xFF, 0xD8]) && $0.suffix(2) == [0xFF, 0xD9]
        }
        guard let photo = photos.first else { return .failure(repairs.isEmpty ? .damaged : .notAJPEG) }
        guard photos.count == 1 else { return .failure(.ambiguous) }
        return .success(Data(photo))
    }

    private static func zerosAtEnd(of bytes: [UInt8]) -> Int { bytes.reversed().prefix { $0 == 0 }.count }

    /// Every different result of taking out `extra` bytes that came from blocks sent twice. Empty when
    /// repeats don't account for it. Up to three repeats of the same length are looked for.
    static func repairs(of bytes: [UInt8], extra: Int) -> Set<[UInt8]> {
        guard extra > 0 else { return [bytes] }
        var results: Set<[UInt8]> = []
        for count in 1...3 where extra % count == 0 && extra / count >= shortestRepeat {
            let length = extra / count
            removeRepeats(count, of: length, in: repeats(in: bytes, length: length)[...], from: bytes, into: &results)
        }
        return results
    }

    /// Shorter repeats happen in ordinary picture data.
    private static let shortestRepeat = 32
    /// Two different results already settle that the photo can't be trusted.
    private static let enoughResults = 2

    /// A place where a stretch is followed at once by its own copy, `copies` times over. Whichever of the
    /// copies goes, the same bytes are left.
    private struct Repeat {
        let start: Int
        let copies: Int
    }

    private static func repeats(in bytes: [UInt8], length: Int) -> [Repeat] {
        guard bytes.count >= length * 2 else { return [] }
        var found: [Repeat] = []
        // How many bytes in a row, ending here, equal the one `length` further on.
        var run = 0
        for index in 0...(bytes.count - length) {
            if index < bytes.count - length, bytes[index] == bytes[index + length] {
                run += 1
            } else {
                if run >= length { found.append(Repeat(start: index - run, copies: run / length)) }
                run = 0
            }
        }
        return found
    }

    /// Takes `count` copies out of `places` in each way there is. From the last place back, so that the
    /// earlier ones stay where they were found.
    private static func removeRepeats(_ count: Int, of length: Int, in places: ArraySlice<Repeat>,
                                      from bytes: [UInt8], into results: inout Set<[UInt8]>) {
        guard results.count < enoughResults else { return }
        guard count > 0 else {
            results.insert(bytes)
            return
        }
        guard let place = places.last else { return }
        for copies in (0...min(count, place.copies)).reversed() {
            var remaining = bytes
            remaining.removeSubrange(place.start..<(place.start + copies * length))
            removeRepeats(count - copies, of: length, in: places.dropLast(), from: remaining, into: &results)
        }
    }
}
