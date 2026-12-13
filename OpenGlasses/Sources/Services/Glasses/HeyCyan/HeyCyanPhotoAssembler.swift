import Foundation

/// Joins `0xFD` photo blocks into one JPEG for a single attempt (`docs/heycyan-protocol.md` §4.3).
///
/// One assembler per attempt, always a fresh one: a retry must not be able to pick up late blocks
/// from the attempt before it (field report). Rules:
/// - it starts only at block 0; anything else while waiting for block 0 is a late tail of an earlier
///   transfer and is ignored;
/// - blocks must arrive in order; a duplicate (lower index) or an out-of-order block (higher index)
///   is ignored and the wanted index stays wanted;
/// - the total must stay the same; a total of 0 means the glasses ended their transfer session, and
///   a different total means a different picture: both end the attempt;
/// - a block with no data, or an index at or past the total, ends the attempt;
/// - the picture is capped at ``maxBytes`` and ``maxBlocks``;
/// - the result must start `FF D8` and end `FF D9`.
struct HeyCyanPhotoAssembler: Equatable {

    static let maxBytes = 4 * 1024 * 1024
    /// Another client's cap; at ~1013 bytes a block that is ~200 KB, far above any measured photo.
    static let maxBlocks: UInt16 = 200

    enum Outcome: Equatable {
        /// Kept; ask for this index next.
        case requestNext(UInt16)
        /// The last block arrived and the JPEG is valid.
        case complete(Data)
        /// Not for us; keep waiting for the same index.
        case ignored(Ignored)
        /// This attempt cannot finish.
        case failed(Failure)
    }

    enum Ignored: Equatable {
        case waitingForFirstBlock(index: UInt16)
        case duplicate(index: UInt16)
        case outOfOrder(index: UInt16)
        case alreadyFinished
    }

    enum Failure: Error, Equatable {
        case transferEndedByGlasses
        case totalChanged(from: UInt16, to: UInt16)
        case emptyBlock(index: UInt16)
        case indexPastTotal(index: UInt16, total: UInt16)
        case tooLarge
        case notAJPEG
    }

    private(set) var total: UInt16?
    private(set) var wanted: UInt16 = 0
    private(set) var bytes: [UInt8] = []
    private(set) var isFinished = false

    init() {}

    mutating func accept(_ block: HeyCyanPhotoBlock) -> Outcome {
        guard !isFinished else { return .ignored(.alreadyFinished) }
        guard let total else {
            guard block.index == 0 else { return .ignored(.waitingForFirstBlock(index: block.index)) }
            return start(with: block)
        }
        if block.total == 0 { return finish(.failed(.transferEndedByGlasses)) }
        if block.total != total { return finish(.failed(.totalChanged(from: total, to: block.total))) }
        if block.index < wanted { return .ignored(.duplicate(index: block.index)) }
        if block.index > wanted { return .ignored(.outOfOrder(index: block.index)) }
        return keep(block, total: total)
    }

    private mutating func start(with block: HeyCyanPhotoBlock) -> Outcome {
        if block.total == 0 { return finish(.failed(.transferEndedByGlasses)) }
        if block.total > Self.maxBlocks { return finish(.failed(.tooLarge)) }
        total = block.total
        return keep(block, total: block.total)
    }

    private mutating func keep(_ block: HeyCyanPhotoBlock, total: UInt16) -> Outcome {
        guard block.index < total else { return finish(.failed(.indexPastTotal(index: block.index, total: total))) }
        guard !block.data.isEmpty else { return finish(.failed(.emptyBlock(index: block.index))) }
        guard bytes.count + block.data.count <= Self.maxBytes else { return finish(.failed(.tooLarge)) }
        bytes.append(contentsOf: block.data)
        wanted = block.index + 1
        guard wanted == total else { return .requestNext(wanted) }
        guard Self.isJPEG(bytes) else { return finish(.failed(.notAJPEG)) }
        return finish(.complete(Data(bytes)))
    }

    private mutating func finish(_ outcome: Outcome) -> Outcome {
        isFinished = true
        return outcome
    }

    static func isJPEG(_ bytes: [UInt8]) -> Bool {
        bytes.count >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8
            && bytes[bytes.count - 2] == 0xFF && bytes[bytes.count - 1] == 0xD9
    }
}
