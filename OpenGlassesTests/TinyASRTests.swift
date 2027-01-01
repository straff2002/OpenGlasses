import XCTest
@testable import OpenGlasses

/// Transcribing recordings with a downloaded TinyASR model (Plan PX).
@MainActor
final class TinyASRTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func bundle(_ language: String) -> TinyASRModelBundle? {
        TinyASRModelBundle.bundle(for: Locale(identifier: language))
    }

    // MARK: - Languages

    func testEachLanguageHasItsModel() {
        let expected = ["ar-SA": "ar", "cs-CZ": "pl-cs-sk", "he-IL": "he", "hu-HU": "hu-fi-et",
                        "nl-BE": "nl-sv-no-da-is-af", "pl-PL": "pl-cs-sk", "ru-RU": "en-ru-uk", "uk-UA": "en-ru-uk"]
        for (language, id) in expected { XCTAssertEqual(bundle(language)?.id, id, language) }
        // Apple has these, or the model was never compared in them.
        for language in ["en-US", "de-DE", "sv-SE", "fi-FI", "ja-JP"] { XCTAssertNil(bundle(language), language) }
    }

    /// Given another language it writes down the nearest of its own, so it must not be asked.
    func testSenseVoiceIsAskedOnlyForLanguagesItHas() {
        for language in ["en-NZ", "zh-CN", "ja-JP", "ko-KR", "yue-CN"] {
            XCTAssertTrue(ASRModelBundle.hears(Locale(identifier: language)), language)
        }
        for language in ["pl-PL", "nl-NL", "fr-FR", "ru-RU"] {
            XCTAssertFalse(ASRModelBundle.hears(Locale(identifier: language)), language)
        }
    }

    func testSettingsListsThisLanguageAndWhatIsInstalled() {
        func ids(_ language: String, installed: [String]) -> [String] {
            RecordingLanguageModelRow.bundlesForSettings(locale: Locale(identifier: language)) {
                installed.contains($0.id)
            }.map(\.id)
        }
        XCTAssertEqual(ids("en-US", installed: []), [])
        XCTAssertEqual(ids("pl-PL", installed: []), ["pl-cs-sk"])
        XCTAssertEqual(ids("pl-PL", installed: ["pl-cs-sk", "he"]), ["he", "pl-cs-sk"])
        XCTAssertEqual(ids("en-US", installed: ["ar"]), ["ar"])
    }

    // MARK: - The download

    /// "hello" packed by gzip, with a file name in its header.
    private static let packed = Data(base64Encoded: "H4sICAEAAAAC/2hlbGxvLnR4dADLSM3JyQcAhqYQNgUAAAA=")!

    private func download(_ contents: Data) async -> TinyASRModelDownloader {
        let file = TinyASRModelBundle.File(name: "t.tzf", bytes: Int64(Self.packed.count), sha256: "201b5c4921cfd6f76bd0b48428fe26b569de9dbd9c3c0707b3e97f357b07d2dc")
        let bundle = TinyASRModelBundle(id: "t", languages: ["pl"], model: file)
        let downloader = TinyASRModelDownloader(
            bundle: bundle, modelDirectory: folder.appendingPathComponent("model"),
            installer: TinyASRModelBundle.installer { url, destination, _ in
                // The detector's contents are pinned too, so only the first file can pass here.
                if url.lastPathComponent != "t.tzf.gz" { throw URLError(.cancelled) }
                try contents.write(to: destination)
                return Int64(contents.count)
            })
        await downloader.download()
        return downloader
    }

    func testAChangedFileIsRefusedBeforeItIsUnpacked() async {
        var changed = Self.packed
        changed[changed.count - 1] ^= 1
        let downloader = await download(changed)
        XCTAssertEqual(downloader.state, .failed(reason: ModelDownloadError.incompleteDownload(missing: "t.tzf").errorDescription!))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("model").path))
    }

    func testARightFileIsAcceptedAndAFailureAfterItInstallsNothing() async {
        let downloader = await download(Self.packed)
        guard case .failed(let reason) = downloader.state else { return XCTFail("\(downloader.state)") }
        XCTAssertFalse(reason.contains("t.tzf"), reason)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("model").path))
    }

    func testUnpacking() throws {
        let from = folder.appendingPathComponent("a.gz"), to = folder.appendingPathComponent("a")
        try Self.packed.write(to: from)
        try TinyASRModelBundle.unpack(from, to: to)
        XCTAssertEqual(try Data(contentsOf: to), Data("hello".utf8))

        for broken in [Data(), Data("hello".utf8), Data(Self.packed.prefix(12)), Self.packed.dropLast(6)] {
            try broken.write(to: from)
            XCTAssertThrowsError(try TinyASRModelBundle.unpack(from, to: to), "\(broken.count) bytes")
        }
    }

    func testEveryFileIsPinnedAtAFixedVersion() {
        for bundle in TinyASRModelBundle.all {
            XCTAssertEqual(bundle.files.count, 2)
            XCTAssertEqual(bundle.requiredFiles.last, "silero_vad.onnx")
            XCTAssertFalse(bundle.displayName.isEmpty)
            for file in bundle.files {
                XCTAssertEqual(file.sha256.count, 64, file.name)
                let url = bundle.url(for: file)
                XCTAssertEqual(url.scheme, "https")
                XCTAssertNotNil(url.path.range(of: "/resolve/[0-9a-f]{40}/models/", options: .regularExpression), url.path)
            }
        }
        XCTAssertEqual(Set(TinyASRModelBundle.all.map(\.directoryName)).count, TinyASRModelBundle.all.count)
    }

    // MARK: - Words and lines

    private func word(_ start: TimeInterval, _ end: TimeInterval, _ text: String, joins: Bool = false)
        -> TinyASRTranscriber.Word {
        .init(start: start, end: end, joins: joins, text: text)
    }

    func testReadingTheEnginesWords() {
        XCTAssertEqual(TinyASRTranscriber.words(from: "0.50\t1.00\t0\tDzień\n1.00\t1.25\t1\t!\n"),
                       [word(0.5, 1, "Dzień"), word(1, 1.25, "!", joins: true)])
        XCTAssertEqual(TinyASRTranscriber.words(from: "nonsense\n1\t2\n\n1.00\t2.00\t0\t\n"), [])
    }

    func testALineEndsWithASentenceOnceItIsLongEnough() {
        let lines = TinyASRTranscriber.lines(from: [
            word(0, 1, "Tak."), word(1, 3, "To"), word(3, 6, "zawór"), word(6, 6.1, ".", joins: true),
            word(6.5, 7, "Wymień"), word(7, 8, "go."),
        ])
        XCTAssertEqual(lines, [RecordedLine(start: 0, end: 6.1, text: "Tak. To zawór."),
                               RecordedLine(start: 6.5, end: 8, text: "Wymień go.")])
    }

    func testASilenceStartsALineAndNoLineRunsOn() {
        let paused = TinyASRTranscriber.lines(from: [word(0, 1, "raz"), word(60, 61, "dwa")])
        XCTAssertEqual(paused.map(\.start), [0, 60])
        let unpunctuated = TinyASRTranscriber.lines(from: (0..<100).map { word(Double($0), Double($0) + 0.9, "no") })
        XCTAssertEqual(unpunctuated.map { $0.text.split(separator: " ").count }.reduce(0, +), 100)
        XCTAssertTrue(unpunctuated.allSatisfy { $0.end - $0.start < RecordedLine.spanShownBeyond })
        XCTAssertEqual(TinyASRTranscriber.lines(from: []), [])
    }

    // MARK: - The engine

    func testWithoutAModelItLeavesTheRecordingToTheNext() async throws {
        for language in ["pl-PL", "en-US"] {
            let lines = try await TinyASRTranscriber.lines(in: folder, locale: Locale(identifier: language),
                                                           modelDirectory: folder)
            XCTAssertNil(lines)
        }
    }

    /// Reaches the engine itself: files that are not a model are an error, not a crash.
    func testADamagedModelIsAnError() async throws {
        for name in try XCTUnwrap(bundle("pl-PL")).requiredFiles {
            try Data("not a model".utf8).write(to: folder.appendingPathComponent(name))
        }
        let audio = folder.appendingPathComponent("a.wav")
        try Self.writeSilence(seconds: 1, to: audio)
        do {
            _ = try await TinyASRTranscriber.lines(in: audio, locale: Locale(identifier: "pl-PL"), modelDirectory: folder)
            XCTFail("opened")
        } catch {
            XCTAssertEqual(error as? TinyASRError, .couldNotOpenModel)
        }
    }

    private static func writeSilence(seconds: Int, to url: URL) throws {
        let count = UInt32(seconds * 16_000 * 2)
        var data = Data("RIFF".utf8)
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        add(36 + count)
        data.append(Data("WAVEfmt ".utf8))
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(16_000)); add(UInt32(32_000)); add(UInt16(2)); add(UInt16(16))
        data.append(Data("data".utf8))
        add(count)
        data.append(Data(count: Int(count)))
        try data.write(to: url)
    }
}
