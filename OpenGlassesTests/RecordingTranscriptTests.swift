import AVFoundation
import XCTest
@testable import OpenGlasses

/// A recording's transcript keeps the time of each line, whichever transcriber made it (Plan PH P1).
@MainActor
final class RecordingTranscriptTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - The saved list

    /// A list exactly as it was written before lines and sources existed.
    private static let oldList = #"""
    [{"id":"6F1E7C52-0E3B-4B54-9A53-0D8E1B1C6A01","title":"Recording — 1/12/26, 9:41 AM","startedAt":800000000,"duration":61.5,"audioFileName":"OG_Audio_1778307200_6F1E7C52-0E3B-4B54-9A53-0D8E1B1C6A01.m4a","transcript":"The valve is seized.","state":"done"},{"id":"6F1E7C52-0E3B-4B54-9A53-0D8E1B1C6A02","title":"Second","startedAt":700000000,"duration":5,"audioFileName":"b.m4a","transcript":"","state":"failed","failureReason":"No network."}]
    """#

    func testAnOldListOpensUnchanged() throws {
        try Data(Self.oldList.utf8).write(to: folder.appendingPathComponent(RecordedSessionStore.storageFileName))
        let sessions = RecordedSessionStore(documentsDirectory: folder, complianceMode: { false }).sessions
        XCTAssertEqual(sessions.map(\.title), ["Recording — 1/12/26, 9:41 AM", "Second"])
        XCTAssertEqual(sessions.first?.transcript, "The valve is seized.")
        XCTAssertEqual(sessions.last?.failureReason, "No network.")
        XCTAssertTrue(sessions.allSatisfy { $0.lines == nil && $0.source == nil })
    }

    func testLinesAndSourceAreKept() throws {
        let store = RecordedSessionStore(documentsDirectory: folder, complianceMode: { false })
        var session = Self.session(transcript: "Hello")
        session.lines = [RecordedLine(start: 1, end: 2.5, text: "Hello", speaker: 2)]
        session.source = .imported
        store.add(session)
        XCTAssertEqual(RecordedSessionStore(documentsDirectory: folder, complianceMode: { false }).sessions, [session])
    }

    /// One source this version doesn't know must not make the whole list unreadable.
    func testASourceFromALaterVersionStillOpens() throws {
        let later = Self.oldList.replacingOccurrences(of: #""state":"done""#, with: #""state":"done","source":"elsewhere""#)
        try Data(later.utf8).write(to: folder.appendingPathComponent(RecordedSessionStore.storageFileName))
        let sessions = RecordedSessionStore(documentsDirectory: folder, complianceMode: { false }).sessions
        XCTAssertEqual(sessions.count, 2)
        XCTAssertEqual(sessions.first?.source, RecordingSource(rawValue: "elsewhere"))
    }

    func testANewTranscriptReplacesTheLinesAndAnEmptyOneReplacesNothing() {
        var session = Self.session(transcript: "Old")
        session.lines = [RecordedLine(start: 0, end: 1, text: "Old")]
        let new = [RecordedLine(start: 0, end: 2, text: "New")]
        XCTAssertEqual(session.applyingTranscription("New", state: .done, lines: new).lines, new)
        XCTAssertNil(session.applyingTranscription("New", state: .done).lines)
        let failed = session.applyingTranscription("", state: .failed, failureReason: "No network.")
        XCTAssertEqual(failed.transcript, "Old")
        XCTAssertEqual(failed.lines, session.lines)
    }

    private static func session(title: String = "Test", transcript: String, lines: [RecordedLine]? = nil) -> RecordedSession {
        RecordedSession(id: UUID(), title: title, startedAt: Date(timeIntervalSince1970: 1_000), duration: 60,
                        audioFileName: "a.m4a", transcript: transcript, state: .done, failureReason: nil, lines: lines)
    }

    // MARK: - Which transcriber, in what order

    private struct Broken: LocalizedError { var errorDescription: String? { "It broke." } }

    private final class Tried { var engines: [String] = [] }

    private func transcriber(
        _ tried: Tried, cloudAllowed: Bool = false,
        cloud: Result<[SpeakerTurn], Error> = .success([]),
        apple: Result<[RecordedLine]?, Error> = .success(nil),
        tinyASR: Result<[RecordedLine]?, Error> = .success(nil),
        senseVoice: String? = nil, language: String = "en-US"
    ) -> RecordingTranscriber {
        RecordingTranscriber(
            engines: .init(
                cloud: { _ in tried.engines.append("cloud"); return try cloud.get() },
                apple: { _ in tried.engines.append("apple"); return try apple.get() },
                tinyASR: { _ in
                    let lines = try tinyASR.get()
                    if lines != nil { tried.engines.append("tinyasr") }
                    return lines
                },
                senseVoiceIsReady: { senseVoice != nil },
                senseVoice: { _, _ in tried.engines.append("sensevoice"); return senseVoice ?? "" }),
            locale: { Locale(identifier: language) }, chunkDuration: 1, deepgramAllowed: { cloudAllowed })
    }

    private let turns = [SpeakerTurn(speaker: 0, text: "Is it stuck?", start: 0.5, end: 2),
                         SpeakerTurn(speaker: 1, text: "The valve is seized.", start: 2.5, end: 5)]
    private let appleLines = [RecordedLine(start: 0.4, end: 1.8, text: "Is it stuck?")]

    func testTheCloudGoesFirstWhenAllowedAndKeepsItsTimesAndSpeakers() async {
        let tried = Tried()
        let outcome = await transcriber(tried, cloudAllowed: true, cloud: .success(turns), apple: .success(appleLines),
                                        senseVoice: "x").transcribe(fileURL: folder)
        XCTAssertEqual(tried.engines, ["cloud"])
        XCTAssertEqual(outcome, .success("Speaker 1: Is it stuck?\nSpeaker 2: The valve is seized.", lines: [
            RecordedLine(start: 0.5, end: 2, text: "Is it stuck?", speaker: 1),
            RecordedLine(start: 2.5, end: 5, text: "The valve is seized.", speaker: 2)]))
    }

    func testTheCloudIsNotTriedWithTheGateClosed() async {
        let tried = Tried()
        let outcome = await transcriber(tried, cloud: .success(turns), apple: .success(appleLines), senseVoice: "x")
            .transcribe(fileURL: folder)
        XCTAssertEqual(tried.engines, ["apple"])
        XCTAssertEqual(outcome, .success("Is it stuck?", lines: appleLines))
    }

    func testAppleTakesOverWhenTheCloudFailsOrHearsNothing() async {
        for cloud: Result<[SpeakerTurn], Error> in [.failure(Broken()), .success([])] {
            let tried = Tried()
            let outcome = await transcriber(tried, cloudAllowed: true, cloud: cloud, apple: .success(appleLines),
                                            senseVoice: "x").transcribe(fileURL: folder)
            XCTAssertEqual(tried.engines, ["cloud", "apple"])
            XCTAssertEqual(outcome, .success("Is it stuck?", lines: appleLines))
        }
    }

    /// Two and a half seconds in one-second pieces: each line covers its own piece and no more.
    func testSenseVoiceTakesOverWhenAppleCannotAndItsLinesCoverTheirPieces() async throws {
        let audio = try Self.writeAudio(seconds: 2.5, to: folder.appendingPathComponent("a.wav"))
        for apple: Result<[RecordedLine]?, Error> in [.success(nil), .failure(Broken()), .success([])] {
            let tried = Tried()
            let outcome = await transcriber(tried, apple: apple, senseVoice: " words ").transcribe(fileURL: audio)
            XCTAssertEqual(tried.engines, ["apple", "sensevoice", "sensevoice", "sensevoice"])
            guard case .success(let text, let lines) = outcome else { return XCTFail("\(outcome)") }
            XCTAssertEqual(text, "words\nwords\nwords")
            XCTAssertEqual(lines.map(\.start), [0, 1, 2])
            XCTAssertEqual(lines.map(\.end), [1, 2, 2.5])
        }
    }

    func testTinyASRTakesOverFromAppleAndGoesBeforeSenseVoice() async {
        for apple: Result<[RecordedLine]?, Error> in [.success(nil), .failure(Broken()), .success([])] {
            let tried = Tried()
            let outcome = await transcriber(tried, apple: apple, tinyASR: .success(appleLines), senseVoice: "x")
                .transcribe(fileURL: folder)
            XCTAssertEqual(tried.engines, ["apple", "tinyasr"])
            XCTAssertEqual(outcome, .success("Is it stuck?", lines: appleLines))
        }
    }

    func testARecordingTinyASRHeardNothingInIsFinishedAndAnErrorIsNot() async {
        let silent = await transcriber(Tried(), tinyASR: .success([])).transcribe(fileURL: folder)
        XCTAssertEqual(silent, .success("", lines: []))
        let broken = await transcriber(Tried(), tinyASR: .failure(Broken())).transcribe(fileURL: folder)
        XCTAssertEqual(broken, .failure("It broke."))
    }

    func testWhatIsNeededDependsOnTheLanguage() async {
        func reason(_ language: String) async -> String {
            guard case .unavailable(let reason) = await transcriber(Tried(), language: language)
                .transcribe(fileURL: folder) else { return "not unavailable" }
            return reason
        }
        let polish = await reason("pl-PL"), english = await reason("en-NZ"), swedish = await reason("sv-SE")
        let name = TinyASRModelBundle.bundle(for: Locale(identifier: "pl-PL"))?.displayName ?? "none"
        XCTAssertTrue(polish.contains(name), polish)
        XCTAssertTrue(english.contains("speech recognition model"), english)
        XCTAssertFalse(swedish.contains("download"), swedish)
    }

    func testWithNothingReadyItSaysWhy() async {
        let unavailable = await transcriber(Tried()).transcribe(fileURL: folder)
        guard case .unavailable = unavailable else { return XCTFail("\(unavailable)") }
        let failed = await transcriber(Tried(), apple: .failure(Broken())).transcribe(fileURL: folder)
        XCTAssertEqual(failed, .failure("It broke."))
        let silent = await transcriber(Tried(), apple: .success([])).transcribe(fileURL: folder)
        XCTAssertEqual(silent, .success("", lines: []), "listened to, with no speech in it")
    }

    // MARK: - Lines

    func testALoneSpeakerIsNotNumbered() {
        let lines = RecordedLine.lines(from: [SpeakerTurn(speaker: 0, text: " Just me ", start: nil, end: 3),
                                              SpeakerTurn(speaker: 0, text: " ", start: 3, end: 4),
                                              SpeakerTurn(speaker: 0, text: "Again", start: nil, end: nil)])
        XCTAssertEqual(lines, [RecordedLine(start: 0, end: 3, text: "Just me"), RecordedLine(start: 3, end: 3, text: "Again")])
    }

    func testOneLongTurnIsBrokenIntoLinesThatStillReadAsOneSpeaker() {
        // A word a second, a sentence every ten words, for a minute.
        let words = (0..<60).map {
            DiarizedWord(word: $0 % 10 == 9 ? "end." : "word", start: Double($0), end: Double($0) + 0.5,
                         speaker: 0, confidence: nil)
        }
        XCTAssertEqual(SpeakerSegmentMerger.groupWords(words).count, 1, "as live captions have it")
        let turns = SpeakerSegmentMerger.groupWords(words, maxSeconds: 20)
        XCTAssertEqual(turns.compactMap(\.start), [0, 10, 20, 30, 40, 50])
        // No sentence to break at: the limit does it.
        let unbroken = words.map { DiarizedWord(word: "word", start: $0.start, end: $0.end, speaker: 0, confidence: nil) }
        XCTAssertTrue(SpeakerSegmentMerger.groupWords(unbroken, maxSeconds: 20)
            .allSatisfy { ($0.end ?? 0) - ($0.start ?? 0) <= 21 })

        let two = [SpeakerTurn(speaker: 0, text: "One.", start: 0, end: 1), SpeakerTurn(speaker: 0, text: "Two.", start: 1, end: 2),
                   SpeakerTurn(speaker: 1, text: "Three.", start: 2, end: 3)]
        XCTAssertEqual(RecordingTranscriber.join(turns: two), "Speaker 1: One. Two.\nSpeaker 2: Three.")
    }

    func testAResultReplacesWhatWasHeardForTheSameAudio() {
        typealias Piece = AppleFileTranscriber.Piece
        var pieces: [Piece] = []
        for piece in [Piece(start: 0, end: 2, text: "the val"), Piece(start: 0, end: 4, text: "the valve is"),
                      Piece(start: 0, end: 3, text: "The valve"), Piece(start: 3, end: 6, text: " is seized."),
                      Piece(start: 6, end: 7, text: " ")] {
            AppleFileTranscriber.add(piece, to: &pieces)
        }
        XCTAssertEqual(AppleFileTranscriber.lines(from: pieces),
                       [RecordedLine(start: 0, end: 3, text: "The valve"), RecordedLine(start: 3, end: 6, text: "is seized.")])
    }

    func testTheLineAtATime() {
        let lines = [RecordedLine(start: 2, end: 4, text: "a"), RecordedLine(start: 10, end: 12, text: "b")]
        XCTAssertEqual(RecordedLine.index(at: 0, in: lines), 0)
        XCTAssertEqual(RecordedLine.index(at: 9.9, in: lines), 0)
        XCTAssertEqual(RecordedLine.index(at: 10, in: lines), 1)
        XCTAssertEqual(RecordedLine.index(at: 99, in: lines), 1)
        XCTAssertNil(RecordedLine.index(at: 0, in: []))
    }

    /// A line that covers a whole piece shows the piece, not a start it can't vouch for.
    func testACoarseLineShowsItsSpan() {
        XCTAssertEqual(RecordingTimeFormatter.string(for: RecordedLine(start: 65, end: 70, text: "")), "1:05")
        XCTAssertEqual(RecordingTimeFormatter.string(for: RecordedLine(start: 30, end: 60, text: "")), "0:30–1:00")
        XCTAssertEqual(RecordingTimeFormatter.string(from: 3_725), "1:02:05")
    }

    // MARK: - Search

    func testSearchIgnoresCaseAndAccentsAndOpensAtTheLine() async throws {
        let valve = RecordedLine(start: 14, end: 18, text: "La válvula está atascada y tarda tres días.")
        let plumber = Self.session(title: "Plumber", transcript: "Hola.\n\(valve.text)",
                                   lines: [RecordedLine(start: 0, end: 2, text: "Hola."), valve])
        let other = Self.session(title: "Dentist", transcript: "Rinse, please.")
        let hits = await RecordingSearch.hits(for: "VALVULA dias", in: [other, plumber])
        XCTAssertEqual(hits.map(\.sessionID), [plumber.id])
        XCTAssertEqual(hits.first?.line, valve)
        XCTAssertEqual(hits.first?.excerpt, valve.text)
    }

    func testSearchFindsTitlesAndTranscriptsWithoutLines() async {
        let old = Self.session(title: "Plumber", transcript: "The part takes three days.")
        let byTitle = await RecordingSearch.hits(for: "plumb", in: [old])
        XCTAssertEqual(byTitle, [.init(sessionID: old.id, line: nil, excerpt: nil)])
        let byText = await RecordingSearch.hits(for: "part", in: [old])
        XCTAssertEqual(byText, [.init(sessionID: old.id, line: nil, excerpt: "The part takes three days.")])
        let bothPlaces = await RecordingSearch.hits(for: "plumber three", in: [old])
        XCTAssertEqual(bothPlaces.count, 1)
        let missing = await RecordingSearch.hits(for: "plumber four", in: [old])
        XCTAssertEqual(missing, [])
        let blank = await RecordingSearch.hits(for: "  ", in: [old])
        XCTAssertEqual(blank, [])
    }

    func testOfTwoLinesTheEarlierOfTheBestIsOpened() throws {
        let lines = [RecordedLine(start: 0, end: 1, text: "a valve"), RecordedLine(start: 5, end: 6, text: "the seized valve"),
                     RecordedLine(start: 9, end: 10, text: "a seized valve")]
        let session = Self.session(transcript: lines.map(\.text).joined(separator: "\n"), lines: lines)
        XCTAssertEqual(RecordingSearch.hit(for: ["seized", "valve"], in: session)?.line, lines[1])
    }

    // MARK: - Import

    /// A second of a quiet tone for each second asked for.
    @discardableResult
    static func writeAudio(seconds: Double, to url: URL) throws -> URL {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let frames = AVAudioFrameCount(seconds * 16_000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) { samples[frame] = 0.1 * sin(Float(frame) * 0.1) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        // The file is finished when it is let go of.
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        return url
    }

    private var recordings: URL { folder.appendingPathComponent("Recordings", isDirectory: true) }

    private func importedNames() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: recordings.path)) ?? []
    }

    func testAnAudioFileIsCopiedInAndTheOriginalIsLeftAlone() async throws {
        let original = try Self.writeAudio(seconds: 2, to: folder.appendingPathComponent("Boiler visit.wav"))
        let made = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.creationDate: made], ofItemAtPath: original.path)
        let before = try Data(contentsOf: original)

        let imported = try await RecordingImporter.copy(original, into: recordings, complianceMode: false)
        XCTAssertEqual(imported.title, "Boiler visit")
        XCTAssertEqual(imported.duration, 2, accuracy: 0.01)
        XCTAssertEqual(imported.startedAt.timeIntervalSince1970, made.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(importedNames(), [imported.fileName])
        XCTAssertNil(AudioRecordingService.recordingDate(fromFileName: imported.fileName),
                     "never taken for one of the app's own at launch")
        XCTAssertEqual(try Data(contentsOf: original), before)
        XCTAssertEqual(try Data(contentsOf: recordings.appendingPathComponent(imported.fileName)), before)
    }

    func testAFileThatCannotBePlayedIsRefusedAndNothingIsLeft() async throws {
        let junk = folder.appendingPathComponent("broken.m4a")
        try Data("not audio at all".utf8).write(to: junk)
        await assertRefused(junk, .unreadable)
        XCTAssertTrue(FileManager.default.fileExists(atPath: junk.path))
    }

    func testOnlyAudioIsTaken() async throws {
        for name in ["notes.txt", "clip.mp4", "photo.jpg"] {
            let file = folder.appendingPathComponent(name)
            try Data("x".utf8).write(to: file)
            XCTAssertFalse(RecordingImporter.isAudioFile(file), name)
            await assertRefused(file, .notAudio)
        }
        XCTAssertTrue(RecordingImporter.isAudioFile(folder.appendingPathComponent("memo.m4a")))
        XCTAssertFalse(RecordingImporter.isAudioFile(try XCTUnwrap(URL(string: "https://example.com/memo.m4a"))))
    }

    private func assertRefused(_ url: URL, _ refusal: RecordingImporter.Refusal, line: UInt = #line) async {
        do {
            _ = try await RecordingImporter.copy(url, into: recordings, complianceMode: false)
            XCTFail("\(url.lastPathComponent) was taken", line: line)
        } catch {
            XCTAssertEqual(error as? RecordingImporter.Refusal, refusal, line: line)
        }
        XCTAssertEqual(importedNames(), [], line: line)
    }

    func testABlankOrImpossibleDateIsNotBelieved() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let made = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(RecordingImporter.date(recordedAt: Date(timeIntervalSince1970: -2_082_844_800), created: made, now: now), made)
        XCTAssertEqual(RecordingImporter.date(recordedAt: now.addingTimeInterval(60), created: nil, now: now), now)
        XCTAssertEqual(RecordingImporter.date(recordedAt: made, created: now, now: now), made)
    }

    func testTheAppOffersToTakeSharedAudio() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Info.plist")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let documents = try XCTUnwrap(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        let audio = try XCTUnwrap(documents.first { ($0["LSItemContentTypes"] as? [String]) == ["public.audio"] })
        XCTAssertEqual(audio["LSHandlerRank"] as? String, "Alternate", "whatever plays audio now keeps opening it")
    }
}
