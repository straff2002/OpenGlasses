import XCTest
@testable import OpenGlasses

/// A name typed for a caption speaker lasts as long as the connection that numbered the speakers,
/// and is never saved. The next session's Speaker 1 is somebody else, so nothing may give them the
/// last one's name. Lines already said keep the label they had.
@MainActor
final class SpeakerNamesForgottenTests: XCTestCase {

    private func entry(_ text: String, speaker: Int?, seq: UInt64) -> AmbientCaptionService.CaptionEntry {
        AmbientCaptionService.CaptionEntry(text: text, timestamp: Date(), seq: seq, speaker: speaker)
    }

    func testStoppingForgetsTheNamesAndKeepsTheLabelsOnLinesAlreadySaid() {
        let service = AmbientCaptionService()
        service.captionHistory = [entry("agreed", speaker: 1, seq: 3), entry("hello", speaker: 0, seq: 2),
                                  entry("no speaker", speaker: nil, seq: 1)]
        let ids = service.captionHistory.map(\.id)
        service.speakerRegistry.setName("Alice", for: 0)

        service.stop()

        XCTAssertEqual(service.speakerRegistry.namedSpeakerIds, [])
        XCTAssertEqual(service.speakerRegistry.displayLabel(for: 0), "Speaker 1", "the next Speaker 1 has no name")
        XCTAssertEqual(service.captionHistory.map { $0.labeledText(registry: service.speakerRegistry) },
                       ["Speaker 2: agreed", "Alice: hello", "no speaker"])
        XCTAssertEqual(service.captionHistory.map(\.id), ids, "the same lines, not new ones")
    }

    func testNamingTheNextSpeakerOneDoesNotRenameTheLastOne() {
        let service = AmbientCaptionService()
        service.captionHistory = [entry("hello", speaker: 0, seq: 1)]
        service.speakerRegistry.setName("Alice", for: 0)
        service.stop()

        service.speakerRegistry.setName("Bob", for: 0)
        service.captionHistory.insert(entry("hi", speaker: 0, seq: 2), at: 0)
        service.stop()

        XCTAssertEqual(service.captionHistory.map { $0.labeledText(registry: service.speakerRegistry) },
                       ["Bob: hi", "Alice: hello"])
    }

    func testTheMeetingTranscriptSettlesEachLineOnce() {
        var transcript = MeetingTranscriptBuffer()
        transcript.append(.init(text: "hello", timestamp: Date(), speaker: 0))
        transcript.settleSpeakers { _ in "Alice" }
        transcript.append(.init(text: "hi", timestamp: Date(), speaker: 0))
        transcript.append(.init(text: "a note", timestamp: Date()))
        transcript.settleSpeakers { _ in "Bob" }
        XCTAssertEqual(transcript.lines.map(\.settledSpeakerLabel), ["Alice", "Bob", nil])
    }

    func testAKeptSessionNamesEachLineAsItsOwnConnectionDid() throws {
        var recorder = CaptionSessionRecorder(startedAt: Date())
        recorder.append(text: "hello", original: nil, speaker: 0, at: Date())
        recorder.settleSpeakers { _ in "Alice" }
        recorder.append(text: "hi", original: nil, speaker: 0, at: Date())
        let session = try XCTUnwrap(recorder.finish(at: Date(), speakerLabel: { "Speaker \($0 + 1)" }))
        XCTAssertEqual(session.turns.map(\.speaker), ["Alice", "Speaker 1"])
    }

    // MARK: - What earlier versions saved

    func testTheSavedNamesAreRemovedAndNothingElse() {
        let suiteName = "SpeakerNamesForgottenTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Data(#"{"0":"Alice"}"#.utf8), forKey: "diarizationSpeakerNames")
        defaults.set(true, forKey: "diarizationEnabled")

        RetiredSpeakerNamesCleanup.run(defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "diarizationSpeakerNames"))
        XCTAssertTrue(defaults.bool(forKey: "diarizationEnabled"))
    }

    /// The registry has nowhere to save a name, nothing reads the old key, and launch removes it.
    func testNothingSavesASpeakerNameAndLaunchRunsTheCleanup() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let registry = try String(contentsOf: sources.appendingPathComponent(
            "Services/Diarization/SpeakerRegistry.swift"), encoding: .utf8)
        for store in ["UserDefaults", "FileManager", "KeychainService", "write(to"] {
            XCTAssertFalse(registry.contains(store), "SpeakerRegistry names \(store)")
        }
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard url.lastPathComponent != "RetiredSpeakerNamesCleanup.swift" else { continue }
            XCTAssertFalse(try String(contentsOf: url, encoding: .utf8)
                .contains(RetiredSpeakerNamesCleanup.retiredPreferenceKey), "\(url.lastPathComponent) reads the retired key")
        }
        let app = try String(contentsOf: sources.appendingPathComponent("App/OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("RetiredSpeakerNamesCleanup.run()"))
    }
}
