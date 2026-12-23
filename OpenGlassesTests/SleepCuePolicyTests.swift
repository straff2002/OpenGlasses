import XCTest
@testable import OpenGlasses

/// Plan ON: the yawn, and the tones behind it.
final class SleepCuePolicyTests: XCTestCase {

    /// Read from the source tree and never played: a file that isn't there, or that `makeTone`
    /// can't read, would leave the wearer with the tones and nobody noticing.
    func testTheRecordingIsAShortMono16BitWAV() throws {
        let url = SourceTree.appSourcesRoot.appendingPathComponent("Resources/Sounds/sleep-yawn.wav")
        let bytes = [UInt8](try Data(contentsOf: url))
        func integer(_ at: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        func tag(_ at: Int) -> String { String(decoding: bytes[at..<at + 4], as: UTF8.self) }
        XCTAssertEqual(tag(0), "RIFF")
        XCTAssertEqual(tag(8), "WAVE")

        // Chunk by chunk: the file has one between the format and the samples.
        var chunks: [String: (start: Int, size: Int)] = [:]
        var at = 12
        while at + 8 <= bytes.count {
            let size = integer(at + 4, 4)
            chunks[tag(at)] = (at + 8, size)
            at += 8 + size + size % 2
        }
        let format = try XCTUnwrap(chunks["fmt "]).start
        let samples = try XCTUnwrap(chunks["data"])
        XCTAssertEqual(integer(format, 2), 1, "PCM")
        XCTAssertEqual(integer(format + 2, 2), 1, "mono")
        XCTAssertEqual(integer(format + 14, 2), 16, "16-bit")
        XCTAssertLessThanOrEqual(samples.start + samples.size, bytes.count, "the samples are all there")

        let seconds = Double(samples.size) / Double(integer(format + 8, 4))
        XCTAssertLessThanOrEqual(seconds, 3)
        XCTAssertGreaterThan(seconds, 0.5)
        XCTAssertEqual(seconds, SleepCuePolicy.recordingSeconds, accuracy: 0.05,
                       "the line about waking it waits this long")
    }

    func testTheTonesAreASlowFallAHandsFreeLinkCarries() {
        let notes = SleepCuePolicy.notes
        XCTAssertTrue(notes.allSatisfy { (300...3400).contains($0.frequency) })
        XCTAssertEqual(notes.map(\.frequency), notes.map(\.frequency).sorted(by: >))
        XCTAssertGreaterThan(SleepCuePolicy.seconds, 1)
    }
}
