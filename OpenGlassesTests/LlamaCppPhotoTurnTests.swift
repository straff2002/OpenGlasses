import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import OpenGlasses

/// Plan PG P3: a photo turn on the GGUF backend, against a fake engine.
///
/// The fake proves what is about calls made and not made: the vision file is opened only when a photo
/// comes and given back before the reply, every way a turn can fail ends it with a typed error, and a
/// model without the file still says it sees no photos. It proves nothing about what a real model says
/// about a real photo; that needs a phone.
final class LlamaCppPhotoTurnTests: XCTestCase {

    // MARK: - Fake engine

    private final class FakeEngine: LlamaEngine, @unchecked Sendable {
        enum Call: Equatable {
            case loadVision(gpu: Bool, maxTokens: Int)
            case freeVision
            case createPrompt(markers: Int, pictures: Int)
            case freePrompt
            case encode(index: Int)
            case decodePicture(index: Int, position: Int)
            case decode(count: Int, position: Int, wantsLogits: Bool)
            case clearMemory
            case sample
            case freeContext
        }

        enum Failure { case loadVision, unsupported, split, encode, decodePicture }

        private let lock = NSLock()
        private var _calls: [Call] = []
        private var sampleIndex = 0
        private var chunksByPrompt: [UInt: [LlamaVisionChunk]] = [:]
        private var nextPrompt: UInt = 10
        private var marker = ""

        var failure: Failure?
        var visionBytes: Int64 = 0
        var pictureTokens = 100
        var picturePositions = 14
        /// Runs inside `encodePicture`, for a cancel that arrives while the encoder works.
        var onEncode: (@Sendable () -> Void)?
        private(set) var renderedPrompts: [String] = []
        private(set) var contextOptions: LlamaContextOptions?
        private(set) var modelOptions: LlamaModelOptions?
        private(set) var modelLoads = 0

        private static let end: LlamaToken = 9_999
        private let pieces: [[UInt8]] = [Array("Three".utf8), Array(" circles".utf8)]

        var calls: [Call] {
            lock.lock(); defer { lock.unlock() }
            return _calls
        }

        private func note(_ call: Call) {
            lock.lock(); _calls.append(call); lock.unlock()
        }

        func loadModel(atPath path: String, options: LlamaModelOptions) throws -> LlamaModelHandle {
            modelOptions = options
            modelLoads += 1
            return LlamaModelHandle(bits: 1)
        }
        func freeModel(_ model: LlamaModelHandle) {}
        func metadataValue(_ model: LlamaModelHandle, key: String) -> String? {
            ["general.architecture": "llama", "llama.context_length": "8192", "llama.block_count": "16",
             "llama.embedding_length": "1024", "llama.attention.head_count": "16",
             "llama.attention.head_count_kv": "4"][key]
        }
        func chatTemplate(_ model: LlamaModelHandle, named name: String?) -> String? { "{{ messages }}" }
        func trainingContextTokens(_ model: LlamaModelHandle) -> Int { 8_192 }
        func vocabularyAddsBOS(_ model: LlamaModelHandle) -> Bool { false }
        func beginningOfSequencePiece(_ model: LlamaModelHandle) -> String? { nil }
        func isEndOfGeneration(_ model: LlamaModelHandle, token: LlamaToken) -> Bool { token == Self.end }

        func applyChatTemplate(_ template: String, turns: [LlamaChatTurn], addAssistantHeader: Bool) throws -> String {
            turns.map { "<|\($0.role)|>\($0.content)\n" }.joined() + (addAssistantHeader ? "<|assistant|>" : "")
        }

        func tokenize(_ model: LlamaModelHandle, text: String, addSpecial: Bool, parseSpecial: Bool) throws -> [LlamaToken] {
            (0..<max(1, text.count / 4)).map { LlamaToken($0) }
        }
        func tokenBytes(_ model: LlamaModelHandle, token: LlamaToken) -> [UInt8] {
            pieces.indices.contains(Int(token)) ? pieces[Int(token)] : []
        }

        func createContext(_ model: LlamaModelHandle, options: LlamaContextOptions) throws -> LlamaContextHandle {
            contextOptions = options
            return LlamaContextHandle(bits: 2)
        }
        func freeContext(_ context: LlamaContextHandle) { note(.freeContext) }
        func contextTokens(_ context: LlamaContextHandle) -> Int { contextOptions?.contextTokens ?? 0 }
        func batchTokens(_ context: LlamaContextHandle) -> Int { contextOptions?.batchTokens ?? 0 }
        func clearMemory(_ context: LlamaContextHandle) { note(.clearMemory) }
        func synchronize(_ context: LlamaContextHandle) {}
        func setCancelled(_ context: LlamaContextHandle, _ cancelled: Bool) {}
        func decode(_ context: LlamaContextHandle, tokens: [LlamaToken], position: Int, wantsLogitsForLast: Bool) throws {
            note(.decode(count: tokens.count, position: position, wantsLogits: wantsLogitsForLast))
        }

        func createSampler(_ model: LlamaModelHandle, options: LlamaSamplerOptions) throws -> LlamaSamplerHandle {
            LlamaSamplerHandle(bits: 3)
        }
        func freeSampler(_ sampler: LlamaSamplerHandle) {}
        func resetSampler(_ sampler: LlamaSamplerHandle) { sampleIndex = 0 }
        func sample(_ sampler: LlamaSamplerHandle, context: LlamaContextHandle) throws -> LlamaToken {
            note(.sample)
            defer { sampleIndex += 1 }
            return sampleIndex < pieces.count ? LlamaToken(sampleIndex) : Self.end
        }

        // Pictures

        func visionMemoryBytes(atPath path: String, options: LlamaVisionOptions) -> Int64 { visionBytes }

        func loadVision(atPath path: String, context: LlamaContextHandle,
                        options: LlamaVisionOptions) throws -> LlamaVisionHandle {
            note(.loadVision(gpu: options.useGPU, maxTokens: options.maxPictureTokens))
            marker = options.marker
            if failure == .loadVision { throw LlamaEngineError.visionLoadFailed }
            if failure == .unsupported { throw LlamaEngineError.visionUnsupported }
            return LlamaVisionHandle(bits: 4)
        }
        func freeVision(_ vision: LlamaVisionHandle) { note(.freeVision) }

        func createVisionPrompt(_ vision: LlamaVisionHandle, text: String, addSpecial: Bool,
                                pictures: [LlamaPicture]) throws -> LlamaVisionPromptHandle {
            let parts = text.components(separatedBy: marker)
            renderedPrompts.append(text)
            if failure == .split, renderedPrompts.count > 1 { throw LlamaEngineError.pictureFailed }
            note(.createPrompt(markers: parts.count - 1, pictures: pictures.count))
            var chunks: [LlamaVisionChunk] = []
            for (offset, part) in parts.enumerated() {
                if offset > 0 {
                    chunks.append(.picture(index: chunks.count, tokens: pictureTokens, positions: picturePositions))
                }
                if !part.isEmpty { chunks.append(.text((0..<max(1, part.count / 4)).map { LlamaToken($0) })) }
            }
            nextPrompt += 1
            chunksByPrompt[nextPrompt] = chunks
            return LlamaVisionPromptHandle(bits: nextPrompt)
        }
        func visionPromptChunks(_ prompt: LlamaVisionPromptHandle) -> [LlamaVisionChunk] {
            chunksByPrompt[prompt.bits] ?? []
        }
        func freeVisionPrompt(_ prompt: LlamaVisionPromptHandle) { note(.freePrompt) }
        func encodePicture(_ vision: LlamaVisionHandle, prompt: LlamaVisionPromptHandle, index: Int) throws {
            note(.encode(index: index))
            onEncode?()
            if failure == .encode { throw LlamaEngineError.pictureFailed }
        }
        func decodePicture(_ vision: LlamaVisionHandle, prompt: LlamaVisionPromptHandle, index: Int, position: Int) throws {
            note(.decodePicture(index: index, position: position))
            if failure == .decodePicture { throw LlamaEngineError.decodeFailed }
        }
    }

    // MARK: - Fixtures

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("gguf-photo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func installation(withVisionFile: Bool = true, contextLength: Int = 4096) throws -> InstalledLocalModel {
        let bytes = Data(repeating: 0x47, count: 1024)
        try bytes.write(to: directory.appendingPathComponent("model.gguf"))
        try bytes.write(to: directory.appendingPathComponent("mmproj.gguf"))
        let weights = LocalModelFile(relativePath: "model.gguf", byteCount: 1024,
                                     sha256: String(repeating: "a", count: 64), role: .weights)
        let vision = LocalModelFile(relativePath: "mmproj.gguf", byteCount: 1024,
                                    sha256: String(repeating: "b", count: 64), role: .projector)
        return InstalledLocalModel(
            descriptor: LocalModelDescriptor(
                id: LocalModelID("owner/repo#model.gguf"), displayName: "Test", runtime: .llamaCpp,
                repositoryID: "owner/repo", revision: "abc123", files: [weights, vision], capabilities: [.text],
                contextLength: contextLength, estimatedWeightsBytes: 1_000, estimatedWorkingBytes: 1_000,
                minimumHeadroomBytes: 0),
            storage: .managed(directoryName: "m"), installedAt: Date(timeIntervalSince1970: 0),
            validatedFiles: withVisionFile ? [weights, vision] : [weights])
    }

    private final class Memory: @unchecked Sendable { var available: Int64 = 0 }
    private let memory = Memory()

    private func loadedBackend(_ engine: FakeEngine, installation: InstalledLocalModel? = nil,
                               cpuOnly: Bool = false) async throws -> LlamaCppLocalInferenceBackend {
        let root = directory!
        let memory = memory
        let backend = LlamaCppLocalInferenceBackend(
            engine: engine, directoryForInstallation: { _ in root },
            availableProcessBytes: { memory.available }, appFootprintBytes: { 0 },
            thermalState: { .nominal }, monotonicNanoseconds: { 0 }, isRuntimeEnabled: { true })
        let model = try installation ?? self.installation()
        _ = try await backend.load(model, configuration: LocalLoadConfiguration(
            contextLength: model.descriptor.contextLength, batchSize: 512, cpuOnly: cpuOnly))
        return backend
    }

    private static func jpeg(width: Int = 40, height: Int = 20, orientation: Int = 1,
                             left: CGColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(left)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyOrientation: orientation,
                                    kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func request(_ messages: [LocalChatMessage] = [.system("Be brief."), .user("How many circles?")],
                         photos: Int = 1, maxOutputTokens: Int = 64) throws -> LocalGenerationRequest {
        LocalGenerationRequest(messages: messages,
                               images: try (0..<photos).map { _ in LocalImageInput(data: try Self.jpeg()) },
                               maxOutputTokens: maxOutputTokens)
    }

    private func reply(_ backend: LlamaCppLocalInferenceBackend, _ request: LocalGenerationRequest) async throws
        -> (text: String, stats: LocalGenerationStats?) {
        var text = ""
        var stats: LocalGenerationStats?
        for try await event in backend.generateEvents(request) {
            if case .text(let chunk) = event { text += chunk }
            if case .stats(let report) = event { stats = report }
        }
        return (text, stats)
    }

    private func failure(_ backend: LlamaCppLocalInferenceBackend, _ request: LocalGenerationRequest,
                         file: StaticString = #filePath, line: UInt = #line) async -> Error? {
        do {
            _ = try await reply(backend, request)
            XCTFail("expected the turn to fail", file: file, line: line)
            return nil
        } catch { return error }
    }

    /// Nothing the vision library made outlives the turn, and nothing is freed twice.
    private func assertAllFreed(_ engine: FakeEngine, file: StaticString = #filePath, line: UInt = #line) {
        let calls = engine.calls
        XCTAssertEqual(calls.filter { $0 == .freeVision }.count, 1, file: file, line: line)
        let made = calls.filter { if case .createPrompt = $0 { return true } else { return false } }.count
        XCTAssertEqual(calls.filter { $0 == .freePrompt }.count, made, file: file, line: line)
    }

    // MARK: - A photo turn

    func testTheVisionFileIsOpenedOnlyWhenAPhotoComes() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        let sees = await backend.loadedModel?.supportsVision
        XCTAssertEqual(sees, true)

        _ = try await reply(backend, LocalGenerationRequest(messages: [.user("Hello?")], maxOutputTokens: 64))
        XCTAssertFalse(engine.calls.contains { if case .loadVision = $0 { return true } else { return false } })

        let answer = try await reply(backend, request())
        XCTAssertEqual(answer.text, "Three circles")
        XCTAssertTrue(engine.calls.contains(.loadVision(gpu: true, maxTokens: LlamaCppLocalInferenceBackend.maximumPhotoTokens)))
        assertAllFreed(engine)
    }

    func testThePromptIsReadInOrderAndOnlyItsLastTokenAsksForAnAnswer() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        _ = try await reply(backend, request())

        let reading = engine.calls.filter {
            switch $0 {
            case .decode, .encode, .decodePicture: return true
            default: return false
            }
        }
        guard case .decode(let before, 0, false) = reading[0] else { return XCTFail("the text before the photo comes first") }
        XCTAssertEqual(reading[1], .encode(index: 1))
        XCTAssertEqual(reading[2], .decodePicture(index: 1, position: before))
        guard case .decode(_, let after, true) = reading[3] else { return XCTFail("the question comes after the photo") }
        XCTAssertEqual(after, before + engine.picturePositions,
                       "a photo moves the position on by less than the room it takes")
    }

    func testTheVisionFileIsGivenBackBeforeTheReplyIsWritten() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        _ = try await reply(backend, request())
        let freed = try XCTUnwrap(engine.calls.firstIndex(of: .freeVision))
        let sampled = try XCTUnwrap(engine.calls.firstIndex(of: .sample))
        XCTAssertLessThan(freed, sampled)
    }

    func testThePhotoGoesInFrontOfTheLastQuestion() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        _ = try await reply(backend, request([.system("S"), .user("Earlier"), .assistant("Yes"), .user("And this?")]))
        let prompt = try XCTUnwrap(engine.renderedPrompts.last)
        XCTAssertNotNil(prompt.range(of: #"<\|user\|>Earlier\n"#, options: .regularExpression))
        XCTAssertNotNil(prompt.range(of: #"<\|user\|><__photo_[0-9A-F-]+__>And this\?"#, options: .regularExpression))
    }

    func testTheReportSaysWhatThePhotoTook() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        let first = try await reply(backend, request())
        let stats = try XCTUnwrap(first.stats)
        XCTAssertEqual(stats.photoTokens, engine.pictureTokens)
        XCTAssertGreaterThan(stats.promptTokens, engine.pictureTokens)
        let second = try await reply(backend, LocalGenerationRequest(messages: [.user("Hello?")], maxOutputTokens: 64))
        XCTAssertNil(try XCTUnwrap(second.stats).photoTokens)
    }

    func testATextTurnAfterAPhotoAnswers() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        _ = try await reply(backend, request())
        let next = try await reply(backend, LocalGenerationRequest(messages: [.user("And now?")], maxOutputTokens: 64))
        XCTAssertEqual(next.text, "Three circles")
        assertAllFreed(engine)
    }

    // MARK: - On the CPU

    func testAModelLoadedForTheCPUKeepsItsPhotosOffTheGPUToo() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine, cpuOnly: true)
        let onCPU = await backend.loadedModel?.runsOnCPU
        XCTAssertEqual(onCPU, true)
        XCTAssertEqual(engine.modelOptions?.cpuOnly, true)
        XCTAssertEqual(engine.contextOptions?.offloadKVCache, false)
        _ = try await reply(backend, request())
        XCTAssertTrue(engine.calls.contains(.loadVision(gpu: false, maxTokens: LlamaCppLocalInferenceBackend.maximumPhotoTokens)))
    }

    func testAskingForTheCPULoadsAModelOnTheGPUAgain() async throws {
        let engine = FakeEngine()
        let model = try installation()
        let backend = try await loadedBackend(engine, installation: model)
        _ = try await backend.load(model, configuration: LocalLoadConfiguration(contextLength: 4096, cpuOnly: true))
        XCTAssertEqual(engine.modelLoads, 2)
        XCTAssertTrue(engine.calls.contains(.freeContext), "the first copy goes before the second is made")
    }

    // MARK: - Without the vision file

    func testAModelWithoutItsVisionFileSaysItSeesNoPhotos() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine, installation: installation(withVisionFile: false))
        let sees = await backend.loadedModel?.supportsVision
        XCTAssertEqual(sees, false)
        let error = await failure(backend, try request())
        XCTAssertEqual(error as? LocalInferenceError, .visionNotAvailable)
        XCTAssertTrue(engine.calls.isEmpty, "refused before the engine is asked for anything")
    }

    func testADamagedVisionFileLeavesATextOnlyModel() async throws {
        let model = try installation()
        try Data([1]).write(to: directory.appendingPathComponent("mmproj.gguf"))
        let backend = try await loadedBackend(FakeEngine(), installation: model)
        let sees = await backend.loadedModel?.supportsVision
        XCTAssertEqual(sees, false)
    }

    func testAVisionFileAddedLaterNeedsNoSecondLoad() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine, installation: installation(withVisionFile: false))
        let refreshed = try await backend.load(installation(), configuration: LocalLoadConfiguration(contextLength: 4096))
        XCTAssertTrue(refreshed.supportsVision)
        XCTAssertEqual(engine.modelLoads, 1)
        let answer = try await reply(backend, request())
        XCTAssertEqual(answer.text, "Three circles")
    }

    // MARK: - Failing

    func testAPhotoThatIsNotAPictureEndsTheTurn() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        let error = await failure(backend, LocalGenerationRequest(messages: [.user("?")],
                                                                  images: [LocalImageInput(data: Data([1, 2, 3]))],
                                                                  maxOutputTokens: 64))
        XCTAssertEqual(error as? LlamaBackendError, .photoUnreadable)
        XCTAssertTrue(engine.calls.isEmpty)
    }

    func testEveryEngineFaultEndsTheTurnWithAMessageAndFreesTheVisionFile() async throws {
        let expected: [(FakeEngine.Failure, LlamaBackendError)] = [
            (.loadVision, .visionFileUnusable), (.unsupported, .visionFileUnusable), (.split, .photoFailed),
            (.encode, .photoFailed), (.decodePicture, .engine(.decodeFailed)),
        ]
        for (fault, meaning) in expected {
            let engine = FakeEngine()
            engine.failure = fault
            let backend = try await loadedBackend(engine)
            let error = await failure(backend, try request())
            XCTAssertEqual(error as? LlamaBackendError, meaning, "\(fault)")
            XCTAssertFalse((error as? LlamaBackendError)?.errorDescription?.isEmpty ?? true, "\(fault)")
            if fault != .loadVision && fault != .unsupported { assertAllFreed(engine) }

            engine.failure = nil
            let next = try await reply(backend, try request())
            XCTAssertEqual(next.text, "Three circles", "\(fault): the next turn works")
        }
    }

    func testTooLittleMemoryIsRefusedBeforeTheVisionFileIsOpened() async throws {
        let engine = FakeEngine()
        engine.visionBytes = 500_000_000
        let backend = try await loadedBackend(engine)
        let needed = LlamaCppLocalInferenceBackend.photoBytes(measured: 500_000_000, fileBytes: 1024)
        memory.available = needed - 1
        let error = await failure(backend, try request())
        XCTAssertEqual(error as? LlamaBackendError,
                       .insufficientMemoryForPhoto(neededBytes: needed, availableBytes: needed - 1))
        XCTAssertTrue(engine.calls.isEmpty)

        memory.available = needed
        let answer = try await reply(backend, request())
        XCTAssertEqual(answer.text, "Three circles")
    }

    func testAnUnmeasuredVisionFileIsCountedFromItsSize() {
        let unmeasured = LlamaCppLocalInferenceBackend.photoBytes(measured: 0, fileBytes: 100_000_000)
        XCTAssertEqual(unmeasured, 100_000_000 + LlamaCppLocalInferenceBackend.assumedVisionWorkingBytes
                       + LlamaCppLocalInferenceBackend.photoReserveBytes)
    }

    /// Everything under the prompt's opening line, which names the assistant, gives way
    /// (`Config.compactVisionTurnPrompt`).
    func testALongSystemPromptGivesWayToThePhoto() async throws {
        let engine = FakeEngine()
        engine.pictureTokens = 400
        let backend = try await loadedBackend(engine, installation: installation(contextLength: 1024))
        let long = "You are Ada.\n" + String(repeating: "Say it plainly.\n", count: 400)
        let answer = try await reply(backend, request([.system(long), .user("How many circles?")]))
        XCTAssertEqual(answer.text, "Three circles")
        let sent = try XCTUnwrap(engine.renderedPrompts.last)
        XCTAssertTrue(sent.contains("You are Ada."))
        XCTAssertFalse(sent.contains("Say it plainly."))
        XCTAssertTrue(sent.contains("How many circles?"))
    }

    /// Instructions someone wrote as one long paragraph have nothing under the opening line to drop.
    func testAOneParagraphSystemPromptGivesWayToo() async throws {
        let engine = FakeEngine()
        engine.pictureTokens = 400
        let backend = try await loadedBackend(engine, installation: installation(contextLength: 1024))
        let long = "You are Ada. " + String(repeating: "Say it plainly. ", count: 400)
        let answer = try await reply(backend, request([.system(long), .user("How many circles?")]))
        XCTAssertEqual(answer.text, "Three circles")
        let sent = try XCTUnwrap(engine.renderedPrompts.last)
        XCTAssertTrue(sent.contains("You are Ada."))
        XCTAssertLessThan(sent.count, long.count / 4)
        XCTAssertTrue(sent.contains("How many circles?"))
    }

    func testAPhotoThatCannotFitTheContextIsRefusedWithCounts() async throws {
        let engine = FakeEngine()
        engine.pictureTokens = 5_000
        let backend = try await loadedBackend(engine)
        let error = await failure(backend, try request())
        guard case .promptTooLong(let tokens, _, let context)? = error as? LlamaBackendError else {
            return XCTFail("unexpected \(String(describing: error))")
        }
        XCTAssertGreaterThan(tokens, context)
        XCTAssertFalse(engine.calls.contains { if case .decode = $0 { return true } else { return false } })
        assertAllFreed(engine)
    }

    // MARK: - Cancelling

    func testACancelWhileThePhotoIsEncodedStopsBeforeItIsRead() async throws {
        let engine = FakeEngine()
        let backend = try await loadedBackend(engine)
        let encoding = expectation(description: "encoding")
        let release = DispatchSemaphore(value: 0)
        engine.onEncode = {
            encoding.fulfill()
            _ = release.wait(timeout: .now() + 5)
        }
        let photo = try request()
        let turn = Task { try await self.reply(backend, photo) }
        await fulfillment(of: [encoding], timeout: 5)
        let cancel = Task { await backend.cancelGeneration() }
        // Let the cancel reach the generation's task before the encoder returns.
        try await Task.sleep(nanoseconds: 100_000_000)
        release.signal()
        await cancel.value
        _ = try? await turn.value
        XCTAssertFalse(engine.calls.contains { if case .decodePicture = $0 { return true } else { return false } })
        XCTAssertFalse(engine.calls.contains(.sample))
        assertAllFreed(engine)

        engine.onEncode = nil
        let next = try await reply(backend, request())
        XCTAssertEqual(next.text, "Three circles")
    }

    // MARK: - The picture

    func testAPhotoIsShrunkTurnedUprightAndUnpackedToRGB() throws {
        let wide = try XCTUnwrap(LlamaPicture.decode(Self.jpeg(width: 400, height: 200), longestSide: 100))
        XCTAssertEqual([wide.width, wide.height], [100, 50])
        XCTAssertTrue(wide.isWhole)
        XCTAssertGreaterThan(wide.rgb[0], 200, "red on the left")
        XCTAssertLessThan(wide.rgb[2], 60)
        let lastInRow = (wide.width - 1) * 3
        XCTAssertGreaterThan(wide.rgb[lastInRow + 2], 200, "blue on the right")

        // Orientation 6: the camera was held upright, so the picture is turned a quarter clockwise.
        let turned = try XCTUnwrap(LlamaPicture.decode(Self.jpeg(width: 400, height: 200, orientation: 6), longestSide: 100))
        XCTAssertEqual([turned.width, turned.height], [50, 100])
        XCTAssertGreaterThan(turned.rgb[0], 200, "what was on the left is now at the top")
        XCTAssertGreaterThan(turned.rgb[turned.rgb.count - 1], 200)
    }

    func testAPictureWhoseBytesDoNotMatchItsSizeIsNotWhole() {
        XCTAssertFalse(LlamaPicture(width: 10, height: 10, rgb: Data(count: 299)).isWhole)
        XCTAssertFalse(LlamaPicture(width: 0, height: 10, rgb: Data()).isWhole)
        XCTAssertTrue(LlamaPicture(width: 10, height: 10, rgb: Data(count: 300)).isWhole)
        XCTAssertNil(LlamaPicture.decode(Data("not a photo".utf8)))
    }
}
