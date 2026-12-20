import Foundation
import MLX
import MLXHuggingFace
import MLXLMCommon
import MLXVLM
import Tokenizers
import HuggingFace

/// The local language model running beside a recogniser: the app's default, on the app's runtime.
/// It writes one long answer after another until told to stop and counts tokens as they come.
final class Companion: @unchecked Sendable {
    private var container: ModelContainer?
    private let lock = NSLock()
    private var times: [Date] = []
    private var running: Task<Void, Error>?

    static var directory: URL { ClipStore.documents.appendingPathComponent("models/gemma-4-e2b-it-4bit", isDirectory: true) }

    func load() async throws {
        Memory.cacheLimit = 20 * 1024 * 1024 // as the app sets it
        container = try await VLMModelFactory.shared.loadContainer(from: Self.directory, using: #huggingFaceTokenizerLoader())
    }

    func start() {
        guard let container, running == nil else { return }
        running = Task { [weak self] in
            while !Task.isCancelled {
                let input = try await container.prepare(input: UserInput(prompt:
                    "Write a long, detailed maintenance guide for a gas furnace. Cover every part in turn."))
                let stream = try await container.generate(input: input, parameters: GenerateParameters(maxTokens: 600, temperature: 0.7))
                for await piece in stream {
                    if Task.isCancelled { break }
                    if case .chunk = piece { self?.note() }
                }
            }
        }
    }

    private func note() { lock.lock(); times.append(Date()); lock.unlock() }

    /// Pieces of text a second between two moments. One piece is nearly always one token.
    func rate(from: Date, to: Date) -> Double {
        lock.lock(); defer { lock.unlock() }
        return Double(times.filter { $0 >= from && $0 < to }.count) / max(to.timeIntervalSince(from), 0.001)
    }

    func stop() async {
        running?.cancel()
        _ = try? await running?.value
        running = nil
    }

    func unload() { container = nil; Memory.clearCache() }
}
