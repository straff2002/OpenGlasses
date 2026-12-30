import Foundation

// A recording made on the watch, on its way to the phone. Foundation only and compiled into both
// targets (listed in `project.watch.yml`), so the watch that records and the phone that joins the
// pieces read the same keys and agree on the audio.

/// What the watch and the phone say to each other about a recording.
///
/// The watch records in short pieces and sends each as a file. When the recording ends it says how
/// many there were. The phone answers each with a receipt once it has it stored, and only then does
/// the watch let go of its copy. Everything can arrive late, twice or out of order.
enum WatchRecordingWire {
    /// The audio in every piece: 16 kHz, one channel, AAC. A piece in any other form isn't one of ours.
    static let sampleRate: Double = 16_000
    static let bitRate = 32_000
    /// A crash or an empty battery loses at most the piece being written.
    static let pieceSeconds: TimeInterval = 30
    /// About a week without stopping. A larger number is not believed.
    static let mostPieces = 20_000

    struct Piece: Hashable, Sendable {
        let recording: UUID
        /// When the recording began, to the second.
        let startedAt: Date
        /// From 0, with none left out.
        let number: Int

        init(recording: UUID, startedAt: Date, number: Int) {
            self.recording = recording
            self.startedAt = WatchRecordingWire.toTheSecond(startedAt)
            self.number = number
        }
    }

    struct Finish: Hashable, Sendable {
        let recording: UUID
        let startedAt: Date
        let pieceCount: Int

        init(recording: UUID, startedAt: Date, pieceCount: Int) {
            self.recording = recording
            self.startedAt = WatchRecordingWire.toTheSecond(startedAt)
            self.pieceCount = pieceCount
        }
    }

    enum Receipt: Equatable, Sendable {
        case piece(recording: UUID, number: Int)
        case finish(recording: UUID)
    }

    private static let eventKey = "event"
    private static let pieceEvent = "watchRecordingPiece"
    private static let finishEvent = "watchRecordingFinished"
    private static let receiptEvent = "watchRecordingReceived"
    private static let recordingKey = "recording"
    private static let startedKey = "started"
    private static let numberKey = "number"
    private static let countKey = "count"

    // MARK: - Watch to phone

    static func message(_ piece: Piece) -> [String: Any] {
        [eventKey: pieceEvent, recordingKey: piece.recording.uuidString,
         startedKey: seconds(piece.startedAt), numberKey: piece.number]
    }

    static func piece(from message: [String: Any]?) -> Piece? {
        guard let message, message[eventKey] as? String == pieceEvent,
              let recording = recording(in: message), let startedAt = startedAt(in: message),
              let number = message[numberKey] as? Int, (0..<mostPieces).contains(number) else { return nil }
        return Piece(recording: recording, startedAt: startedAt, number: number)
    }

    static func message(_ finish: Finish) -> [String: Any] {
        [eventKey: finishEvent, recordingKey: finish.recording.uuidString,
         startedKey: seconds(finish.startedAt), countKey: finish.pieceCount]
    }

    static func finish(from message: [String: Any]) -> Finish? {
        guard message[eventKey] as? String == finishEvent,
              let recording = recording(in: message), let startedAt = startedAt(in: message),
              let count = message[countKey] as? Int, (1...mostPieces).contains(count) else { return nil }
        return Finish(recording: recording, startedAt: startedAt, pieceCount: count)
    }

    // MARK: - Phone to watch

    static func message(_ receipt: Receipt) -> [String: Any] {
        switch receipt {
        case .piece(let recording, let number):
            return [eventKey: receiptEvent, recordingKey: recording.uuidString, numberKey: number]
        case .finish(let recording):
            return [eventKey: receiptEvent, recordingKey: recording.uuidString]
        }
    }

    static func receipt(from message: [String: Any]) -> Receipt? {
        guard message[eventKey] as? String == receiptEvent, let recording = recording(in: message) else { return nil }
        guard let value = message[numberKey] else { return .finish(recording: recording) }
        // A number that can't be read must not be taken for "all of it".
        guard let number = value as? Int else { return nil }
        return .piece(recording: recording, number: number)
    }

    // MARK: - Reading

    // `Int64` by name: `Int` is 32 bits on Apple Watch Series 8 and earlier.
    private static func seconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970) }

    /// As a message carries it, so one read back from a transfer is equal to the one that was sent.
    private static func toTheSecond(_ date: Date) -> Date {
        Date(timeIntervalSince1970: TimeInterval(seconds(date)))
    }

    private static func recording(in message: [String: Any]) -> UUID? {
        (message[recordingKey] as? String).flatMap(UUID.init(uuidString:))
    }

    /// Between 2020 and 2100: anything else is a clock that was never set.
    private static func startedAt(in message: [String: Any]) -> Date? {
        guard let seconds = message[startedKey] as? Int64,
              (1_577_836_800...4_102_444_800).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}
