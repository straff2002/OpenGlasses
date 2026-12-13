import Foundation

// Plan NY P7: the CI gate's embedder, `RETRIEVAL_EVAL_EMBEDDER=hash`.
//
// A hosted runner has none of the downloaded models, and Apple's sentence model is an asset of the
// operating system: its vectors can move when the runner's image is updated, which would move a
// floor that should only move when the retriever does. This one is a bag of words hashed into 512
// signed buckets and scaled to unit length: plain arithmetic, the same vectors on every Mac and
// every run, and nothing to download. It is a tripwire's embedder, not a model: it measures the
// app's chunker, routes, ranking, gate and edition rules over vectors that only know shared words,
// so its numbers say nothing about how well the shipped models retrieve.
//
// The gate it runs under is the sentence model's (`RetrievalEvidencePolicy.default(for:)` with
// `HashEmbeddingBackend.gatePolicyModelId`), so the evidence rule the phone ships is the one tested.
final class HashEmbeddingBackend: EmbeddingBackend {
    static let buckets = 512
    /// The shipped policy the gate runs under: the sentence model's lexical rule.
    static let gatePolicyModelId = "nl-sentence.en"

    var modelId: String { "hash-bow.\(Self.buckets)" }
    var dimension: Int { Self.buckets }

    func embed(_ text: String) -> [Float]? {
        var vector = [Float](repeating: 0, count: Self.buckets)
        var any = false
        for word in Self.words(text) {
            let hash = Self.fnv1a(word)
            vector[Int(hash % UInt64(Self.buckets))] += (hash >> 63) == 0 ? 1 : -1
            any = true
        }
        guard any else { return nil }
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0 else { return nil }
        return vector.map { $0 / length }
    }

    /// Lower-cased runs of letters and digits, two characters or more.
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 2 }
    }

    /// FNV-1a, 64-bit, over the word's UTF-8 bytes. Swift's own `Hasher` is seeded per process.
    static func fnv1a(_ word: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in word.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}
